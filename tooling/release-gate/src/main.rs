//! Generic release-gate binary entrypoint with offline docs portal CLI (G38a/G38b).

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::ExitCode;

use erp_sdk_release_gate::offline_search::{
    OfflineSearchIndexV1, OfflineSearchQuery, build_offline_search_index, search_offline,
    verify_offline_portal_bundle, write_offline_portal_bundle,
};
use erp_sdk_release_gate::shared_index::{BookmarkQuery, SharedIndexV1, resolve_bookmark};
use erp_sdk_release_gate::shared_sections::SharedSectionsSnapshotV1;

fn parse_flags(args: &[String]) -> Result<BTreeMap<String, String>, String> {
    let mut map = BTreeMap::new();
    let mut i = 0;
    while i < args.len() {
        let flag = &args[i];
        if !flag.starts_with("--") {
            return Err(format!("unexpected positional argument `{flag}`"));
        }
        let Some(val) = args.get(i + 1) else {
            return Err(format!("missing value for flag `{flag}`"));
        };
        map.insert(flag.clone(), val.clone());
        i += 2;
    }
    Ok(map)
}

fn require_flag<'a>(flags: &'a BTreeMap<String, String>, key: &str) -> Result<&'a str, String> {
    flags
        .get(key)
        .map(String::as_str)
        .ok_or_else(|| format!("missing required flag `{key}`"))
}

fn emit_json(value: &serde_json::Value) {
    println!("{value}");
}

fn emit_err(code: &str, detail: &str) -> ExitCode {
    eprintln!(
        "{}",
        serde_json::json!({
            "ok": false,
            "code": code,
            "detail": detail,
        })
    );
    ExitCode::from(2)
}

fn cmd_build_portal(args: &[String]) -> Result<serde_json::Value, (String, String)> {
    let flags = parse_flags(args).map_err(|e| ("INVALID_ARGS".to_owned(), e))?;
    let out_dir =
        PathBuf::from(require_flag(&flags, "--out").map_err(|e| ("INVALID_ARGS".to_owned(), e))?);
    let default_base = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../contracts");
    let template_path = flags.get("--template").map_or_else(
        || default_base.join("shared-sections-e-v1.json"),
        PathBuf::from,
    );
    let index_path = flags
        .get("--index")
        .map_or_else(|| default_base.join("shared-index-v1.json"), PathBuf::from);
    let product = flags.get("--product").map_or("aifina", String::as_str);
    let release = flags.get("--release").map_or("A2", String::as_str);
    let lang = flags.get("--lang").map_or("ru", String::as_str);

    let template_bytes =
        fs::read(&template_path).map_err(|e| ("TEMPLATE_IO".to_owned(), e.to_string()))?;
    let index_bytes = fs::read(&index_path).map_err(|e| ("INDEX_IO".to_owned(), e.to_string()))?;
    let template: SharedSectionsSnapshotV1 = serde_json::from_slice(&template_bytes)
        .map_err(|e| ("TEMPLATE_JSON".to_owned(), e.to_string()))?;
    let index: SharedIndexV1 = serde_json::from_slice(&index_bytes)
        .map_err(|e| ("INDEX_JSON".to_owned(), e.to_string()))?;

    let offline = build_offline_search_index(&template, &index, product, release, lang)
        .map_err(|e| ("BUILD_PORTAL_FAILED".to_owned(), e.to_string()))?;
    let manifest = write_offline_portal_bundle(&out_dir, &offline)
        .map_err(|e| ("WRITE_PORTAL_FAILED".to_owned(), e.to_string()))?;
    Ok(serde_json::json!({
        "ok": true,
        "outDir": out_dir.display().to_string(),
        "snapshotId": manifest.snapshot_id,
        "payloadSha256": manifest.payload_sha256,
        "fileCount": manifest.files.len(),
        "entryCount": offline.entries.len(),
        "networkRequired": manifest.network_required,
        "externalUrls": manifest.external_urls,
    }))
}

fn cmd_verify_portal(args: &[String]) -> Result<serde_json::Value, (String, String)> {
    let flags = parse_flags(args).map_err(|e| ("INVALID_ARGS".to_owned(), e))?;
    let dir =
        PathBuf::from(require_flag(&flags, "--dir").map_err(|e| ("INVALID_ARGS".to_owned(), e))?);
    let report = verify_offline_portal_bundle(&dir)
        .map_err(|e| ("VERIFY_PORTAL_FAILED".to_owned(), e.to_string()))?;
    serde_json::to_value(&report).map_err(|e| ("JSON_ERROR".to_owned(), e.to_string()))
}

fn cmd_search_offline(args: &[String]) -> Result<serde_json::Value, (String, String)> {
    let flags = parse_flags(args).map_err(|e| ("INVALID_ARGS".to_owned(), e))?;
    let dir =
        PathBuf::from(require_flag(&flags, "--dir").map_err(|e| ("INVALID_ARGS".to_owned(), e))?);
    let product = require_flag(&flags, "--product").map_err(|e| ("INVALID_ARGS".to_owned(), e))?;
    let release = require_flag(&flags, "--release").map_err(|e| ("INVALID_ARGS".to_owned(), e))?;
    let lang = require_flag(&flags, "--lang").map_err(|e| ("INVALID_ARGS".to_owned(), e))?;
    let query = require_flag(&flags, "--query").map_err(|e| ("INVALID_ARGS".to_owned(), e))?;
    let host_profile = flags.get("--host-profile").map(String::as_str);

    let index_path = dir.join("search-index.json");
    if !index_path.exists() {
        return Err((
            "OFFLINE_INDEX_MISSING".to_owned(),
            format!("missing {}", index_path.display()),
        ));
    }
    let raw =
        fs::read_to_string(&index_path).map_err(|e| ("INDEX_IO".to_owned(), e.to_string()))?;
    let offline_index: OfflineSearchIndexV1 =
        serde_json::from_str(&raw).map_err(|e| ("INDEX_JSON".to_owned(), e.to_string()))?;
    let hits = search_offline(
        &offline_index,
        &OfflineSearchQuery {
            product,
            sdk_release: release,
            host_profile,
            language: lang,
            query,
        },
    )
    .map_err(|e| ("SEARCH_REJECTED".to_owned(), e.to_string()))?;
    let hit_values: Vec<serde_json::Value> = hits
        .into_iter()
        .map(|h| {
            serde_json::json!({
                "entryId": h.entry_id,
                "operationKey": h.operation_key,
                "displayTitle": h.display_title,
                "product": h.product,
                "sdkRelease": h.sdk_release,
                "hostProfile": h.host_profile,
                "language": h.language,
                "canonicalUri": h.canonical_uri,
                "supportState": h.support_state,
                "httpBinding": h.http_binding,
                "limitationReason": h.limitation_reason,
                "bundleArticlePath": h.bundle_article_path,
                "bundleSchemaPath": h.bundle_schema_path,
                "bundleSourcePath": h.bundle_source_path,
            })
        })
        .collect();
    Ok(serde_json::json!({
        "ok": true,
        "snapshotId": offline_index.snapshot_id,
        "externalRequests": 0,
        "hitCount": hit_values.len(),
        "hits": hit_values,
    }))
}

fn cmd_resolve_bookmark(args: &[String]) -> Result<serde_json::Value, (String, String)> {
    let flags = parse_flags(args).map_err(|e| ("INVALID_ARGS".to_owned(), e))?;
    let default_index =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../contracts/shared-index-v1.json");
    let index_path = flags.get("--index").map_or(default_index, PathBuf::from);
    let key = require_flag(&flags, "--key").map_err(|e| ("INVALID_ARGS".to_owned(), e))?;
    let lang = require_flag(&flags, "--lang").map_err(|e| ("INVALID_ARGS".to_owned(), e))?;
    let product = flags.get("--product").map(String::as_str);
    let release = flags.get("--release").map(String::as_str);
    let prev = flags
        .get("--previous-snapshot")
        .map_or("shared-index-v1-prev", String::as_str);

    let raw =
        fs::read_to_string(&index_path).map_err(|e| ("INDEX_IO".to_owned(), e.to_string()))?;
    let index: SharedIndexV1 =
        serde_json::from_str(&raw).map_err(|e| ("INDEX_JSON".to_owned(), e.to_string()))?;
    let resolved = resolve_bookmark(
        &index,
        &BookmarkQuery {
            key,
            product,
            sdk_release: release,
            host_profile: None,
            language: lang,
            access_scope: None,
            article_version: None,
            owner: None,
        },
        prev,
    )
    .map_err(|e| ("BOOKMARK_REJECTED".to_owned(), e.to_string()))?;
    Ok(serde_json::json!({
        "ok": true,
        "matchedVia": resolved.matched_via,
        "entryId": resolved.entry.entry_id,
        "product": resolved.entry.product,
        "sdkRelease": resolved.entry.installed_release.sdk_release,
        "articleVersion": resolved.entry.article_version,
        "language": resolved.entry.language,
        "canonicalUri": resolved.canonical_uri,
        "availableReleases": resolved.available_releases,
        "limitationReason": resolved.entry.limitation_reason,
    }))
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().collect();
    let Some(cmd) = args.get(1) else {
        emit_json(&serde_json::json!({
            "gate": "axioma-release-gate",
            "status": "ready"
        }));
        return ExitCode::SUCCESS;
    };
    let rest = &args[2..];
    let result = match cmd.as_str() {
        "build-portal" => cmd_build_portal(rest),
        "verify-portal" => cmd_verify_portal(rest),
        "search-offline" => cmd_search_offline(rest),
        "resolve-bookmark" => cmd_resolve_bookmark(rest),
        other => Err((
            "UNKNOWN_COMMAND".to_owned(),
            format!("unknown subcommand `{other}`"),
        )),
    };
    match result {
        Ok(val) => {
            emit_json(&val);
            ExitCode::SUCCESS
        }
        Err((code, detail)) => emit_err(&code, &detail),
    }
}
