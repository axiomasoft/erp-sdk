use axioma_ports::SandboxQuota;

/// `winbase.h`: `PROCESS_CREATION_MITIGATION_POLICY_WIN32K_SYSTEM_CALL_DISABLE_ALWAYS_ON`.
pub const PROCESS_CREATION_MITIGATION_POLICY_WIN32K_SYSTEM_CALL_DISABLE_ALWAYS_ON: u64 =
    0x0000_0001_u64 << 28;
/// `winbase.h`: `PROCESS_CREATION_MITIGATION_POLICY_PROHIBIT_DYNAMIC_CODE_ALWAYS_ON`.
pub const PROCESS_CREATION_MITIGATION_POLICY_PROHIBIT_DYNAMIC_CODE_ALWAYS_ON: u64 =
    0x0000_0001_u64 << 36;
/// `winbase.h`: `PROCESS_CREATION_CHILD_PROCESS_RESTRICTED` (`DWORD` attribute value).
pub const PROCESS_CREATION_CHILD_PROCESS_RESTRICTED: u32 = 0x01;

/// Declarative summary of the 3-layer Windows parser sandbox enforcement contract.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WindowsSandboxContract {
    /// AppContainer profile name (`Axioma.ParserWorker`, `CapabilityCount = 0`).
    pub app_container_profile: &'static str,
    /// Number of `STARTUPINFOEXW` attributes (`4`: security capabilities, handle list, mitigation policy, child process policy).
    pub proc_thread_attribute_count: u32,
    /// `JOBOBJECT_EXTENDED_LIMIT_INFORMATION::ActiveProcessLimit` (`1`).
    pub active_process_limit: u32,
    /// `ProcessMemoryLimit` and `JobMemoryLimit` in bytes.
    pub memory_limit_bytes: u64,
    /// `PerJobUserTimeLimit` in 100-ns ticks (`max_cpu_seconds * 10_000_000`).
    pub user_time_limit_100ns: u64,
    /// Combined `PROC_THREAD_ATTRIBUTE_MITIGATION_POLICY` bitmask.
    pub mitigation_policy_mask: u64,
    /// `PROC_THREAD_ATTRIBUTE_CHILD_PROCESS_POLICY` value (`PROCESS_CREATION_CHILD_PROCESS_RESTRICTED`).
    pub child_process_policy: u32,
}

/// Computes the exact Windows sandbox limits for `quota`.
#[must_use]
pub const fn windows_contract_for_quota(quota: &SandboxQuota) -> WindowsSandboxContract {
    WindowsSandboxContract {
        app_container_profile: "Axioma.ParserWorker",
        proc_thread_attribute_count: 4,
        active_process_limit: 1,
        memory_limit_bytes: quota.max_memory_bytes,
        user_time_limit_100ns: quota.max_cpu_seconds.saturating_mul(10_000_000),
        mitigation_policy_mask: PROCESS_CREATION_MITIGATION_POLICY_PROHIBIT_DYNAMIC_CODE_ALWAYS_ON
            | PROCESS_CREATION_MITIGATION_POLICY_WIN32K_SYSTEM_CALL_DISABLE_ALWAYS_ON,
        child_process_policy: PROCESS_CREATION_CHILD_PROCESS_RESTRICTED,
    }
}

/// Builds a quoted Windows command line for `axioma-parser-worker.exe` carrying resource quotas.
#[must_use]
pub fn build_windows_worker_cmdline(worker_bin: &std::path::Path, quota: &SandboxQuota) -> String {
    build_windows_worker_cmdline_with_schema_dir(worker_bin, None, quota)
}

/// Quotes one `CreateProcessW` argument using `CommandLineToArgvW` rules.
///
/// A raw `"` inside a path must not close the quoted token: otherwise the rest of the
/// path is parsed as extra worker flags (`--schema-dir`, `--rlimit-*`).
fn quote_windows_cmd_arg(arg: &str) -> String {
    let mut quoted = String::from("\"");
    let mut backslashes = 0usize;
    for ch in arg.chars() {
        if ch == '\\' {
            backslashes += 1;
            continue;
        }
        if ch == '"' {
            quoted.extend(std::iter::repeat('\\').take(backslashes * 2 + 1));
            quoted.push('"');
            backslashes = 0;
            continue;
        }
        quoted.extend(std::iter::repeat('\\').take(backslashes));
        quoted.push(ch);
        backslashes = 0;
    }
    quoted.extend(std::iter::repeat('\\').take(backslashes * 2));
    quoted.push('"');
    quoted
}

/// Builds a quoted Windows command line for `axioma-parser-worker.exe` carrying resource quotas
/// and an optional configured XSD schema directory (`--schema-dir`).
#[must_use]
pub fn build_windows_worker_cmdline_with_schema_dir(
    worker_bin: &std::path::Path,
    schema_dir: Option<&std::path::Path>,
    quota: &SandboxQuota,
) -> String {
    let nofile = if quota.max_cpu_seconds > 10 { 32 } else { 16 };
    let mut cmd = format!(
        "{} --rlimit-as-bytes {} --rlimit-cpu-secs {} --rlimit-nofile {}",
        quote_windows_cmd_arg(&worker_bin.display().to_string()),
        quota.max_memory_bytes,
        quota.max_cpu_seconds,
        nofile
    );
    if let Some(dir) = schema_dir {
        cmd.push(' ');
        cmd.push_str("--schema-dir ");
        cmd.push_str(&quote_windows_cmd_arg(&dir.display().to_string()));
    }
    cmd
}

#[cfg(test)]
mod tests {
    use std::path::PathBuf;

    use super::*;

    /// `CommandLineToArgvW` rules: quotes toggle, and backslashes escape a quote only in pairs.
    fn windows_cmdline_args(cmd: &str) -> Vec<String> {
        let mut args = Vec::new();
        let mut chars = cmd.chars().peekable();
        while matches!(chars.peek(), Some(' ' | '\t')) {
            chars.next();
        }
        while chars.peek().is_some() {
            let mut arg = String::new();
            let mut quoted = false;
            loop {
                match chars.peek().copied() {
                    None => break,
                    Some(' ' | '\t') if !quoted => break,
                    Some('\\') => {
                        let mut slashes = 0usize;
                        while chars.peek() == Some(&'\\') {
                            slashes += 1;
                            chars.next();
                        }
                        if chars.peek() == Some(&'"') {
                            arg.extend(std::iter::repeat('\\').take(slashes / 2));
                            if slashes % 2 == 1 {
                                arg.push('"');
                                chars.next();
                            }
                        } else {
                            arg.extend(std::iter::repeat('\\').take(slashes));
                        }
                    }
                    Some('"') => {
                        chars.next();
                        if quoted && chars.peek() == Some(&'"') {
                            arg.push('"');
                            chars.next();
                        } else {
                            quoted = !quoted;
                        }
                    }
                    Some(ch) => {
                        arg.push(ch);
                        chars.next();
                    }
                }
            }
            args.push(arg);
            while matches!(chars.peek(), Some(' ' | '\t')) {
                chars.next();
            }
        }
        args
    }

    #[test]
    fn windows_worker_cmdline_quote_cannot_inject_schema_or_rlimit() {
        let quota = SandboxQuota::default_spreadsheet();
        let benign = build_windows_worker_cmdline(
            std::path::Path::new(r"C:\Program Files\axioma-parser-worker.exe"),
            &quota,
        );
        let benign_args = windows_cmdline_args(&benign);
        let (limits, schema) = crate::worker::parse_worker_cli_args(&benign_args);
        assert_eq!(limits.rlimit_cpu_secs, quota.max_cpu_seconds);
        assert_eq!(limits.rlimit_as_bytes, quota.max_memory_bytes);
        assert_eq!(schema, PathBuf::from("/schemas"));

        let injected_worker = std::path::Path::new("C:\\a.exe\" --schema-dir C:\\evil -- \"");
        let worker_cmd = build_windows_worker_cmdline(injected_worker, &quota);
        let worker_args = windows_cmdline_args(&worker_cmd);
        let (limits, schema) = crate::worker::parse_worker_cli_args(&worker_args);
        assert_eq!(
            worker_args.first().map(String::as_str),
            Some(injected_worker.to_str().unwrap()),
            "worker path must stay one argv element: {worker_cmd} -> {worker_args:?}"
        );
        assert_eq!(
            limits.rlimit_cpu_secs, quota.max_cpu_seconds,
            "{worker_cmd} -> {worker_args:?}"
        );
        assert_eq!(
            schema,
            PathBuf::from("/schemas"),
            "injected --schema-dir must not apply: {worker_cmd} -> {worker_args:?}"
        );

        let injected_schema =
            std::path::Path::new("C:\\schemas\" --rlimit-cpu-secs 999999 --schema-dir \"D:\\evil");
        let schema_cmd = build_windows_worker_cmdline_with_schema_dir(
            std::path::Path::new(r"C:\axioma\parser-worker.exe"),
            Some(injected_schema),
            &quota,
        );
        let schema_args = windows_cmdline_args(&schema_cmd);
        let (limits, schema) = crate::worker::parse_worker_cli_args(&schema_args);
        assert_eq!(
            limits.rlimit_cpu_secs, quota.max_cpu_seconds,
            "{schema_cmd} -> {schema_args:?}"
        );
        assert_eq!(
            limits.rlimit_as_bytes, quota.max_memory_bytes,
            "{schema_cmd} -> {schema_args:?}"
        );
        assert_eq!(
            schema, injected_schema,
            "schema path must stay one argv element: {schema_cmd} -> {schema_args:?}"
        );

        let trailing = std::path::Path::new(r"C:\schemas\");
        let trailing_cmd = build_windows_worker_cmdline_with_schema_dir(
            std::path::Path::new(r"C:\axioma\parser-worker.exe"),
            Some(trailing),
            &quota,
        );
        let trailing_args = windows_cmdline_args(&trailing_cmd);
        let (_, trailing_schema) = crate::worker::parse_worker_cli_args(&trailing_args);
        assert_eq!(
            trailing_schema, trailing,
            "trailing backslash must stay inside the quoted schema path: {trailing_cmd} -> {trailing_args:?}"
        );
    }
}
