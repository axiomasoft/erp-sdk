//! `axioma-ci` CLI binary (`dag-gate`, `clean-core-gate`, `jcs-gate`).

#![forbid(unsafe_code)]

use std::process::ExitCode;

use erp_sdk_ci::clean_core_gate::run_clean_core_gate;
use erp_sdk_ci::dag_gate::check_workspace_dag_and_deny;
use erp_sdk_ci::jcs_gate::run_jcs_gate;
use erp_sdk_ci::{CiError, discover_repo_root};

fn main() -> ExitCode {
    match run_cli() {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("axioma-ci ERROR: {err}");
            let code = u8::try_from(err.exit_code()).unwrap_or(1);
            ExitCode::from(code)
        }
    }
}

fn run_cli() -> Result<(), CiError> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some(cmd) = args.first().map(String::as_str) else {
        return Err(CiError::InvalidArgs(
            "usage: axioma-ci <dag-gate|clean-core-gate|jcs-gate [--vectors=440]>".to_owned(),
        ));
    };
    let repo_root = discover_repo_root()?;

    match cmd {
        "dag-gate" => {
            let hits = check_workspace_dag_and_deny(&repo_root)?;
            if !hits.is_empty() {
                let details: Vec<String> = hits
                    .iter()
                    .map(|h| {
                        format!(
                            "[{}] {}:{} {}",
                            h.rule_code, h.relative_file, h.line, h.message
                        )
                    })
                    .collect();
                return Err(CiError::Gate(details.join("\n")));
            }
            println!("axioma-ci dag-gate: OK (0 cycles, 0 banned crates)");
            Ok(())
        }
        "clean-core-gate" => {
            let report = run_clean_core_gate(&repo_root)?;
            println!(
                "axioma-ci clean-core-gate: OK ({} manifests, {} axioma-* files)",
                report.manifests_checked, report.axioma_files_checked
            );
            Ok(())
        }
        "jcs-gate" => {
            let vectors = match &args[1..] {
                [] => 440,
                [arg] if arg == "--vectors=440" => 440,
                _ => return Err(CiError::InvalidArgs("expected --vectors=440".into())),
            };
            let count = run_jcs_gate(&repo_root, vectors)?;
            println!("axioma-ci jcs-gate: OK ({count} RFC 8785 JCS vectors verified)");
            Ok(())
        }
        other => Err(CiError::InvalidArgs(format!(
            "unknown subcommand `{other}`"
        ))),
    }
}
