//! Windows `AppContainer (0 Capabilities) + STARTUPINFOEXW (4 attributes) + JobObject` runner.
//!
//! This is the ONLY file in `axioma-parser-sandbox` permitted to invoke Win32 FFI (`#[allow(unsafe_code)]`)
//! with explicit `// SAFETY:` invariants (`Material #25 §1.2, §2.3`, `ZDI-26-150` mitigation).

mod contract;
pub use contract::*;

use erp_sdk_ports::SandboxQuota;

/// Default AppContainer system identity (`CreateAppContainerProfile::pszAppContainerName`).
pub const DEFAULT_WINDOWS_APP_CONTAINER_PROFILE: &str = "Axioma.ParserWorker";

/// Default human-readable AppContainer display name (`CreateAppContainerProfile::pszDisplayName`).
pub const DEFAULT_WINDOWS_DISPLAY_NAME: &str = "Axioma Sandboxed Parser Worker";

/// Maximum accepted UTF-16 code units for the AppContainer display name.
pub const MAX_WINDOWS_DISPLAY_NAME_UTF16: usize = 256;

/// Display-name profile passed to the Windows AppContainer runner.
///
/// The system identity (`system_identity`) stays pinned to
/// [`DEFAULT_WINDOWS_APP_CONTAINER_PROFILE`] so changing the visible name never alters the
/// AppContainer SID, capability count (`0`), JobObject limits, or `STARTUPINFOEXW` attributes.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WindowsAppContainerProfile {
    /// Fixed AppContainer system identity (`Axioma.ParserWorker`).
    pub system_identity: &'static str,
    /// Human-readable display name and description passed to `CreateAppContainerProfile`.
    pub display_name: String,
}

impl Default for WindowsAppContainerProfile {
    fn default() -> Self {
        Self::default_axioma()
    }
}

impl WindowsAppContainerProfile {
    /// Returns the legacy profile with the default system identity and display name.
    #[must_use]
    pub fn default_axioma() -> Self {
        Self {
            system_identity: DEFAULT_WINDOWS_APP_CONTAINER_PROFILE,
            display_name: DEFAULT_WINDOWS_DISPLAY_NAME.to_owned(),
        }
    }

    /// Creates a profile with a custom visible display name while keeping the system identity
    /// fixed to [`DEFAULT_WINDOWS_APP_CONTAINER_PROFILE`].
    pub fn new(display_name: impl Into<String>) -> Result<Self, String> {
        let profile = Self {
            system_identity: DEFAULT_WINDOWS_APP_CONTAINER_PROFILE,
            display_name: display_name.into(),
        };
        profile.validate()?;
        Ok(profile)
    }

    /// Validates that the system identity is unchanged and the display name is safe for Win32.
    pub fn validate(&self) -> Result<(), String> {
        if self.system_identity != DEFAULT_WINDOWS_APP_CONTAINER_PROFILE {
            return Err(format_windows_sandbox_failure(
                "win_appcontainer_runner.profile.system_identity",
                &format!(
                    "expected `{DEFAULT_WINDOWS_APP_CONTAINER_PROFILE}`, got `{}`",
                    self.system_identity
                ),
                self,
            ));
        }
        if self.display_name.trim().is_empty() {
            return Err(format_windows_sandbox_failure(
                "win_appcontainer_runner.profile.display_name",
                "display_name must not be empty or whitespace-only",
                self,
            ));
        }
        if self.display_name.contains('\0') {
            return Err(format_windows_sandbox_failure(
                "win_appcontainer_runner.profile.display_name",
                "display_name must not contain NUL bytes",
                self,
            ));
        }
        if self.display_name.chars().any(char::is_control) {
            return Err(format_windows_sandbox_failure(
                "win_appcontainer_runner.profile.display_name",
                "display_name must not contain control characters",
                self,
            ));
        }
        let utf16_len = self.display_name.encode_utf16().count();
        if utf16_len > MAX_WINDOWS_DISPLAY_NAME_UTF16 {
            return Err(format_windows_sandbox_failure(
                "win_appcontainer_runner.profile.display_name",
                &format!(
                    "display_name length {utf16_len} UTF-16 units exceeds limit {MAX_WINDOWS_DISPLAY_NAME_UTF16}"
                ),
                self,
            ));
        }
        Ok(())
    }
}

/// Validated launch contract pairing the immutable kernel isolation limits with a display profile.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResolvedWindowsLaunchProfile {
    /// Immutable Windows AppContainer/JobObject/`STARTUPINFOEXW` contract.
    pub contract: WindowsSandboxContract,
    /// Validated display-name profile bound to the default system identity.
    pub profile: WindowsAppContainerProfile,
}

/// Formats a fail-closed sandbox error naming source, identity, display name, and rollback step.
#[must_use]
pub fn format_windows_sandbox_failure(
    source: &str,
    detail: &str,
    profile: &WindowsAppContainerProfile,
) -> String {
    format!(
        "{source}: {detail} (system_identity=`{}`, display_name=`{}`); \
         rollback=restore previous display profile or handler; no unsandboxed fallback executed",
        profile.system_identity.escape_debug(),
        profile.display_name.escape_debug()
    )
}

/// Validates that `contract` preserves the fixed AppContainer identity and hardening invariants.
pub fn validate_windows_sandbox_contract(
    contract: &WindowsSandboxContract,
    profile: &WindowsAppContainerProfile,
) -> Result<(), String> {
    profile.validate()?;
    let expected_mitigation = PROCESS_CREATION_MITIGATION_POLICY_PROHIBIT_DYNAMIC_CODE_ALWAYS_ON
        | PROCESS_CREATION_MITIGATION_POLICY_WIN32K_SYSTEM_CALL_DISABLE_ALWAYS_ON;
    if contract.app_container_profile != profile.system_identity {
        return Err(format_windows_sandbox_failure(
            "win_appcontainer_runner.contract.app_container_profile",
            &format!(
                "system identity mismatch: expected `{}`, got `{}`",
                profile.system_identity, contract.app_container_profile
            ),
            profile,
        ));
    }
    if contract.proc_thread_attribute_count != 4 {
        return Err(format_windows_sandbox_failure(
            "win_appcontainer_runner.contract.proc_thread_attribute_count",
            &format!(
                "expected 4 STARTUPINFOEXW attributes, got {}",
                contract.proc_thread_attribute_count
            ),
            profile,
        ));
    }
    if contract.active_process_limit != 1 {
        return Err(format_windows_sandbox_failure(
            "win_appcontainer_runner.contract.active_process_limit",
            &format!(
                "expected ActiveProcessLimit=1, got {}",
                contract.active_process_limit
            ),
            profile,
        ));
    }
    if contract.child_process_policy != PROCESS_CREATION_CHILD_PROCESS_RESTRICTED {
        return Err(format_windows_sandbox_failure(
            "win_appcontainer_runner.contract.child_process_policy",
            &format!(
                "expected PROCESS_CREATION_CHILD_PROCESS_RESTRICTED (0x{:02x}), got 0x{:02x}",
                PROCESS_CREATION_CHILD_PROCESS_RESTRICTED, contract.child_process_policy
            ),
            profile,
        ));
    }
    if contract.mitigation_policy_mask != expected_mitigation {
        return Err(format_windows_sandbox_failure(
            "win_appcontainer_runner.contract.mitigation_policy_mask",
            &format!(
                "expected mitigation mask 0x{expected_mitigation:016x}, got 0x{:016x}",
                contract.mitigation_policy_mask
            ),
            profile,
        ));
    }
    Ok(())
}

/// Resolves and validates the launch contract for `quota` and an optional profile `display_name`.
///
/// Passing `None` preserves the legacy [`DEFAULT_WINDOWS_DISPLAY_NAME`].
pub fn resolve_windows_launch_profile(
    quota: &SandboxQuota,
    display_name: Option<&str>,
) -> Result<ResolvedWindowsLaunchProfile, String> {
    let profile = match display_name {
        Some(name) => WindowsAppContainerProfile::new(name)?,
        None => WindowsAppContainerProfile::default_axioma(),
    };
    let contract = windows_contract_for_quota(quota);
    validate_windows_sandbox_contract(&contract, &profile)?;
    Ok(ResolvedWindowsLaunchProfile { contract, profile })
}

/// Spawns `worker_bin` on Windows inside an `AppContainer` (`CapabilityCount = 0`) using the
/// default [`WindowsAppContainerProfile`].
#[cfg(windows)]
#[allow(unsafe_code)]
pub fn run_windows_appcontainer_worker(
    worker_bin: &std::path::Path,
    schema_dir: Option<&std::path::Path>,
    quota: &erp_sdk_ports::SandboxQuota,
    request: &crate::ipc::WorkerRequest,
    body: &[u8],
) -> Result<crate::bwrap_runner::SandboxRunOutcome, String> {
    run_windows_appcontainer_worker_with_profile(
        worker_bin,
        schema_dir,
        quota,
        &WindowsAppContainerProfile::default_axioma(),
        request,
        body,
    )
}

/// Spawns `worker_bin` on Windows inside an `AppContainer` (`CapabilityCount = 0`) attached to a
/// strict `JobObject` (`ActiveProcessLimit = 1`, `KILL_ON_JOB_CLOSE`, `UILIMIT_ALL`) with
/// `STARTUPINFOEXW` (4 attributes: `SECURITY_CAPABILITIES`, `HANDLE_LIST`, `MITIGATION_POLICY`,
/// `CHILD_PROCESS_POLICY`), `CREATE_SUSPENDED` -> `AssignProcessToJobObject` -> `ResumeThread`,
/// AXSB v1 anonymous pipe IPC, capped stderr drain, and wall-clock watchdog (`TerminateJobObject`).
#[cfg(windows)]
#[allow(unsafe_code)]
pub fn run_windows_appcontainer_worker_with_profile(
    worker_bin: &std::path::Path,
    schema_dir: Option<&std::path::Path>,
    quota: &erp_sdk_ports::SandboxQuota,
    profile: &WindowsAppContainerProfile,
    request: &crate::ipc::WorkerRequest,
    body: &[u8],
) -> Result<crate::bwrap_runner::SandboxRunOutcome, String> {
    use std::ffi::OsStr;
    use std::fs::File;
    use std::io::{self, Read};
    use std::os::windows::ffi::OsStrExt;
    use std::os::windows::io::FromRawHandle;
    use std::ptr;

    use windows_sys::Win32::Foundation::{
        CloseHandle, ERROR_ALREADY_EXISTS, HANDLE, HANDLE_FLAG_INHERIT, SetHandleInformation,
        WAIT_TIMEOUT,
    };
    use windows_sys::Win32::Security::Isolation::{
        CreateAppContainerProfile, DeriveAppContainerSidFromAppContainerName,
    };
    use windows_sys::Win32::Security::{FreeSid, PSID, SECURITY_ATTRIBUTES, SECURITY_CAPABILITIES};
    use windows_sys::Win32::System::JobObjects::{
        AssignProcessToJobObject, CreateJobObjectW, JOB_OBJECT_LIMIT_ACTIVE_PROCESS,
        JOB_OBJECT_LIMIT_DIE_ON_UNHANDLED_EXCEPTION, JOB_OBJECT_LIMIT_JOB_MEMORY,
        JOB_OBJECT_LIMIT_JOB_TIME, JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
        JOB_OBJECT_LIMIT_PROCESS_MEMORY, JOBOBJECT_BASIC_UI_RESTRICTIONS,
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION, JobObjectBasicUIRestrictions,
        JobObjectExtendedLimitInformation, SetInformationJobObject, TerminateJobObject,
    };
    use windows_sys::Win32::System::Pipes::CreatePipe;
    use windows_sys::Win32::System::SystemServices::JOB_OBJECT_UILIMIT_ALL;
    use windows_sys::Win32::System::Threading::{
        CREATE_NO_WINDOW, CREATE_SUSPENDED, CreateProcessW, DeleteProcThreadAttributeList,
        EXTENDED_STARTUPINFO_PRESENT, GetExitCodeProcess, INFINITE,
        InitializeProcThreadAttributeList, LPPROC_THREAD_ATTRIBUTE_LIST,
        PROC_THREAD_ATTRIBUTE_CHILD_PROCESS_POLICY, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
        PROC_THREAD_ATTRIBUTE_MITIGATION_POLICY, PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES,
        PROCESS_INFORMATION, ResumeThread, STARTF_USESTDHANDLES, STARTUPINFOEXW, TerminateProcess,
        UpdateProcThreadAttribute, WaitForSingleObject,
    };

    use crate::bwrap_runner::{MAX_STDERR_DRAIN_BYTES, SandboxRunOutcome};
    use crate::ipc::{WorkerResponse, read_frame, write_frame};

    struct HandleGuard(HANDLE);
    impl HandleGuard {
        fn into_raw(mut self) -> HANDLE {
            let h = self.0;
            self.0 = ptr::null_mut();
            h
        }
    }
    impl Drop for HandleGuard {
        fn drop(&mut self) {
            if !self.0.is_null() {
                // SAFETY: Valid Win32 HANDLE owned exclusively by this guard.
                unsafe { CloseHandle(self.0) };
            }
        }
    }

    struct SidGuard(PSID);
    impl Drop for SidGuard {
        fn drop(&mut self) {
            if !self.0.is_null() {
                // SAFETY: `self.0` was allocated by `CreateAppContainerProfile`/`DeriveAppContainerSidFromAppContainerName`.
                unsafe { FreeSid(self.0) };
            }
        }
    }

    struct AttrListGuard {
        _buf: Vec<u8>,
        ptr: LPPROC_THREAD_ATTRIBUTE_LIST,
    }
    impl Drop for AttrListGuard {
        fn drop(&mut self) {
            if !self.ptr.is_null() {
                // SAFETY: `self.ptr` was initialized by `InitializeProcThreadAttributeList`.
                unsafe { DeleteProcThreadAttributeList(self.ptr) };
            }
        }
    }

    let contract = windows_contract_for_quota(quota);
    validate_windows_sandbox_contract(&contract, profile)?;
    if !worker_bin.is_file() {
        return Err(format_windows_sandbox_failure(
            "win_appcontainer_runner.worker_bin",
            &format!(
                "parser worker binary `{}` does not exist",
                worker_bin.display()
            ),
            profile,
        ));
    }

    let profile_w: Vec<u16> = OsStr::new(contract.app_container_profile)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    let display_w: Vec<u16> = OsStr::new(&profile.display_name)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();

    // 1. Resolve AppContainer SID (`CapabilityCount = 0`).
    let mut sid_raw: PSID = ptr::null_mut();
    // SAFETY: Valid NUL-terminated UTF-16 profile strings and out-pointer `sid_raw`.
    let hr = unsafe {
        CreateAppContainerProfile(
            profile_w.as_ptr(),
            display_w.as_ptr(),
            display_w.as_ptr(),
            ptr::null(),
            0,
            &raw mut sid_raw,
        )
    };
    if hr < 0 {
        let already_exists = (0x8007_0000u32 | ERROR_ALREADY_EXISTS) as i32;
        if hr == already_exists {
            // SAFETY: Valid NUL-terminated UTF-16 profile name and out-pointer `sid_raw`.
            let hr2 = unsafe {
                DeriveAppContainerSidFromAppContainerName(profile_w.as_ptr(), &raw mut sid_raw)
            };
            if hr2 < 0 {
                return Err(format_windows_sandbox_failure(
                    "win_appcontainer_runner.DeriveAppContainerSidFromAppContainerName",
                    &format!("failed: 0x{:08x}", hr2 as u32),
                    profile,
                ));
            }
        } else {
            return Err(format_windows_sandbox_failure(
                "win_appcontainer_runner.CreateAppContainerProfile",
                &format!("failed: 0x{:08x}", hr as u32),
                profile,
            ));
        }
    }
    let sid = SidGuard(sid_raw);

    // 2. Create strict JobObject (`ActiveProcessLimit = 1`, memory, CPU time, UILIMIT_ALL, KILL_ON_JOB_CLOSE).
    // SAFETY: Creating an unnamed JobObject with default security attributes.
    let job_raw: HANDLE = unsafe { CreateJobObjectW(ptr::null(), ptr::null()) };
    if job_raw.is_null() {
        return Err("CreateJobObjectW returned NULL".to_owned());
    }
    let job = HandleGuard(job_raw);

    // SAFETY: Zero-initializing POD Win32 struct before populating limit fields.
    let mut ext: JOBOBJECT_EXTENDED_LIMIT_INFORMATION = unsafe { std::mem::zeroed() };
    ext.BasicLimitInformation.ActiveProcessLimit = contract.active_process_limit;
    ext.BasicLimitInformation.PerJobUserTimeLimit = contract.user_time_limit_100ns as i64;
    ext.ProcessMemoryLimit = contract.memory_limit_bytes as usize;
    ext.JobMemoryLimit = contract.memory_limit_bytes as usize;
    ext.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_ACTIVE_PROCESS
        | JOB_OBJECT_LIMIT_PROCESS_MEMORY
        | JOB_OBJECT_LIMIT_JOB_MEMORY
        | JOB_OBJECT_LIMIT_JOB_TIME
        | JOB_OBJECT_LIMIT_DIE_ON_UNHANDLED_EXCEPTION
        | JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;

    let ui = JOBOBJECT_BASIC_UI_RESTRICTIONS {
        UIRestrictionsClass: JOB_OBJECT_UILIMIT_ALL,
    };
    // SAFETY: Valid `job.0` handle and exact struct sizes passed to `SetInformationJobObject`.
    if unsafe {
        SetInformationJobObject(
            job.0,
            JobObjectExtendedLimitInformation,
            (&raw const ext).cast(),
            std::mem::size_of::<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>() as u32,
        )
    } == 0
    {
        return Err("SetInformationJobObject(ExtendedLimit) failed".to_owned());
    }
    // SAFETY: Valid `job.0` handle and exact struct size for UI restrictions.
    if unsafe {
        SetInformationJobObject(
            job.0,
            JobObjectBasicUIRestrictions,
            (&raw const ui).cast(),
            std::mem::size_of::<JOBOBJECT_BASIC_UI_RESTRICTIONS>() as u32,
        )
    } == 0
    {
        return Err("SetInformationJobObject(BasicUIRestrictions) failed".to_owned());
    }

    // 3. Create anonymous stdin/stdout/stderr pipes (only child ends inheritable).
    let sa = SECURITY_ATTRIBUTES {
        nLength: std::mem::size_of::<SECURITY_ATTRIBUTES>() as u32,
        lpSecurityDescriptor: ptr::null_mut(),
        bInheritHandle: 1,
    };
    let make_pipe = |parent_is_write: bool| -> Result<(HandleGuard, HandleGuard), String> {
        let mut r: HANDLE = ptr::null_mut();
        let mut w: HANDLE = ptr::null_mut();
        // SAFETY: Valid out pointers and `SECURITY_ATTRIBUTES`.
        if unsafe { CreatePipe(&raw mut r, &raw mut w, &raw const sa, 0) } == 0 {
            return Err("CreatePipe failed".to_owned());
        }
        let r_g = HandleGuard(r);
        let w_g = HandleGuard(w);
        let parent_h = if parent_is_write { w_g.0 } else { r_g.0 };
        // SAFETY: Clearing `HANDLE_FLAG_INHERIT` on parent pipe end only.
        if unsafe { SetHandleInformation(parent_h, HANDLE_FLAG_INHERIT, 0) } == 0 {
            return Err("SetHandleInformation failed on parent pipe".to_owned());
        }
        Ok((r_g, w_g))
    };
    let (stdin_r, stdin_w) = make_pipe(true)?;
    let (stdout_r, stdout_w) = make_pipe(false)?;
    let (stderr_r, stderr_w) = make_pipe(false)?;

    // 4. Populate STARTUPINFOEXW with all 4 mandatory attributes.
    let mut attr_size: usize = 0;
    // SAFETY: Querying required byte size for 4 proc-thread attributes.
    unsafe {
        InitializeProcThreadAttributeList(
            ptr::null_mut(),
            contract.proc_thread_attribute_count,
            0,
            &raw mut attr_size,
        );
    }
    if attr_size == 0 {
        return Err("InitializeProcThreadAttributeList returned size 0".to_owned());
    }
    let mut attr_buf = vec![0u8; attr_size];
    let attr_ptr: LPPROC_THREAD_ATTRIBUTE_LIST = attr_buf.as_mut_ptr().cast();
    // SAFETY: `attr_buf` has `attr_size` bytes requested by Win32.
    if unsafe {
        InitializeProcThreadAttributeList(
            attr_ptr,
            contract.proc_thread_attribute_count,
            0,
            &raw mut attr_size,
        )
    } == 0
    {
        return Err("InitializeProcThreadAttributeList failed".to_owned());
    }
    let attr_guard = AttrListGuard {
        _buf: attr_buf,
        ptr: attr_ptr,
    };

    let sec_caps = SECURITY_CAPABILITIES {
        AppContainerSid: sid.0,
        Capabilities: ptr::null_mut(),
        CapabilityCount: 0,
        Reserved: 0,
    };
    let handle_list = [stdin_r.0, stdout_w.0, stderr_w.0];
    let mitigation_policy = contract.mitigation_policy_mask;
    let child_policy = contract.child_process_policy;

    // SAFETY: All 4 attribute payloads stay alive on stack until after `CreateProcessW`.
    unsafe {
        if UpdateProcThreadAttribute(
            attr_guard.ptr,
            0,
            PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES as usize,
            (&raw const sec_caps).cast(),
            std::mem::size_of::<SECURITY_CAPABILITIES>(),
            ptr::null_mut(),
            ptr::null(),
        ) == 0
        {
            return Err("UpdateProcThreadAttribute(SECURITY_CAPABILITIES) failed".to_owned());
        }
        if UpdateProcThreadAttribute(
            attr_guard.ptr,
            0,
            PROC_THREAD_ATTRIBUTE_HANDLE_LIST as usize,
            handle_list.as_ptr().cast(),
            std::mem::size_of_val(&handle_list),
            ptr::null_mut(),
            ptr::null(),
        ) == 0
        {
            return Err("UpdateProcThreadAttribute(HANDLE_LIST) failed".to_owned());
        }
        if UpdateProcThreadAttribute(
            attr_guard.ptr,
            0,
            PROC_THREAD_ATTRIBUTE_MITIGATION_POLICY as usize,
            (&raw const mitigation_policy).cast(),
            std::mem::size_of::<u64>(),
            ptr::null_mut(),
            ptr::null(),
        ) == 0
        {
            return Err("UpdateProcThreadAttribute(MITIGATION_POLICY) failed".to_owned());
        }
        if UpdateProcThreadAttribute(
            attr_guard.ptr,
            0,
            PROC_THREAD_ATTRIBUTE_CHILD_PROCESS_POLICY as usize,
            (&raw const child_policy).cast(),
            std::mem::size_of::<u32>(),
            ptr::null_mut(),
            ptr::null(),
        ) == 0
        {
            return Err("UpdateProcThreadAttribute(CHILD_PROCESS_POLICY) failed".to_owned());
        }
    }

    // 5. Spawn suspended worker inside AppContainer, assign to JobObject, then ResumeThread!
    // SAFETY: Zero-initializing POD Win32 `STARTUPINFOEXW` before populating fields.
    let mut si: STARTUPINFOEXW = unsafe { std::mem::zeroed() };
    si.StartupInfo.cb = std::mem::size_of::<STARTUPINFOEXW>() as u32;
    si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    si.StartupInfo.hStdInput = stdin_r.0;
    si.StartupInfo.hStdOutput = stdout_w.0;
    si.StartupInfo.hStdError = stderr_w.0;
    si.lpAttributeList = attr_guard.ptr;

    let app_w: Vec<u16> = worker_bin
        .as_os_str()
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    let mut cmd_w: Vec<u16> = OsStr::new(&build_windows_worker_cmdline_with_schema_dir(
        worker_bin, schema_dir, quota,
    ))
    .encode_wide()
    .chain(std::iter::once(0))
    .collect();
    // SAFETY: Zero-initializing POD `PROCESS_INFORMATION` out-struct.
    let mut pi: PROCESS_INFORMATION = unsafe { std::mem::zeroed() };
    // SAFETY: All pointers in `si`, `app_w`, `cmd_w`, and `pi` are valid for the call duration.
    let created = unsafe {
        CreateProcessW(
            app_w.as_ptr(),
            cmd_w.as_mut_ptr(),
            ptr::null(),
            ptr::null(),
            1,
            EXTENDED_STARTUPINFO_PRESENT | CREATE_SUSPENDED | CREATE_NO_WINDOW,
            ptr::null(),
            ptr::null(),
            (&raw const si.StartupInfo).cast(),
            &raw mut pi,
        )
    };
    if created == 0 {
        return Err(format_windows_sandbox_failure(
            "win_appcontainer_runner.CreateProcessW",
            "AppContainer launch failed",
            profile,
        ));
    }
    let proc_guard = HandleGuard(pi.hProcess);
    let thread_guard = HandleGuard(pi.hThread);

    // SAFETY: Valid `job.0` and suspended `proc_guard.0` handle.
    if unsafe { AssignProcessToJobObject(job.0, proc_guard.0) } == 0 {
        // SAFETY: Terminating suspended child that failed JobObject containment.
        unsafe { TerminateProcess(proc_guard.0, 1) };
        return Err(format_windows_sandbox_failure(
            "win_appcontainer_runner.AssignProcessToJobObject",
            "failed before ResumeThread",
            profile,
        ));
    }
    // SAFETY: Resuming contained child thread after JobObject assignment succeeded.
    if unsafe { ResumeThread(thread_guard.0) } == u32::MAX {
        // SAFETY: Terminating job on ResumeThread failure.
        unsafe { TerminateJobObject(job.0, 1) };
        return Err(format_windows_sandbox_failure(
            "win_appcontainer_runner.ResumeThread",
            "failed on AppContainer worker",
            profile,
        ));
    }
    drop(thread_guard);
    // Close child pipe ends in parent so EOF propagates cleanly.
    drop(stdin_r);
    drop(stdout_w);
    drop(stderr_w);

    // 6. Exchange AXSB frame over anonymous pipes + drain stderr capped at 64 KiB.
    // SAFETY: Each parent pipe handle is exclusively owned and transferred to `File`.
    let mut stdin_file = unsafe { File::from_raw_handle(stdin_w.into_raw().cast()) };
    // SAFETY: Exclusively owned stdout read handle transferred to `File`.
    let mut stdout_file = unsafe { File::from_raw_handle(stdout_r.into_raw().cast()) };
    // SAFETY: Exclusively owned stderr read handle transferred to `File`.
    let mut stderr_file = unsafe { File::from_raw_handle(stderr_r.into_raw().cast()) };

    let stderr_handle = std::thread::spawn(move || {
        let mut buf = Vec::new();
        let _ = stderr_file
            .by_ref()
            .take(MAX_STDERR_DRAIN_BYTES as u64)
            .read_to_end(&mut buf);
        let _ = io::copy(&mut stderr_file, &mut io::sink());
        String::from_utf8_lossy(&buf).into_owned()
    });
    let req_clone = request.clone();
    let body_vec = body.to_vec();
    let stdin_handle = std::thread::spawn(move || {
        let _ = write_frame(&mut stdin_file, &req_clone, &body_vec);
        drop(stdin_file);
    });
    let stdout_handle =
        std::thread::spawn(move || read_frame::<_, WorkerResponse>(&mut stdout_file));

    // 7. Wall-clock watchdog (`max_cpu_seconds + 1s`): terminate entire JobObject on timeout.
    let timeout_ms = u32::try_from(quota.max_cpu_seconds.saturating_add(1).saturating_mul(1000))
        .unwrap_or(60_000);
    // SAFETY: Valid `proc_guard.0` handle.
    let wait_res = unsafe { WaitForSingleObject(proc_guard.0, timeout_ms) };
    let mut watchdog_killed = false;
    if wait_res == WAIT_TIMEOUT {
        watchdog_killed = true;
        // SAFETY: Valid `job.0` and `proc_guard.0` handles.
        unsafe {
            TerminateJobObject(job.0, 1);
            WaitForSingleObject(proc_guard.0, INFINITE);
        }
    }

    let mut raw_exit_code: u32 = 1;
    // SAFETY: Valid `proc_guard.0` handle and out-pointer.
    let exit_code = if unsafe { GetExitCodeProcess(proc_guard.0, &raw mut raw_exit_code) } != 0 {
        Some(raw_exit_code as i32)
    } else {
        None
    };

    let _ = stdin_handle.join();
    let stderr_capped = stderr_handle.join().unwrap_or_default();
    let (response, response_body) = match stdout_handle.join() {
        Ok(Ok((resp, rbody))) => (Some(resp), rbody),
        _ => (None, Vec::new()),
    };

    Ok(SandboxRunOutcome {
        response,
        response_body,
        exit_code,
        terminating_signal: None,
        watchdog_killed,
        stderr_capped,
        child_pid: Some(pi.dwProcessId),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn h12_display_name_profile_keeps_system_identity_and_limits_across_update_and_rollback()
    -> Result<(), String> {
        let quota = SandboxQuota::default_spreadsheet();

        // 1. Legacy profile (pre-update default).
        let legacy = resolve_windows_launch_profile(&quota, None)?;
        assert_eq!(
            legacy.profile.system_identity,
            DEFAULT_WINDOWS_APP_CONTAINER_PROFILE
        );
        assert_eq!(legacy.profile.display_name, DEFAULT_WINDOWS_DISPLAY_NAME);

        // 2. Updated display name (ASCII and Cyrillic).
        for updated_name in [
            "Axioma ERP Parser Sandbox (Installer v2)",
            "Песочница разбора Аксиома",
        ] {
            let updated = resolve_windows_launch_profile(&quota, Some(updated_name))?;
            assert_eq!(updated.profile.display_name, updated_name);
            assert_eq!(
                updated.profile.system_identity,
                legacy.profile.system_identity
            );
            assert_eq!(updated.contract, legacy.contract);
            assert_eq!(
                updated.contract.app_container_profile,
                "Axioma.ParserWorker"
            );
            assert_eq!(updated.contract.proc_thread_attribute_count, 4);
            assert_eq!(updated.contract.active_process_limit, 1);
            assert_eq!(
                updated.contract.child_process_policy,
                PROCESS_CREATION_CHILD_PROCESS_RESTRICTED
            );
        }

        // 3. Rollback to legacy profile restores the exact original display name & contract.
        let rolled_back =
            resolve_windows_launch_profile(&quota, Some(DEFAULT_WINDOWS_DISPLAY_NAME))?;
        assert_eq!(rolled_back, legacy);
        Ok(())
    }

    #[test]
    fn h12_invalid_display_name_fails_closed_with_source_rollback_and_retry() -> Result<(), String>
    {
        let quota = SandboxQuota::default_spreadsheet();
        let too_long = "A".repeat(MAX_WINDOWS_DISPLAY_NAME_UTF16 + 1);
        for bad in ["", "   ", "bad\0name", "line1\nline2", too_long.as_str()] {
            let err = resolve_windows_launch_profile(&quota, Some(bad))
                .err()
                .ok_or_else(|| format!("expected refusal for display_name={bad:?}"))?;
            assert!(
                err.contains("win_appcontainer_runner.profile.display_name"),
                "missing source in error: {err}"
            );
            assert!(
                err.contains("rollback="),
                "missing rollback hint in error: {err}"
            );
            assert!(
                err.contains("no unsandboxed fallback executed"),
                "missing no-fallback guarantee in error: {err}"
            );
            assert!(
                err.contains("Axioma.ParserWorker"),
                "missing system identity in error: {err}"
            );
            assert!(
                !err.contains('\0') && !err.contains('\n') && !err.contains('\r'),
                "control characters must be escaped in error: {err:?}"
            );
        }

        // Retry with valid legacy profile succeeds cleanly.
        let recovered = resolve_windows_launch_profile(&quota, None)?;
        assert_eq!(recovered.profile.display_name, DEFAULT_WINDOWS_DISPLAY_NAME);
        Ok(())
    }

    #[test]
    fn h12_display_name_utf16_boundaries_and_default_policy_alignment() -> Result<(), String> {
        let quota = SandboxQuota::default_spreadsheet();

        // Default profile matches legacy contract and WindowsJobObjectWfp OS policy.
        let default_profile = WindowsAppContainerProfile::default();
        assert_eq!(
            default_profile,
            WindowsAppContainerProfile::default_axioma()
        );
        let resolved_default = resolve_windows_launch_profile(&quota, None)?;
        assert_eq!(resolved_default.profile, default_profile);
        assert_eq!(
            resolved_default.contract,
            windows_contract_for_quota(&quota)
        );
        let policy = crate::os_sandbox_runner::OsSandboxPolicy {
            backend: crate::os_sandbox_runner::OsSandboxBackend::WindowsJobObjectWfp,
            quota: quota.clone(),
            ..crate::os_sandbox_runner::OsSandboxPolicy::default()
        };
        crate::os_sandbox_runner::verify_os_sandbox_policy(&policy)
            .map_err(|e| format!("WindowsJobObjectWfp policy failed: {e:?}"))?;

        // Exact UTF-16 limit (256 units): ASCII, Cyrillic (512 UTF-8 bytes), and surrogate pairs (128 emoji).
        let ascii_256 = "A".repeat(MAX_WINDOWS_DISPLAY_NAME_UTF16);
        assert_eq!(
            ascii_256.encode_utf16().count(),
            MAX_WINDOWS_DISPLAY_NAME_UTF16
        );
        let p_ascii = resolve_windows_launch_profile(&quota, Some(&ascii_256))?;
        assert_eq!(p_ascii.contract, resolved_default.contract);

        let cyrillic_256 = "А".repeat(MAX_WINDOWS_DISPLAY_NAME_UTF16);
        assert!(cyrillic_256.len() > MAX_WINDOWS_DISPLAY_NAME_UTF16);
        assert_eq!(
            cyrillic_256.encode_utf16().count(),
            MAX_WINDOWS_DISPLAY_NAME_UTF16
        );
        let p_cyr = resolve_windows_launch_profile(&quota, Some(&cyrillic_256))?;
        assert_eq!(p_cyr.contract, resolved_default.contract);

        let emoji_256_units = "😀".repeat(MAX_WINDOWS_DISPLAY_NAME_UTF16 / 2);
        assert_eq!(
            emoji_256_units.chars().count(),
            MAX_WINDOWS_DISPLAY_NAME_UTF16 / 2
        );
        assert_eq!(
            emoji_256_units.encode_utf16().count(),
            MAX_WINDOWS_DISPLAY_NAME_UTF16
        );
        let p_emoji = resolve_windows_launch_profile(&quota, Some(&emoji_256_units))?;
        assert_eq!(p_emoji.contract, resolved_default.contract);

        // One surrogate pair past the limit (129 chars = 258 UTF-16 units) must fail closed.
        let emoji_258_units = "😀".repeat(MAX_WINDOWS_DISPLAY_NAME_UTF16 / 2 + 1);
        assert!(emoji_258_units.chars().count() < MAX_WINDOWS_DISPLAY_NAME_UTF16);
        let err = resolve_windows_launch_profile(&quota, Some(&emoji_258_units))
            .err()
            .ok_or_else(|| "expected refusal for 258 UTF-16 units".to_owned())?;
        assert!(err.contains("258 UTF-16 units exceeds limit 256"), "{err}");
        assert!(err.contains("no unsandboxed fallback executed"), "{err}");
        Ok(())
    }

    #[test]
    fn h12_incompatible_contract_or_identity_is_rejected_without_fallback() -> Result<(), String> {
        let quota = SandboxQuota::default_spreadsheet();
        let base_contract = windows_contract_for_quota(&quota);
        let profile = WindowsAppContainerProfile::new("Updated Display Name")?;

        let mut bad_identity = base_contract.clone();
        bad_identity.app_container_profile = "Other.ParserWorker";
        let err = validate_windows_sandbox_contract(&bad_identity, &profile)
            .err()
            .ok_or_else(|| "expected mismatch refusal".to_owned())?;
        assert!(err.contains("win_appcontainer_runner.contract.app_container_profile"));
        assert!(err.contains("no unsandboxed fallback executed"));

        let mut bad_attrs = base_contract.clone();
        bad_attrs.proc_thread_attribute_count = 3;
        assert!(
            validate_windows_sandbox_contract(&bad_attrs, &profile)
                .err()
                .is_some_and(|e| e.contains("proc_thread_attribute_count"))
        );

        let mut bad_procs = base_contract.clone();
        bad_procs.active_process_limit = 2;
        assert!(
            validate_windows_sandbox_contract(&bad_procs, &profile)
                .err()
                .is_some_and(|e| e.contains("active_process_limit"))
        );

        let mut bad_child = base_contract.clone();
        bad_child.child_process_policy = 0;
        assert!(
            validate_windows_sandbox_contract(&bad_child, &profile)
                .err()
                .is_some_and(|e| e.contains("child_process_policy"))
        );

        let mut bad_mitigation = base_contract.clone();
        bad_mitigation.mitigation_policy_mask =
            PROCESS_CREATION_MITIGATION_POLICY_WIN32K_SYSTEM_CALL_DISABLE_ALWAYS_ON;
        assert!(
            validate_windows_sandbox_contract(&bad_mitigation, &profile)
                .err()
                .is_some_and(|e| e.contains("mitigation_policy_mask"))
        );

        let bad_profile = WindowsAppContainerProfile {
            system_identity: "Other.ParserWorker",
            display_name: "Updated Display Name".to_owned(),
        };
        assert!(
            validate_windows_sandbox_contract(&base_contract, &bad_profile)
                .err()
                .is_some_and(|e| e.contains("win_appcontainer_runner.profile.system_identity"))
        );

        // Restored valid contract succeeds.
        validate_windows_sandbox_contract(&base_contract, &profile)?;
        Ok(())
    }
}
