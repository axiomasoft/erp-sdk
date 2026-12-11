//! Single-threaded isolated parser worker executed inside `bwrap`/Seatbelt/AppContainer.
//!
//! Startup sequence (zero race, 100% safe Rust):
//! 1. Apply `nix::sys::resource::setrlimit` (`RLIMIT_AS`, `RLIMIT_CPU`, `RLIMIT_FSIZE=0`,
//!    `RLIMIT_NOFILE`, `RLIMIT_CORE=0`).
//! 2. Install Stage-2 `seccomp-bpf` allowlist (`seccompiler::apply_filter`).
//! 3. Read exactly ONE `AXSB` v1 frame from `stdin`.
//! 4. Execute requested parser (`libxml2 2.15.4`, `calamine >= 0.39`, `.afmig`, or self-test probe).
//! 5. Write exactly ONE `AXSB` v1 response frame to `stdout` and exit.

use std::io;
use std::path::{Path, PathBuf};

use axioma_core::ProblemDetails;
use axioma_ports::ParsedTabularSheet;
use axioma_xml_xsd::{CalamineParseOptions, CellValue, Libxml2XsdValidator};

use crate::ipc::{MAX_IPC_FRAME_BYTES, WorkerRequest, WorkerResponse, read_frame, write_frame};
use crate::seccomp::apply_stage2_seccomp;

/// Default XSD schema mount path inside Linux `bwrap` (overridable via `--schema-dir`).
pub const DEFAULT_SCHEMA_DIR: &str = "/schemas";

/// Resource limits applied by the worker itself BEFORE Stage-2 seccomp and BEFORE reading `stdin`.
#[derive(Debug, Clone, Copy)]
pub struct WorkerRlimits {
    /// Virtual address space limit (`RLIMIT_AS`, default 512 MiB).
    pub rlimit_as_bytes: u64,
    /// CPU time limit in seconds (`RLIMIT_CPU`, default 5 s).
    pub rlimit_cpu_secs: u64,
    /// Max open file descriptors (`RLIMIT_NOFILE`, default 16).
    pub rlimit_nofile: u64,
}

impl Default for WorkerRlimits {
    fn default() -> Self {
        Self {
            rlimit_as_bytes: 512 * 1024 * 1024,
            rlimit_cpu_secs: 5,
            rlimit_nofile: 16,
        }
    }
}

/// Applies strict POSIX `setrlimit` caps inside the worker process (100% safe via `nix`).
#[cfg(unix)]
pub fn apply_worker_rlimits(limits: WorkerRlimits) -> Result<(), String> {
    use nix::sys::resource::{Resource, setrlimit};

    setrlimit(
        Resource::RLIMIT_AS,
        limits.rlimit_as_bytes,
        limits.rlimit_as_bytes,
    )
    .map_err(|e| format!("setrlimit(RLIMIT_AS) failed: {e}"))?;
    setrlimit(
        Resource::RLIMIT_CPU,
        limits.rlimit_cpu_secs,
        limits.rlimit_cpu_secs,
    )
    .map_err(|e| format!("setrlimit(RLIMIT_CPU) failed: {e}"))?;
    setrlimit(Resource::RLIMIT_FSIZE, 0, 0)
        .map_err(|e| format!("setrlimit(RLIMIT_FSIZE=0) failed: {e}"))?;
    setrlimit(
        Resource::RLIMIT_NOFILE,
        limits.rlimit_nofile,
        limits.rlimit_nofile,
    )
    .map_err(|e| format!("setrlimit(RLIMIT_NOFILE) failed: {e}"))?;
    setrlimit(Resource::RLIMIT_CORE, 0, 0)
        .map_err(|e| format!("setrlimit(RLIMIT_CORE=0) failed: {e}"))?;
    Ok(())
}

#[cfg(not(unix))]
pub fn apply_worker_rlimits(_limits: WorkerRlimits) -> Result<(), String> {
    Ok(())
}

/// Parses CLI arguments (`--rlimit-as-bytes`, `--rlimit-cpu-secs`, `--rlimit-nofile`, `--schema-dir`)
/// for `axioma-parser-worker`.
#[must_use]
pub fn parse_worker_cli_args(args: &[String]) -> (WorkerRlimits, PathBuf) {
    let mut limits = WorkerRlimits::default();
    let mut schema_dir = PathBuf::from(DEFAULT_SCHEMA_DIR);
    let mut i = 1usize;
    while i + 1 < args.len() {
        match args[i].as_str() {
            "--rlimit-as-bytes" => {
                if let Ok(v) = args[i + 1].parse::<u64>() {
                    limits.rlimit_as_bytes = v;
                }
                i += 2;
            }
            "--rlimit-cpu-secs" => {
                if let Ok(v) = args[i + 1].parse::<u64>() {
                    limits.rlimit_cpu_secs = v;
                }
                i += 2;
            }
            "--rlimit-nofile" => {
                if let Ok(v) = args[i + 1].parse::<u64>() {
                    limits.rlimit_nofile = v;
                }
                i += 2;
            }
            "--schema-dir" => {
                if !args[i + 1].is_empty() {
                    schema_dir = PathBuf::from(&args[i + 1]);
                }
                i += 2;
            }
            _ => {
                i += 1;
            }
        }
    }
    (limits, schema_dir)
}

/// Resolves `<schema_dir>/<schema_id>.xsd` while rejecting path traversal segments.
///
/// A drive-relative id such as `C:name` contains no slash, but `Path::join` on Windows
/// replaces `schema_dir` with that prefix. Colon, NUL, and control bytes are rejected so
/// the joined path cannot leave the schema directory.
pub fn resolve_schema_file(schema_dir: &Path, schema_id: &str) -> Result<PathBuf, String> {
    if schema_id.is_empty()
        || schema_id.contains('/')
        || schema_id.contains('\\')
        || schema_id.contains("..")
        || schema_id.contains(':')
        || schema_id.contains('\0')
        || schema_id.bytes().any(|b| b < 0x20)
    {
        return Err(format!("invalid schema_id `{schema_id}`"));
    }
    let path = schema_dir.join(format!("{schema_id}.xsd"));
    if !path.starts_with(schema_dir) {
        return Err(format!("invalid schema_id `{schema_id}`"));
    }
    Ok(path)
}

/// Reads one schema file that must be a regular file inside `schema_dir`.
///
/// Symlinks are rejected: `std::fs::read` would follow them and validate against an XSD
/// outside the granted directory.
fn read_schema_file(schema_dir: &Path, schema_id: &str) -> Result<Vec<u8>, String> {
    let path = resolve_schema_file(schema_dir, schema_id)?;
    let meta = std::fs::symlink_metadata(&path).map_err(|e| {
        format!(
            "schema `{schema_id}` unreadable at `{}`: {e}",
            path.display()
        )
    })?;
    if meta.file_type().is_symlink() {
        return Err(format!(
            "schema `{schema_id}` is a symlink and must stay inside the schema directory"
        ));
    }
    let base = schema_dir.canonicalize().map_err(|e| {
        format!(
            "schema directory `{}` is not accessible: {e}",
            schema_dir.display()
        )
    })?;
    #[cfg(unix)]
    {
        use std::io::Read;
        use std::os::fd::AsRawFd;
        use std::os::unix::fs::OpenOptionsExt;
        let mut file = std::fs::OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NOFOLLOW)
            .open(&path)
            .map_err(|e| {
                if e.raw_os_error() == Some(libc::ELOOP) {
                    format!(
                        "schema `{schema_id}` is a symlink and must stay inside the schema directory"
                    )
                } else {
                    format!(
                        "schema `{schema_id}` unreadable at `{}`: {e}",
                        path.display()
                    )
                }
            })?;
        let opened = std::fs::read_link(format!("/proc/self/fd/{}", file.as_raw_fd()))
            .or_else(|_| path.canonicalize())
            .map_err(|e| {
                format!(
                    "schema `{schema_id}` unreadable at `{}`: {e}",
                    path.display()
                )
            })?;
        if !opened.starts_with(&base) {
            return Err(format!(
                "schema `{schema_id}` escapes schema directory `{}`",
                base.display()
            ));
        }
        let mut buf = Vec::new();
        file.read_to_end(&mut buf).map_err(|e| {
            format!(
                "schema `{schema_id}` unreadable at `{}`: {e}",
                path.display()
            )
        })?;
        Ok(buf)
    }
    #[cfg(not(unix))]
    {
        let canon = path.canonicalize().map_err(|e| {
            format!(
                "schema `{schema_id}` unreadable at `{}`: {e}",
                path.display()
            )
        })?;
        if !canon.starts_with(&base) {
            return Err(format!(
                "schema `{schema_id}` escapes schema directory `{}`",
                base.display()
            ));
        }
        std::fs::read(&canon).map_err(|e| {
            format!(
                "schema `{schema_id}` unreadable at `{}`: {e}",
                canon.display()
            )
        })
    }
}

/// Main worker entrypoint using the default `/schemas` schema directory.
pub fn run_worker_main(limits: WorkerRlimits) -> Result<(), String> {
    run_worker_main_with_schema_dir(limits, Path::new(DEFAULT_SCHEMA_DIR))
}

/// Main worker entrypoint: applies `setrlimit` -> Stage-2 `seccomp-bpf` -> processes 1 `AXSB` frame
/// with named XSD lookup resolved against `schema_dir`.
pub fn run_worker_main_with_schema_dir(
    limits: WorkerRlimits,
    schema_dir: &Path,
) -> Result<(), String> {
    run_worker_main_with_extensions(limits, schema_dir, &[])
}

/// Parser linked into a worker binary by a crate above the sandbox (for example the migration
/// normalizer). It runs inside the same rlimits and seccomp filter as the built-in parsers.
pub trait WorkerExtension: Sync {
    /// Handle `WorkerRequest::Extension`. Returns `None` when `kind` belongs to another extension.
    fn handle(
        &self,
        kind: &str,
        params: &serde_json::Value,
        body: &[u8],
    ) -> Option<Result<serde_json::Value, ProblemDetails>>;
}

/// Same as [`run_worker_main_with_schema_dir`], with extension parsers the binary links in.
pub fn run_worker_main_with_extensions(
    limits: WorkerRlimits,
    schema_dir: &Path,
    extensions: &[&dyn WorkerExtension],
) -> Result<(), String> {
    apply_worker_rlimits(limits)?;
    apply_stage2_seccomp()?;

    let mut stdin = io::stdin().lock();
    let (req, body): (WorkerRequest, Vec<u8>) =
        read_frame(&mut stdin).map_err(|e| format!("worker failed to read AXSB frame: {e}"))?;

    let (resp, resp_body) = dispatch_worker_request(req, &body, schema_dir, extensions);
    let mut stdout = io::stdout().lock();
    write_frame(&mut stdout, &resp, &resp_body)
        .map_err(|e| format!("worker failed to write AXSB response: {e}"))
}

fn ok_body_response<T: serde::Serialize>(value: &T) -> (WorkerResponse, Vec<u8>) {
    match serde_json::to_vec(value) {
        Ok(bytes) if bytes.len() <= MAX_IPC_FRAME_BYTES => (
            WorkerResponse {
                ok: true,
                problem_code: None,
                detail: None,
                payload: serde_json::Value::Null,
            },
            bytes,
        ),
        Ok(bytes) => err_response(
            "axioma.parser.payload_too_large",
            format!(
                "serialized parser output {} bytes exceeds 64 MiB AXSB body limit",
                bytes.len()
            ),
        ),
        Err(e) => err_response(
            "axioma.parser.sandbox_timeout_or_killed",
            format!("failed to serialize parser worker result: {e}"),
        ),
    }
}

fn err_response(code: &str, mut detail: String) -> (WorkerResponse, Vec<u8>) {
    if detail.len() > 4096 {
        let mut end = 4096;
        while !detail.is_char_boundary(end) {
            end -= 1;
        }
        detail.truncate(end);
    }
    (
        WorkerResponse {
            ok: false,
            problem_code: Some(code.to_owned()),
            detail: Some(detail),
            payload: serde_json::Value::Null,
        },
        Vec::new(),
    )
}

pub(crate) fn dispatch_worker_request(
    req: WorkerRequest,
    body: &[u8],
    schema_dir: &Path,
    extensions: &[&dyn WorkerExtension],
) -> (WorkerResponse, Vec<u8>) {
    match req {
        WorkerRequest::ParseTabularBatch { format, quota } => {
            crate::tabular_batch::response(format, &quota, body).unwrap_or_else(|e| {
                err_response("axioma.parser.tabular_bomb_rejected", e.to_string())
            })
        }
        WorkerRequest::DecodeRaster => crate::ocr_raster::decode(body)
            .unwrap_or_else(|e| err_response("axioma.validation.invalid_payload", e)),
        WorkerRequest::Extension { kind, params } => match extensions
            .iter()
            .find_map(|extension| extension.handle(&kind, &params, body))
        {
            Some(Ok(data)) => ok_body_response(&data),
            Some(Err(problem)) => err_response(&problem.code, problem.detail),
            None => err_response(
                "axioma.validation.invalid_payload",
                format!("worker has no parser for `{kind}`"),
            ),
        },
        WorkerRequest::PreflightProbe => ok_body_response(&serde_json::json!({
            "ok": true,
            "sandbox": "axioma-parser-worker",
        })),
        WorkerRequest::ValidateXsd { schema_id, xsd_xml } => {
            let xsd_bytes = if let Some(inline) = xsd_xml {
                inline.into_bytes()
            } else {
                match read_schema_file(schema_dir, &schema_id) {
                    Ok(b) => b,
                    Err(e) => {
                        let code = if e.contains("unreadable") || e.contains("not accessible") {
                            "axioma.resource.not_found"
                        } else {
                            "axioma.validation.invalid_payload"
                        };
                        return err_response(code, e);
                    }
                }
            };
            match Libxml2XsdValidator::validate_with_xsd_bytes(body, &xsd_bytes, &schema_id) {
                Ok(report) => ok_body_response(&report),
                Err(prob) => err_response(&prob.code, prob.detail),
            }
        }
        WorkerRequest::ParseSpreadsheet {
            format: _,
            max_uncompressed_bytes,
            max_cells,
            max_zip_ratio,
        } => {
            let hard = axioma_ports::SandboxQuota::default_spreadsheet();
            let policy = axioma_xml_xsd::zip_bomb_guard::ZipGuardPolicy {
                max_unpacked_bytes: max_uncompressed_bytes.min(hard.max_uncompressed_bytes),
                max_compression_ratio: u64::from(max_zip_ratio.min(hard.max_zip_ratio)),
                ..axioma_xml_xsd::zip_bomb_guard::ZipGuardPolicy::spreadsheet_strict()
            };
            let opts = CalamineParseOptions {
                max_cells: usize::try_from(max_cells.min(hard.max_cells)).unwrap_or(500_000),
                ..CalamineParseOptions::default()
            };
            match axioma_xml_xsd::spreadsheet_calamine::parse_calamine_bounded(body, &opts, policy)
            {
                Ok(parsed) => {
                    let sheets: Vec<ParsedTabularSheet> = parsed
                        .sheets
                        .into_iter()
                        .map(|s| {
                            let mut cell_count = 0u64;
                            let rows: Vec<Vec<String>> = s
                                .rows
                                .into_iter()
                                .map(|r| {
                                    r.cells
                                        .into_iter()
                                        .map(|c| {
                                            cell_count = cell_count.saturating_add(1);
                                            match c.value {
                                                CellValue::Empty => String::new(),
                                                CellValue::Text { value } => value,
                                                CellValue::Int { value } => value.to_string(),
                                                CellValue::Decimal { decimal_str, .. } => {
                                                    decimal_str
                                                }
                                                CellValue::Bool { value } => value.to_string(),
                                            }
                                        })
                                        .collect()
                                })
                                .collect();
                            ParsedTabularSheet {
                                name: s.name,
                                rows,
                                cell_count,
                            }
                        })
                        .collect();
                    ok_body_response(&sheets)
                }
                Err(err) => err_response("axioma.parser.tabular_bomb_rejected", err.to_string()),
            }
        }
        WorkerRequest::SandboxSelfTest { action } => (run_sandbox_self_test(&action), Vec::new()),
    }
}

fn run_sandbox_self_test(action: &str) -> WorkerResponse {
    match action {
        "socket" => {
            // Attempting TCP connect invokes `socket(AF_INET, ...)` -> killed by SECCOMP_RET_KILL_PROCESS (SIGSYS).
            let res = std::net::TcpStream::connect("127.0.0.1:80");
            WorkerResponse {
                ok: false,
                problem_code: Some("axioma.parser.sandbox_timeout_or_killed".to_owned()),
                detail: Some(format!("socket attempt returned: {res:?}")),
                payload: serde_json::json!({}),
            }
        }
        "fork" => {
            // Attempting subprocess spawn invokes `clone`/`fork` -> killed by SECCOMP_RET_KILL_PROCESS (SIGSYS).
            let res = std::process::Command::new("/bin/true").status();
            WorkerResponse {
                ok: false,
                problem_code: Some("axioma.parser.sandbox_timeout_or_killed".to_owned()),
                detail: Some(format!("fork attempt returned: {res:?}")),
                payload: serde_json::json!({}),
            }
        }
        "oom_600mib" => {
            // Attempts to allocate 600 MiB under RLIMIT_AS=512 MiB -> fails deterministically.
            let mut chunks: Vec<Vec<u8>> = Vec::new();
            for _ in 0..600 {
                let mut v = Vec::new();
                if v.try_reserve_exact(1024 * 1024).is_err() {
                    std::process::exit(137);
                }
                v.resize(1024 * 1024, 0xAA);
                chunks.push(v);
            }
            WorkerResponse {
                ok: false,
                problem_code: Some("axioma.parser.sandbox_timeout_or_killed".to_owned()),
                detail: Some(format!("allocated {} MiB unexpectedly", chunks.len())),
                payload: serde_json::json!({}),
            }
        }
        "cpu_loop" => {
            let mut acc: u64 = 1;
            loop {
                acc = acc.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1);
                std::hint::black_box(acc);
            }
        }
        other => WorkerResponse {
            ok: false,
            problem_code: Some("axioma.validation.invalid_payload".to_owned()),
            detail: Some(format!("unknown self-test action `{other}`")),
            payload: serde_json::json!({}),
        },
    }
}

#[cfg(test)]
mod schema_confinement_tests {
    use super::*;

    #[test]
    fn resolve_schema_file_rejects_windows_drive_prefix() {
        let err = resolve_schema_file(Path::new("/schemas"), "C:Windows")
            .expect_err("drive-relative schema_id must be rejected");
        assert!(
            err.contains("invalid schema_id"),
            "{err}; Path::join on Windows replaces the schema directory with a drive-relative path"
        );
    }

    #[cfg(unix)]
    #[test]
    fn validate_xsd_does_not_follow_schema_symlink() {
        let root = tempfile::tempdir().expect("tempdir");
        let schema_dir = root.path().join("schemas");
        std::fs::create_dir(&schema_dir).expect("schema dir");
        let outside = root.path().join("outside.xsd");
        std::fs::write(
            &outside,
            br#"<xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema"><xs:element name="ok" type="xs:string"/></xs:schema>"#,
        )
        .expect("outside xsd");
        std::os::unix::fs::symlink(&outside, schema_dir.join("evil.xsd")).expect("symlink");

        let (resp, body) = dispatch_worker_request(
            WorkerRequest::ValidateXsd {
                schema_id: "evil".into(),
                xsd_xml: None,
            },
            b"<ok>1</ok>",
            &schema_dir,
            &[],
        );
        assert!(
            !resp.ok
                && resp
                    .detail
                    .as_deref()
                    .is_some_and(|d| d.contains("symlink")),
            "symlink escaped schema_dir: resp={resp:?} body={}",
            String::from_utf8_lossy(&body)
        );
    }

    #[test]
    fn validate_xsd_reads_regular_file_inside_schema_dir() {
        let root = tempfile::tempdir().expect("tempdir");
        let schema_dir = root.path().join("schemas");
        std::fs::create_dir(&schema_dir).expect("schema dir");
        std::fs::write(
            schema_dir.join("ok.xsd"),
            br#"<xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema"><xs:element name="ok" type="xs:string"/></xs:schema>"#,
        )
        .expect("schema");
        let (resp, body) = dispatch_worker_request(
            WorkerRequest::ValidateXsd {
                schema_id: "ok".into(),
                xsd_xml: None,
            },
            b"<ok>1</ok>",
            &schema_dir,
            &[],
        );
        assert!(
            resp.ok,
            "regular schema must still validate: resp={resp:?} body={}",
            String::from_utf8_lossy(&body)
        );
        assert!(String::from_utf8_lossy(&body).contains("\"valid\":true"));
    }
}

#[cfg(test)]
mod ocr_tests {
    use super::*;
    use std::io::{Cursor, Write};
    #[test]
    fn ocr_worker_enforces_stream_and_cell_ceiling() -> Result<(), Box<dyn std::error::Error>> {
        let limits = axioma_ports::SandboxQuota::default_spreadsheet();
        let mut archive = zip::ZipWriter::new(Cursor::new(Vec::new()));
        for (path, xml) in [
            (
                "xl/workbook.xml",
                r#"<workbook><sheets><sheet name="Items" r:id="r1"/></sheets></workbook>"#,
            ),
            (
                "xl/_rels/workbook.xml.rels",
                r#"<Relationships><Relationship Id="r1" Target="worksheets/sheet.xml"/></Relationships>"#,
            ),
            (
                "xl/worksheets/sheet.xml",
                r#"<worksheet><dimension ref="A1:B250001"/><sheetData/></worksheet>"#,
            ),
        ] {
            archive.start_file(path, zip::write::SimpleFileOptions::default())?;
            archive.write_all(xml.as_bytes())?;
        }
        let bytes = archive.finish()?.into_inner();
        for (ceiling, detail) in [(5, "byte"), (limits.max_uncompressed_bytes, "500000")] {
            let request = WorkerRequest::ParseSpreadsheet {
                format: "xlsx".into(),
                max_cells: u64::MAX,
                max_uncompressed_bytes: ceiling,
                max_zip_ratio: limits.max_zip_ratio,
            };
            let (reply, _) = dispatch_worker_request(request, &bytes, Path::new("/schemas"), &[]);
            assert_eq!(
                reply.problem_code.as_deref(),
                Some("axioma.parser.tabular_bomb_rejected")
            );
            assert!(
                reply.detail.as_deref().is_some_and(|s| s.contains(detail)),
                "{:?}",
                reply.detail
            );
        }
        Ok(())
    }
}
