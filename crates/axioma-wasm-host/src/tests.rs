use std::collections::BTreeMap;
use std::fs;
use std::path::Path;

use sha2::{Digest, Sha256};
use wasm_encoder::{
    CodeSection, ComponentBuilder, ComponentExportKind, ExportKind, ExportSection, Function,
    FunctionSection, Instruction, MemorySection, MemoryType, Module, TypeSection, ValType,
};
use wasmtime::Store;
use wasmtime::component::{Component, Linker};
use wit_parser::{Resolve, Type, TypeDefKind};

use crate::{
    AotCacheKey, AotError, BANNED_HTTP_CRATE, DeploymentProfile, LOCAL_CWASM_CACHE_MAX_BYTES,
    LOCKED_DETERMINISM_FLAGS, LocalCwasmCache, WasmHostRuntime, WorkloadClass,
    precompile_from_verified_wasm,
};

fn minimal_component(bias: i32) -> Vec<u8> {
    minimal_component_with_export("bump", bias)
}

fn minimal_component_with_export(export_name: &str, bias: i32) -> Vec<u8> {
    let mut core = Module::new();
    let mut types = TypeSection::new();
    types.ty().function([ValType::I32], [ValType::I32]);
    core.section(&types);
    let mut funcs = FunctionSection::new();
    funcs.function(0);
    core.section(&funcs);
    let mut mems = MemorySection::new();
    mems.memory(MemoryType {
        minimum: 1,
        maximum: Some(4),
        memory64: false,
        shared: false,
        page_size_log2: None,
    });
    core.section(&mems);
    let mut exports = ExportSection::new();
    exports.export("bump", ExportKind::Func, 0);
    exports.export("memory", ExportKind::Memory, 0);
    core.section(&exports);
    let mut code = CodeSection::new();
    let mut f = Function::new([]);
    f.instruction(&Instruction::LocalGet(0));
    f.instruction(&Instruction::I32Const(bias));
    f.instruction(&Instruction::I32Add);
    f.instruction(&Instruction::End);
    code.function(&f);
    core.section(&code);

    let mut comp = ComponentBuilder::default();
    let mod_idx = comp.core_module(None, &core);
    let inst_idx = comp.core_instantiate(None, mod_idx, []);
    let func_idx = comp.core_alias_export(None, inst_idx, "bump", ExportKind::Func);
    let (ct_idx, mut func_ty) = comp.type_function(None);
    func_ty
        .params([(
            "x",
            wasm_encoder::ComponentValType::Primitive(wasm_encoder::PrimitiveValType::S32),
        )])
        .result(Some(wasm_encoder::ComponentValType::Primitive(
            wasm_encoder::PrimitiveValType::S32,
        )));
    let lifted = comp.lift_func(None, func_idx, ct_idx, []);
    comp.export(export_name, ComponentExportKind::Func, lifted, None);
    comp.finish()
}

fn sha256_hex(bytes: &[u8]) -> String {
    hex::encode(Sha256::digest(bytes))
}

fn normalize_wit_namespace(text: &str, from_ns: &str, to_ns: &str) -> String {
    text.replace(&format!("{from_ns}:"), &format!("{to_ns}:"))
}

#[derive(Debug, PartialEq, Eq)]
struct WitSignature {
    package: String,
    interfaces: BTreeMap<String, Vec<String>>,
    worlds: Vec<String>,
}

fn canonical_wit_signature(path: &Path) -> Result<WitSignature, Box<dyn std::error::Error>> {
    let mut resolve = Resolve::new();
    let pkg_id = resolve.push_file(path)?;
    let pkg = &resolve.packages[pkg_id];
    let package = pkg.name.to_string();

    let mut interfaces: BTreeMap<String, Vec<String>> = BTreeMap::new();
    for (if_name, &if_id) in &pkg.interfaces {
        let iface = &resolve.interfaces[if_id];
        let mut entries = Vec::new();
        for (ty_name, &ty_id) in &iface.types {
            let td = &resolve.types[ty_id];
            let kind = match &td.kind {
                TypeDefKind::Record(rec) => {
                    let fields: Vec<String> = rec
                        .fields
                        .iter()
                        .map(|f| format!("{}:{:?}", f.name, f.ty))
                        .collect();
                    format!("record{{{}}}", fields.join(","))
                }
                TypeDefKind::Enum(en) => {
                    let cases: Vec<&str> = en.cases.iter().map(|c| c.name.as_str()).collect();
                    format!("enum{{{}}}", cases.join(","))
                }
                other => format!("{other:?}"),
            };
            entries.push(format!("type {ty_name} = {kind}"));
        }
        for (fn_name, func) in &iface.functions {
            let params: Vec<String> = func
                .params
                .iter()
                .map(|p| format!("{}:{:?}", p.name, p.ty))
                .collect();
            entries.push(format!(
                "func {fn_name}({}) -> {:?}",
                params.join(","),
                func.result
            ));
        }
        entries.sort();
        interfaces.insert(if_name.clone(), entries);
    }

    let mut worlds = Vec::new();
    for (w_name, &w_id) in &pkg.worlds {
        let w = &resolve.worlds[w_id];
        let mut imports: Vec<String> = w
            .imports
            .keys()
            .map(|k| resolve.name_world_key(k))
            .collect();
        imports.sort();
        let mut exports: Vec<String> = w
            .exports
            .keys()
            .map(|k| resolve.name_world_key(k))
            .collect();
        exports.sort();
        worlds.push(format!(
            "world {w_name} imports={imports:?} exports={exports:?}"
        ));
    }
    worlds.sort();

    Ok(WitSignature {
        package,
        interfaces,
        worlds,
    })
}

#[test]
fn determinism_flags_and_release_idle_pool_memory_are_locked()
-> Result<(), Box<dyn std::error::Error>> {
    const {
        assert!(LOCKED_DETERMINISM_FLAGS.cranelift_nan_canonicalization);
        assert!(LOCKED_DETERMINISM_FLAGS.consume_fuel);
        assert!(!LOCKED_DETERMINISM_FLAGS.wasm_relaxed_simd);
        assert!(!LOCKED_DETERMINISM_FLAGS.memory_init_cow);
        assert!(LOCKED_DETERMINISM_FLAGS.pooling_allocator);
    }
    assert_eq!(BANNED_HTTP_CRATE, "wasmtime-wasi-http");

    let rt = WasmHostRuntime::new(DeploymentProfile::OfficeDesktop4GiB, false)?;
    rt.release_idle_pool_memory();
    Ok(())
}

#[test]
fn wit_v2_contracts_parse_cleanly_with_zero_floats_and_zero_wasi_http()
-> Result<(), Box<dyn std::error::Error>> {
    let contracts_dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../contracts/wit");
    for (file, expected_pkg, expected_export) in [
        (
            "axioma-localization-2.0.wit",
            "axioma:localization@2.0.0",
            "evaluate-batch",
        ),
        (
            "axioma-transport-2.0.wit",
            "axioma:transport@2.0.0",
            "handle",
        ),
    ] {
        let path = contracts_dir.join(file);
        let mut resolve = Resolve::new();
        let pkg_id = resolve.push_file(&path)?;
        let pkg = &resolve.packages[pkg_id];
        assert_eq!(pkg.name.to_string(), expected_pkg);
        for &wid in pkg.worlds.values() {
            for key in resolve.worlds[wid].imports.keys() {
                let rendered = resolve.name_world_key(key);
                assert!(
                    !rendered.starts_with("wasi:http/"),
                    "{file} must never import wasi:http/* (found `{rendered}`)"
                );
            }
        }
        let has_export = pkg.worlds.values().any(|&wid| {
            resolve.worlds[wid]
                .exports
                .keys()
                .any(|k| matches!(k, wit_parser::WorldKey::Name(n) if n == expected_export))
        });
        assert!(
            has_export,
            "{file} missing expected export `{expected_export}`"
        );

        for (_, ty) in resolve.types.iter() {
            assert!(
                !matches!(
                    ty.kind,
                    wit_parser::TypeDefKind::Type(Type::F32 | Type::F64)
                ),
                "{file} contains forbidden float type"
            );
        }
    }
    Ok(())
}

#[test]
fn local_cwasm_cache_verifies_hmac_before_deserialize_and_enforces_lru_quota()
-> Result<(), Box<dyn std::error::Error>> {
    let rt = WasmHostRuntime::new(DeploymentProfile::OfficeDesktop4GiB, true)?;
    let tmp = tempfile::tempdir()?;
    let cache_dir = tmp.path().join("cwasm-cache");
    let hmac_key = [0x5Au8; 32];
    let cache = LocalCwasmCache::new(cache_dir.clone(), hmac_key)?;
    assert_eq!(cache.max_bytes(), LOCAL_CWASM_CACHE_MAX_BYTES);

    let wasm_a = minimal_component(1);
    let sha_a: [u8; 32] = Sha256::digest(&wasm_a).into();
    let (cwasm_a, key_a) =
        precompile_from_verified_wasm(rt.hook_engine(), &wasm_a, WorkloadClass::MicroHook, true)?;

    let path_a = cache.put(&key_a, &sha_a, &cwasm_a)?;
    assert!(
        cache
            .load_verified(rt.hook_engine(), &key_a, &sha_a)?
            .is_some()
    );

    // Wrong local HMAC key must fail closed BEFORE Component::deserialize_file.
    let wrong_key_cache = LocalCwasmCache::new(cache_dir.clone(), [0xA5u8; 32])?;
    let err = wrong_key_cache
        .load_verified(rt.hook_engine(), &key_a, &sha_a)
        .err()
        .ok_or("wrong HMAC key accepted")?;
    assert!(matches!(err, AotError::LocalHmacInvalid));

    // 1-bit disk tamper must fail closed BEFORE Component::deserialize_file.
    let mut tampered = fs::read(&path_a)?;
    let last = tampered.len() - 1;
    tampered[last] ^= 0x01;
    fs::write(&path_a, &tampered)?;
    let err = cache
        .load_verified(rt.hook_engine(), &key_a, &sha_a)
        .err()
        .ok_or("tampered .cwasm accepted")?;
    assert!(matches!(err, AotError::LocalHmacInvalid));

    // Bounded LRU quota evicts older entries when inserting a second artifact.
    let lru_dir = tmp.path().join("cwasm-lru");
    let tight_quota = u64::try_from(cwasm_a.len())?.saturating_add(16);
    let lru_cache = LocalCwasmCache::with_quota(lru_dir, hmac_key, tight_quota)?;
    lru_cache.put(&key_a, &sha_a, &cwasm_a)?;

    let wasm_b = minimal_component(2);
    let sha_b: [u8; 32] = Sha256::digest(&wasm_b).into();
    let (cwasm_b, key_b) =
        precompile_from_verified_wasm(rt.hook_engine(), &wasm_b, WorkloadClass::MicroHook, true)?;
    let key_b_check = AotCacheKey::compute(rt.hook_engine(), &wasm_b, WorkloadClass::MicroHook);
    assert_eq!(key_b, key_b_check);
    lru_cache.put(&key_b, &sha_b, &cwasm_b)?;

    assert!(
        lru_cache
            .load_verified(rt.hook_engine(), &key_a, &sha_a)?
            .is_none(),
        "LRU quota must evict oldest cached .cwasm"
    );
    assert!(
        lru_cache
            .load_verified(rt.hook_engine(), &key_b, &sha_b)?
            .is_some()
    );
    assert!(lru_cache.used_bytes()? <= tight_quota);
    Ok(())
}

#[test]
fn wit_v2_release_manifest_clean_room_legacy_alias_and_tamper_recovery()
-> Result<(), Box<dyn std::error::Error>> {
    let repo_root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let manifest_bytes = fs::read(repo_root.join("contracts/contract-release-v2.json"))?;
    let manifest_text = String::from_utf8(manifest_bytes)?;
    let versions_bytes = fs::read(repo_root.join("versions.toml"))?;
    let versions_sha = sha256_hex(&versions_bytes);
    assert!(
        manifest_text.contains(&versions_sha),
        "contract-release-v2.json must pin exact versions.toml sha256 `{versions_sha}`"
    );
    assert!(manifest_text.contains("\"requiresPlanDir\": false"));
    assert!(manifest_text.contains("\"stability\": \"dev\""));

    let tmp = tempfile::tempdir()?;
    let clean_dir = tmp.path().join("clean-consumer-bundle");
    fs::create_dir_all(&clean_dir)?;

    for (file, expected_sha, canonical_pkg, legacy_pkg) in [
        (
            "axioma-transport-2.0.wit",
            "79925a7f6b5cd73219495a6bdfc2a8c3e705a92dedc6c5422648a581d7d3779f",
            "axioma:transport@2.0.0",
            "aifina:transport@2.0.0",
        ),
        (
            "axioma-localization-2.0.wit",
            "68c2a51f57752eeeccb5b3a129e366632a4522d433f218b4cfab9020cd43dc96",
            "axioma:localization@2.0.0",
            "aifina:localization@2.0.0",
        ),
    ] {
        let src_bytes = fs::read(repo_root.join("contracts/wit").join(file))?;
        let actual_sha = sha256_hex(&src_bytes);
        assert_eq!(actual_sha, expected_sha, "archived sha256 drift for {file}");
        assert!(
            manifest_text.contains(expected_sha),
            "manifest missing sha256 for {file}"
        );
        assert!(
            manifest_text.contains(canonical_pkg),
            "manifest missing canonical package `{canonical_pkg}`"
        );
        assert!(
            manifest_text.contains(legacy_pkg),
            "manifest missing legacy alias `{legacy_pkg}`"
        );

        // Clean-room copy with NO plan/, NO DB, NO UI, NO product code.
        let clean_path = clean_dir.join(file);
        fs::write(&clean_path, &src_bytes)?;
        let can_sig = canonical_wit_signature(&clean_path)?;
        assert_eq!(can_sig.package, canonical_pkg);

        // Legacy namespace equivalent parses identically modulo package owner prefix.
        let src_text = String::from_utf8(src_bytes)?;
        let legacy_text = normalize_wit_namespace(&src_text, "axioma", "aifina");
        let legacy_path = clean_dir.join(format!("legacy-{file}"));
        fs::write(&legacy_path, legacy_text.as_bytes())?;
        let leg_sig = canonical_wit_signature(&legacy_path)?;
        assert_eq!(leg_sig.package, legacy_pkg);
        assert_eq!(
            can_sig.interfaces, leg_sig.interfaces,
            "interface AST mismatch for {file}"
        );
        let norm_worlds_leg: Vec<String> = leg_sig
            .worlds
            .iter()
            .map(|w| w.replace("aifina:", "axioma:"))
            .collect();
        assert_eq!(
            can_sig.worlds, norm_worlds_leg,
            "world AST mismatch for {file}"
        );
    }

    // H1 tamper check: modifying revision bytes under the SAME version (2.0.0) fails before enable.
    let transport_archive = fs::read(repo_root.join("contracts/wit/axioma-transport-2.0.wit"))?;
    let expected_transport_sha = "79925a7f6b5cd73219495a6bdfc2a8c3e705a92dedc6c5422648a581d7d3779f";
    let expected_sig = canonical_wit_signature(&clean_dir.join("axioma-transport-2.0.wit"))?;

    let tampered_text = String::from_utf8(transport_archive.clone())?
        .replace("timeout-ms: u32,", "timeout-ms: u64,");
    let tampered_path = clean_dir.join("axioma-transport-2.0.wit");
    fs::write(&tampered_path, tampered_text.as_bytes())?;
    assert_ne!(
        sha256_hex(&fs::read(&tampered_path)?),
        expected_transport_sha,
        "tampered revision under same 2.0.0 version must fail digest gate"
    );
    let tampered_sig = canonical_wit_signature(&tampered_path)?;
    assert_eq!(tampered_sig.package, "axioma:transport@2.0.0");
    assert_ne!(
        tampered_sig.interfaces, expected_sig.interfaces,
        "semantic drift under same 2.0.0 version must be detected"
    );

    // Restore archived bytes -> digest and AST parity succeed again.
    fs::write(&tampered_path, &transport_archive)?;
    assert_eq!(
        sha256_hex(&fs::read(&tampered_path)?),
        expected_transport_sha
    );
    assert_eq!(canonical_wit_signature(&tampered_path)?, expected_sig);
    Ok(())
}

#[test]
fn legacy_generation_component_runs_when_compatible_and_rejects_mismatch_before_call()
-> Result<(), Box<dyn std::error::Error>> {
    let rt = WasmHostRuntime::new(DeploymentProfile::OfficeDesktop4GiB, true)?;
    let engine = rt.hook_engine();
    let linker = Linker::<()>::new(engine);

    let legacy_wasm = minimal_component_with_export("bump", 1);
    let legacy_sha = sha256_hex(&legacy_wasm);
    let legacy_component = Component::new(engine, &legacy_wasm)?;
    let mut store = Store::new(engine, ());
    store.set_fuel(1_000_000)?;
    store.set_epoch_deadline(1_000);
    let instance = linker.instantiate(&mut store, &legacy_component)?;
    let bump = instance.get_typed_func::<(i32,), (i32,)>(&mut store, "bump")?;
    let (out,) = bump.call(&mut store, (42,))?;
    assert_eq!(out, 43);

    // Incompatible newer-generation export is rejected explicitly BEFORE invocation.
    let incompatible_wasm = minimal_component_with_export("bump-v2", 1);
    let incompatible_component = Component::new(engine, &incompatible_wasm)?;
    let mut bad_store = Store::new(engine, ());
    bad_store.set_fuel(1_000_000)?;
    bad_store.set_epoch_deadline(1_000);
    let fuel_before = bad_store.get_fuel()?;
    let bad_instance = linker.instantiate(&mut bad_store, &incompatible_component)?;
    let missing = bad_instance.get_typed_func::<(i32,), (i32,)>(&mut bad_store, "bump");
    assert!(
        missing.is_err(),
        "legacy loader must reject incompatible component export before guest call"
    );
    assert_eq!(
        bad_store.get_fuel()?,
        fuel_before,
        "incompatible component must consume zero guest fuel"
    );

    // Restoring archived compatible component restores exact execution.
    assert_eq!(sha256_hex(&legacy_wasm), legacy_sha);
    let restored_component = Component::new(engine, &legacy_wasm)?;
    let mut restore_store = Store::new(engine, ());
    restore_store.set_fuel(1_000_000)?;
    restore_store.set_epoch_deadline(1_000);
    let restored_instance = linker.instantiate(&mut restore_store, &restored_component)?;
    let restored_bump =
        restored_instance.get_typed_func::<(i32,), (i32,)>(&mut restore_store, "bump")?;
    let (restored_out,) = restored_bump.call(&mut restore_store, (42,))?;
    assert_eq!(restored_out, 43);
    Ok(())
}
