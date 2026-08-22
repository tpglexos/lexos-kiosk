// kiosk_pid1/src/main.rs
// Sovereign Kiosk OS — PID 1 (Independent from lexicon_core)
//
// Boot Sequence:
//   1. Mount kernel virtual filesystems (proc, sys, dev)
//   2. Bring up loop device modules
//   3. Probe and mount Sovereign Root (P2) — identifies by .kiosk_sovereign_root
//   4. Mount Kiosk Cell Base (P3) as READ-ONLY
//   5. Set up OverlayFS over P3 (lower=P3, upper=tmpfs, work=tmpfs)
//      → All writes are trapped into RAM. P3 is never modified.
//   6. chroot into the overlay and exec start_efem_cell.sh

#![allow(dead_code)]

use std::ffi::CString;
use std::path::Path;
use std::thread;
use std::time::Duration;
use std::io::{Read, Seek, SeekFrom};
use std::fs::File;

fn log(msg: &str) {
    // Write to serial console and kernel log directly
    let _ = std::fs::write("/dev/kmsg", format!("[KioskPID1] {}\n", msg));
    eprintln!("[KioskPID1] {}", msg);
}

fn is_ext4(device: &str) -> bool {
    if let Ok(mut f) = File::open(device) {
        if f.seek(SeekFrom::Start(1080)).is_ok() {
            let mut magic = [0u8; 2];
            if f.read_exact(&mut magic).is_ok() {
                // 0xEF53 in little endian is [0x53, 0xEF]
                return magic == [0x53, 0xEF];
            }
        }
    }
    false
}

fn try_mkdir(path: &str) {
    unsafe {
        let cpath = CString::new(path).unwrap();
        libc::mkdir(cpath.as_ptr(), 0o755);
    }
}

fn mount_fs(src: &str, target: &str, fstype: &str, flags: u64, opts: Option<&str>) -> bool {
    unsafe {
        let src_c   = CString::new(src).unwrap();
        let tgt_c   = CString::new(target).unwrap();
        let fs_c    = CString::new(fstype).unwrap();
        let opts_c  = opts.map(|o| CString::new(o).unwrap());
        let opts_ptr = opts_c.as_ref().map_or(std::ptr::null(), |c| c.as_ptr() as *const libc::c_void);

        libc::mount(
            src_c.as_ptr(),
            tgt_c.as_ptr(),
            fs_c.as_ptr(),
            flags,
            opts_ptr,
        ) == 0
    }
}

fn umount(target: &str) {
    unsafe {
        let c = CString::new(target).unwrap();
        libc::umount(c.as_ptr());
    }
}

fn pstore(msg: &str) {
    let _ = std::fs::OpenOptions::new()
        .create(true).append(true)
        .open("/run/kiosk_boot.log")
        .map(|mut f| { use std::io::Write; let _ = writeln!(f, "{}", msg); });
}

fn mount_virtfs() {
    log("Mounting virtual filesystems...");
    try_mkdir("/proc");
    try_mkdir("/sys");
    try_mkdir("/dev");
    try_mkdir("/run");
    try_mkdir("/tmp");

    mount_fs("proc",   "/proc", "proc",   0, None);
    mount_fs("sysfs",  "/sys",  "sysfs",  0, None);
    
    if !mount_fs("devtmpfs", "/dev", "devtmpfs", 0, None) {
        let err = std::io::Error::last_os_error();
        log(&format!("CRITICAL ERROR: Failed to mount devtmpfs on /dev! OS Error: {}", err));
    } else {
        log("Successfully mounted devtmpfs on /dev");
    }

    mount_fs("tmpfs",  "/run",  "tmpfs",  0, Some("mode=0755"));
    mount_fs("tmpfs",  "/tmp",  "tmpfs",  0, None);

    // devpts for terminal support in chroot
    try_mkdir("/dev/pts");
    mount_fs("devpts", "/dev/pts", "devpts", 0, Some("gid=5,mode=0620"));

    // /dev/shm for Efemerides framebuffer
    try_mkdir("/dev/shm");
    mount_fs("tmpfs", "/dev/shm", "tmpfs", 0, Some("size=512m"));
}

fn load_modules() {
    log("Loading core kernel modules...");
    let core_modules = [
        "overlay", "ext4", "vfat", "loop", "squashfs",
        "nvme", "nvme_core", "xhci_pci", "ehci_pci",
        "usbhid", "hid_generic", "evdev"
    ];
    for m in core_modules.iter() {
        let _ = std::process::Command::new("/sbin/modprobe").arg(m).output();
    }

    log("Starting Two-Pass Hardware Probe (mdev & modalias)...");
    
    // Pass 1: Bring up primary controllers and buses
    log("[Probe Pass 1] Scanning primary buses...");
    let _ = std::process::Command::new("/sbin/mdev").arg("-s").output();
    let _ = std::process::Command::new("sh")
        .arg("-c")
        .arg("for m in $(cat /sys/bus/*/devices/*/modalias 2>/dev/null); do /sbin/modprobe \"$m\" 2>/dev/null; done")
        .output();

    // Sleep to allow physical USB/I2C electrical enumeration
    log("Waiting 1.5 seconds for hardware enumeration...");
    thread::sleep(Duration::from_millis(1500));

    // Pass 2: Probe attached devices (keyboards, mice, touchpads)
    log("[Probe Pass 2] Scanning discovered peripherals...");
    let _ = std::process::Command::new("/sbin/mdev").arg("-s").output();
    let _ = std::process::Command::new("sh")
        .arg("-c")
        .arg("for m in $(cat /sys/bus/*/devices/*/modalias 2>/dev/null); do /sbin/modprobe \"$m\" 2>/dev/null; done")
        .output();

    // Fallback: force direct insmod for overlay just in case
    let uname = unsafe {
        let mut u: libc::utsname = std::mem::zeroed();
        libc::uname(&mut u);
        std::ffi::CStr::from_ptr(u.release.as_ptr()).to_string_lossy().into_owned()
    };
    let overlay_path = format!("/lib/modules/{}/kernel/fs/overlay/overlay.ko", uname);
    if Path::new(&overlay_path).exists() {
        let out = std::process::Command::new("/sbin/insmod")
            .arg(&overlay_path)
            .output();
        if let Ok(o) = out {
            if o.status.success() {
                log("Direct insmod for overlay.ko succeeded.");
            } else {
                let err = String::from_utf8_lossy(&o.stderr);
                if !err.contains("File exists") {
                    log(&format!("insmod overlay.ko failed: {}", err));
                }
            }
        }
    } else {
        log(&format!("WARNING: {} not found!", overlay_path));
    }
}

/// Find and mount the Sovereign Root (P2) partition.
/// Identified by the .kiosk_sovereign_root sentinel file.
fn mount_sovereign_root() -> bool {
    try_mkdir("/mnt/sovereign");

    let mut candidates = Vec::new();
    for i in 1..=9 {
        candidates.push(format!("/dev/sda{}", i));
        candidates.push(format!("/dev/sdb{}", i));
        candidates.push(format!("/dev/sdc{}", i));
        candidates.push(format!("/dev/sdd{}", i));
        candidates.push(format!("/dev/vda{}", i));
        candidates.push(format!("/dev/vdb{}", i));
        candidates.push(format!("/dev/nvme0n1p{}", i));
        candidates.push(format!("/dev/nvme1n1p{}", i));
        candidates.push(format!("/dev/mmcblk0p{}", i));
    }

    log("Probing Sovereign Root partition (Hardware Polling Mode)...");
    let max_retries = 30; // 30 * 500ms = 15s

    let mut found_any_dev = false;
    for attempt in 1..=max_retries {
        for part in candidates.iter() {
            if !Path::new(part).exists() { 
                continue; 
            }
            if !found_any_dev {
                log(&format!("At least one block device found in /dev! Example: {}", part));
                found_any_dev = true;
            }
            if !is_ext4(part) {
                continue;
            }
            if mount_fs(part, "/mnt/sovereign", "ext4", 0, None) {
                if Path::new("/mnt/sovereign/.kiosk_sovereign_root").exists() {
                    log(&format!("Sovereign Root found on {} (Attempt {}/{})", part, attempt, max_retries));
                    pstore(&format!("sovereign_root={}", part));
                    return true;
                } else {
                    log(&format!("Mounted {} successfully, but .kiosk_sovereign_root was NOT FOUND! Unmounting...", part));
                }
                umount("/mnt/sovereign");
            } else {
                let err = std::io::Error::last_os_error();
                // Only log failures intermittently to avoid spamming the screen 30 times a second
                if attempt == 1 || attempt % 5 == 0 {
                    log(&format!("Failed to mount {} as ext4. OS Error: {}", part, err));
                }
            }
        }
        thread::sleep(Duration::from_millis(500));
    }

    if !found_any_dev {
        log("CRITICAL: No candidates existed in /dev! Is devtmpfs working?");
    }
    log("CRITICAL: Hardware timeout. No Sovereign Root partition found after 15 seconds!");
    pstore("sovereign_root=NOT_FOUND");
    false
}

/// Mount Cartridge Storage (P3) in READ-ONLY mode, loop-mount the efemerides.sqfs cartridge,
/// then layer OverlayFS on top.
/// Result: /mnt/kiosk_cell — writable view backed entirely by RAM.
/// The physical P3 partition is NEVER written to.
fn mount_kiosk_cell_with_overlayfs() -> bool {
    // --- Step A: Mount Cartridge Storage (P3) ---
    try_mkdir("/mnt/cartridge_storage");

    let mut candidates = Vec::new();
    for i in 1..=9 {
        candidates.push(format!("/dev/sda{}", i));
        candidates.push(format!("/dev/sdb{}", i));
        candidates.push(format!("/dev/sdc{}", i));
        candidates.push(format!("/dev/sdd{}", i));
        candidates.push(format!("/dev/vda{}", i));
        candidates.push(format!("/dev/vdb{}", i));
        candidates.push(format!("/dev/nvme0n1p{}", i));
        candidates.push(format!("/dev/nvme1n1p{}", i));
        candidates.push(format!("/dev/mmcblk0p{}", i));
    }

    let mut cell_part = String::new();
    
    // NEW LOGIC: Check if Cartridge is inside Sovereign Root to avoid EXT4 RO/RW block conflicts
    if Path::new("/mnt/sovereign/efemerides.sqfs").exists() {
        log("Cartridge Storage found inside Sovereign Root! Using bind mount...");
        if mount_fs("/mnt/sovereign", "/mnt/cartridge_storage", "", libc::MS_BIND as u64, None) {
            pstore("cartridge_storage=BIND_SOVEREIGN");
            cell_part = "/mnt/sovereign".to_string();
        } else {
            log("CRITICAL: Failed to bind-mount Sovereign Root to Cartridge Storage!");
        }
    } else {
        let max_retries = 30; // 30 * 500ms = 15s
        log("Probing Cartridge Storage partition (Hardware Polling Mode)...");

        for attempt in 1..=max_retries {
            for part in candidates.iter() {
                if !Path::new(part).exists() { continue; }
                if !is_ext4(part) { continue; }
                // MS_RDONLY = 1
                if mount_fs(part, "/mnt/cartridge_storage", "ext4", libc::MS_RDONLY as u64, None) {
                    if Path::new("/mnt/cartridge_storage/efemerides.sqfs").exists() {
                        log(&format!("Cartridge Storage found on {} (Attempt {}/{})", part, attempt, max_retries));
                        pstore(&format!("cartridge_storage={}", part));
                        cell_part = part.to_string();
                        break;
                    } else {
                        log(&format!("CRITICAL: Mounted P3 successfully, but efemerides.sqfs is MISSING! Is the image corrupted? Unmounting..."));
                    }
                    umount("/mnt/cartridge_storage");
                }
            }
            if !cell_part.is_empty() { break; }
            thread::sleep(Duration::from_millis(500));
        }
    }

    if cell_part.is_empty() {
        log("CRITICAL: Hardware timeout. No Cartridge Storage containing efemerides.sqfs found after 15 seconds!");
        return false;
    }

    // --- Step A.2: Loop-mount the Cartridge ---
    try_mkdir("/mnt/kiosk_lower");
    
    // Validate sqfs file exists and is not empty before looping
    let sqfs_meta = std::fs::metadata("/mnt/cartridge_storage/efemerides.sqfs");
    if sqfs_meta.is_err() || sqfs_meta.unwrap().len() == 0 {
        log("CRITICAL: efemerides.sqfs is missing or 0 bytes after Cartridge selection!");
        return false;
    }

    log("Loop-mounting efemerides.sqfs...");
    let loop_out = std::process::Command::new("/bin/mount")
        .arg("-t").arg("squashfs")
        .arg("-o").arg("loop,ro")
        .arg("/mnt/cartridge_storage/efemerides.sqfs")
        .arg("/mnt/kiosk_lower")
        .output();
        
    if let Ok(o) = loop_out {
        if !o.status.success() {
            let err = String::from_utf8_lossy(&o.stderr);
            log(&format!("CRITICAL: Loop mount failed: {}", err));
            return false;
        }
    } else {
        log("CRITICAL: Failed to execute /bin/mount for loop device.");
        return false;
    }

    // --- Step B: Create RAM layers for OverlayFS ---
    // We use a single tmpfs and create upper/ and work/ inside it.
    try_mkdir("/mnt/kiosk_ram");
    if !mount_fs("tmpfs", "/mnt/kiosk_ram", "tmpfs", 0, Some("size=512m")) {
        log("CRITICAL: Failed to mount tmpfs for OverlayFS layers!");
        return false;
    }

    let _ = std::fs::create_dir_all("/mnt/kiosk_ram/upper");
    let _ = std::fs::create_dir_all("/mnt/kiosk_ram/work");

    // --- Step C: Mount OverlayFS ---
    let mut lowerdirs = String::from("/mnt/kiosk_lower");

    // --- CARTUCHOS DE BOOT (Hardware & Core) ---
    // Cartuchos de aplicaciones (Bunker, Demoscene) NO se cargan en PID1,
    // se dejan en /mnt/cartridge_storage para carga en tiempo de ejecución.
    let boot_cartridges = ["expansion-drivers.sqfs", "wasm_desktop.sqfs"];
    
    for ext in boot_cartridges {
        let cart_path = format!("/mnt/cartridge_storage/{}", ext);
        if std::path::Path::new(&cart_path).exists() {
            let mnt_dir = format!("/mnt/kiosk_{}", ext.replace(".sqfs", ""));
            try_mkdir(&mnt_dir);
            log(&format!("GROG: Auto-inyectando cartucho CORE {}...", ext));
            let exp_out = std::process::Command::new("/bin/mount")
                .arg("-t").arg("squashfs")
                .arg("-o").arg("loop,ro")
                .arg(&cart_path)
                .arg(&mnt_dir)
                .output();
            if let Ok(o) = exp_out {
                if o.status.success() {
                    lowerdirs = format!("{}:{}", mnt_dir, lowerdirs);
                    log(&format!("GROG: {} inyectado correctamente en OverlayFS", ext));
                } else {
                    log(&format!("GROG ERROR: Fallo al montar {}", ext));
                }
            }
        }
    }

    let overlay_opts = format!("lowerdir={},upperdir=/mnt/kiosk_ram/upper,workdir=/mnt/kiosk_ram/work", lowerdirs);

    if !mount_fs("overlay", "/mnt/kiosk_cell", "overlay", 0, Some(&overlay_opts)) {
        log("CRITICAL: OverlayFS mount failed! Check if 'overlay' kernel module is loaded.");
        return false;
    }

    log("OverlayFS active: efemerides.sqfs (read-only) + RAM (upper). Pendrive is IMMUTABLE.");
    pstore("overlayfs=active");
    true
}

/// Bind-mount essential kernel namespaces into chroot jail before exec'ing init script.
fn bind_mount_kernel_ns(cell: &str) {
    for (src, rel) in &[
        ("/proc",    "proc"),
        ("/sys",     "sys"),
        ("/dev",     "dev"),
        ("/dev/pts", "dev/pts"),
        ("/dev/shm", "dev/shm"),
        ("/run",     "run"),
        ("/tmp",     "tmp"),
    ] {
        let target = format!("{}/{}", cell, rel);
        let _ = std::fs::create_dir_all(&target);
        // MS_BIND = 4096
        mount_fs(src, &target, "", libc::MS_BIND as u64, None);
    }
    // Inject host resolv.conf for network in chroot
    let _ = std::fs::copy("/etc/resolv.conf", format!("{}/etc/resolv.conf", cell));
}

/// Write a minimal /etc/hosts into the chroot to avoid DNS failures.
fn write_hosts(cell: &str) {
    let hosts = "127.0.0.1 localhost\n::1 localhost\n";
    let _ = std::fs::write(format!("{}/etc/hosts", cell), hosts);
}

fn main() {
    // ── KioskPID1 Panic Handler ──
    // Because Cargo.toml defines `panic = "abort"`, a panic here will crash the kernel.
    // We trap it first to dump the stack trace to dmesg/console before the hard abort.
    std::panic::set_hook(Box::new(|info| {
        let msg = match info.payload().downcast_ref::<&'static str>() {
            Some(s) => *s,
            None => match info.payload().downcast_ref::<String>() {
                Some(s) => &s[..],
                None => "Box<dyn Any>",
            },
        };
        let location = info.location().unwrap_or_else(|| std::panic::Location::caller());
        eprintln!("\n\n[KioskPID1] FATAL PANIC: '{}' at {}", msg, location);
        eprintln!("[KioskPID1] System halted. Restarting kernel in 10 seconds...");
        log(&format!("FATAL PANIC: '{}' at {}", msg, location));
        std::thread::sleep(std::time::Duration::from_secs(10));
    }));

    // ---------- 1. Virtual Filesystems ----------
    mount_virtfs();
    let splash = r#"
██╗     ███████╗██╗  ██╗     ██████╗ ███████╗
██║     ██╔════╝╚██╗██╔╝    ██╔═══██╗██╔════╝
██║     █████╗   ╚███╔╝     ██║   ██║███████╗
██║     ██╔══╝   ██╔██╗     ██║   ██║╚════██║
███████╗███████╗██╔╝ ██╗    ╚██████╔╝███████║
╚══════╝╚══════╝╚═╝  ╚═╝     ╚═════╝ ╚══════╝
      K I O S K   E D I T I O N
"#;
    log(splash);
    std::thread::sleep(std::time::Duration::from_millis(500));
    log("=== LEX OS KIOSK EDITION — PID 1 BOOT ===");
    pstore("boot_start");

    // ---------- 2. Kernel Modules ----------
    load_modules();

    // Small delay for USB device enumeration
    std::thread::sleep(std::time::Duration::from_millis(1500));

    // ---------- 3. Sovereign Root (P2) ----------
    let sovereign_ok = mount_sovereign_root();
    if !sovereign_ok {
        log("Boot halted: Sovereign Root unavailable.");
        loop { std::thread::sleep(std::time::Duration::from_secs(5)); }
    }

    // ---------- 4 & 5. Kiosk Cell with OverlayFS ----------
    let cell_ok = mount_kiosk_cell_with_overlayfs();
    if !cell_ok {
        log("Boot halted: Kiosk Cell unavailable.");
        loop { std::thread::sleep(std::time::Duration::from_secs(5)); }
    }

    let cell = "/mnt/kiosk_cell";

    // ---------- 6. Bind-mount kernel namespaces ----------
    bind_mount_kernel_ns(cell);
    write_hosts(cell);

    log("Executing start_efem_cell.sh inside OverlayFS jail...");
    pstore("chroot_exec=start");

    // chroot and exec the kiosk init script
    let script = "/opt/lexicon/start_efem_cell.sh";
    unsafe {
        let cell_c   = CString::new(cell).unwrap();
        let script_c = CString::new(script).unwrap();
        let bash_c   = CString::new("/bin/bash").unwrap();

        // chroot into kiosk_cell
        if libc::chroot(cell_c.as_ptr()) != 0 {
            log("CRITICAL: chroot() failed!");
            loop { std::thread::sleep(std::time::Duration::from_secs(5)); }
        }
        // chdir to new root
        let root_c = CString::new("/").unwrap();
        libc::chdir(root_c.as_ptr());

        // exec bash start_efem_cell.sh — replaces this process
        let argv: Vec<*const libc::c_char> = vec![
            bash_c.as_ptr(),
            script_c.as_ptr(),
            std::ptr::null(),
        ];
        let envp_str = "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\0HOME=/root\0DISPLAY=:99\0";
        let env_path  = CString::new("PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin").unwrap();
        let env_home  = CString::new("HOME=/root").unwrap();
        let env_disp  = CString::new("DISPLAY=:99").unwrap();
        let env_py    = CString::new("PYTHONUNBUFFERED=1").unwrap();
        let envp: Vec<*const libc::c_char> = vec![
            env_path.as_ptr(),
            env_home.as_ptr(),
            env_disp.as_ptr(),
            env_py.as_ptr(),
            std::ptr::null(),
        ];

        let _ = envp_str; // suppress unused warning
        libc::execve(bash_c.as_ptr(), argv.as_ptr(), envp.as_ptr());

        // If execve returns, something went wrong
        let err = std::io::Error::last_os_error();
        log(&format!("CRITICAL: execve() failed with OS Error: {}", err));
        loop { std::thread::sleep(std::time::Duration::from_secs(5)); }
    }
}
