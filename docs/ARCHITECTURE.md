# System Architecture & Technical Specifications

LexOS relies on a highly specialized Bare-Metal architecture designed to strip away the unneeded complexities of modern desktop Linux distributions, while retaining full hardware compatibility (Xorg, DHCP, GPU acceleration) necessary for high-performance edge computing.

## 1. The Partitioning Matrix

The LexOS physical drive is structured into a partition layout that ensures strict separation between boot assets, the immutable core system, and mutable user storage.

> [!NOTE]
> The default 7-partition layout below represents the **NVMe Bare-Metal Target (~1TB)**. For USB deployment via `build_usb_image.sh`, LexOS uses a scaled-down 3-partition minimum layout (P1 Boot, P2 Sovereign Root, P3 Cartridge Storage) fitting entirely within ~4GB of space. 

| Partition | Target Size | Format | Purpose |
| :--- | :--- | :--- | :--- |
| **P1** | 1G | vfat | **EFI Boot** - Holds the GRUB bootloader (`/EFI/BOOT/BOOTX64.EFI`). |
| **P2** | 4G | ext4 | **Boot** - Holds the Kernel (`vmlinuz`) and the dynamically compiled `initramfs.img`. |
| **P3** | 80G / 3G | ext4 | **Cartridge Storage** - Hosts the compressed `efemerides.sqfs` and other Ring 3 Cartridges. |
| **P4** | 120G | ext4 | **Z0 Orchestrator** - *(Speculative/Target)* Reserved for future expansion of the Z0 Orchestration layer. |
| **P5** | 300G | ext4 | **Lexicon Core** - Persistent storage for the Lexicon Core engines. |
| **P6** | 300G | ext4 | **Cartridge Data** - Immutable / Mutable storage specifically allocated for Cartridges (`.sqfs`). |
| **P7** | ~126G | ext4 / f2fs | **Telemetry / Logs** - Writable block for debug and telemetry history. (f2fs/noatime recommended on Flash storage to reduce wear). |

## 2. The `kiosk_pid1` Orchestrator (Rust)

Instead of relying on standard init systems like `systemd` or `sysvinit`, LexOS boots directly into a custom PID 1 written in Rust (`kiosk_pid1`). 

> [!IMPORTANT]
> **Safety & Panic Handling:** The orchestrator utilizes Rust with the `unsafe` surface area minimized and strictly isolated to mandatory syscalls (`mount`, `chroot`). Since a PID 1 crash inherently brings down the OS, `kiosk_pid1` is compiled with `panic = "abort"`. A custom panic hook traps fatal errors to dump a backtrace to the console and `kmsg`, waiting 10 seconds before letting the kernel execute a hard abort to avoid system state corruption.

### Boot Sequence
1. **Hardware Probing**: The PID 1 reads `/sys/class/input` and `modalias` to dynamically execute `modprobe` for critical drivers (`usbhid`, `evdev`, `i2c_hid`, `r8169`). This guarantees that USB keyboards, mice, and Ethernet cards are initialized before the UI loads.
2. **Mounting the Cell**: The orchestrator searches for the physical USB partitions (e.g., `/dev/sdc3`), mounts it, and prepares the OverlayFS (see below).
3. **Execution Handoff**: The PID 1 invokes `chroot` to enter the provisioned cell and hands over execution to `/opt/lexicon/start_efem_cell.sh`.

## 3. The Immutable OverlayFS Sandwich

LexOS utilizes an Overlay Filesystem to guarantee that the Kiosk Cell (P3) is completely protected from physical write-wear, such as browser cache, logs, or user downloads.

```mermaid
graph TD;
    RAM[Upper Layer: tmpfs RAM] --> Overlay[Merged OverlayFS]
    SQFS[Lower Layer: rootfs.sqfs P3] --> Overlay
    Overlay --> Chroot[Chroot Execution Environment]
```

* **Lower Layer**: The read-only `rootfs.sqfs` stored on Partition 3.
* **Upper Layer**: A volatile `tmpfs` mounted directly in the host's RAM.
* **Result**: When Chromium runs or the Telemetry Daemon writes to `/tmp/telemetry.json`, the data is written directly to RAM. Upon Reboot (e.g., pressing `F12`), the upper layer is discarded and a bind-identical lower layer is remounted on the next boot, effectively resetting the environment to its base state without touching the physical flash medium.

## 4. The UI & Hardware Acceleration Stack

Unlike early prototypes that relied on `Xvfb` (Virtual Framebuffer) and software rendering, the modern LexOS Kiosk Edition runs a full **Xorg** server.

1. **Window Manager**: `Openbox` configured without decorations or window borders (`rc.xml`).
2. **Frontend**: `google-chrome-stable --kiosk`.
3. **GPU Support (Target)**: The `initramfs` currently prioritizes open-source firmware (Intel, AMD) to ensure WebGL and hardware-accelerated video decoding are available. *Note: Support for proprietary Nvidia drivers (`nvidia-kms`) or Nouveau is an ongoing integration target and is heavily hardware-dependent.*
