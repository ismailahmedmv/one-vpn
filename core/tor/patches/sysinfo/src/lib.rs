//! Minimal, zero-dependency `sysinfo` 0.38.4-compatible shim for `tor-memquota`.
//!
//! Avoids macOS-only `libc::proc_pidinfo` symbols that fail to compile on iOS
//! (`aarch64-apple-ios` / `aarch64-apple-ios-sim`) and ensures `tor-memquota`
//! respects iOS Network Extension's 50 MiB Jetsam ceiling.

#[derive(Debug, Clone, Copy, Default)]
pub struct MemoryRefreshKind {
    ram: bool,
}

impl MemoryRefreshKind {
    pub fn nothing() -> Self {
        Self { ram: false }
    }

    pub fn with_ram(mut self) -> Self {
        self.ram = true;
        self
    }
}

#[derive(Debug, Clone, Copy)]
pub struct CGroupLimits {
    pub total_memory: u64,
}

#[derive(Debug, Default)]
pub struct System {
    total_mem: u64,
}

impl System {
    pub fn new() -> Self {
        Self {
            total_mem: default_memory_budget_bytes(),
        }
    }

    pub fn refresh_memory_specifics(&mut self, _kind: MemoryRefreshKind) {
        self.total_mem = default_memory_budget_bytes();
    }

    pub fn total_memory(&self) -> u64 {
        self.total_mem
    }

    pub fn cgroup_limits(&self) -> Option<CGroupLimits> {
        None
    }
}

fn default_memory_budget_bytes() -> u64 {
    if cfg!(target_os = "ios") {
        // iOS NEPacketTunnelProvider has a 50 MiB Jetsam limit; report 48 MiB so
        // tor-memquota enforces tight, safe mobile bounds.
        48 * 1024 * 1024
    } else if cfg!(target_os = "android") {
        256 * 1024 * 1024
    } else {
        512 * 1024 * 1024
    }
}
