# LexOS Kiosk - Open Core Edition

Welcome to **LexOS Kiosk**, a sovereign, hardware-accelerated Linux environment designed to run WebAssembly and cognitive workloads in a secure, bare-metal container.

LexOS uses an **"Open Core"** architecture: the base operating system, hardware drivers, and the Chromium-based telemetry dashboard are fully open. However, the system is designed to load modular **Cartridges** (`.sqfs` files) at runtime, allowing you to inject your own proprietary engines, AI models, or rendering pipelines without altering the base system.

## 🚀 Installation (Baremetal)

The release contains a complete, bootable disk image (`lexos_kiosk_edition.img`). You can flash this image directly to a USB drive (8GB or larger) to boot LexOS on any UEFI-compatible x86_64 system.

### Option A: Using `dd` (Linux / macOS)
```bash
sudo dd if=lexos_kiosk_edition.img of=/dev/sdX bs=4M status=progress
sync
```
*(Replace `/dev/sdX` with your actual USB drive device).*

### Option B: Using BalenaEtcher (Windows / Mac / Linux)
1. Download [BalenaEtcher](https://etcher.balena.io/).
2. Select the `lexos_kiosk_edition.img` file.
3. Select your USB drive and click **Flash**.

---

## 🏗️ Architecture & Partitions

When you flash the image, it creates three partitions:
1. **P1: EFI System Partition (FAT32)** - Contains systemd-boot and the LexOS Kernel.
2. **P2: Sovereign Root (ext4)** - The read-only base operating system.
3. **P3: Cartridge Storage (ext4)** - The modular storage partition where `.sqfs` cartridges are placed.

At boot, LexOS mounts **P3 (Cartridge Storage)** and injects any valid `.sqfs` files directly into the live filesystem using OverlayFS.

## 🧩 Injecting Custom Cartridges

By default, this Open Core release comes with the **Efemérides Dashboard** (F1) and **Telemetry** (F9) cartridges. The **F3 (WASM Desktop)** slot is left intentionally empty for you to deploy your own code.

To build your own cartridge and run it on LexOS:

### 1. Build your Web App
Create a standard HTML/JS/WASM application. The entry point must be `index.html`.
```bash
mkdir -p my_cartridge/opt/lexicon/wasm_desktop
# Place your index.html, JS, and WASM files here
```

### 2. Package as a SquashFS Cartridge
You will need the `squashfs-tools` package (`apt install squashfs-tools`).
```bash
mksquashfs my_cartridge wasm_desktop.sqfs -comp zstd -noappend
```

### 3. Deploy to the Kiosk
1. Plug the flashed LexOS USB drive into your computer.
2. Mount the 3rd partition (**Cartridge Storage**).
3. Copy your `wasm_desktop.sqfs` into the root of that partition.
4. Eject the USB, plug it into your target machine, and boot.

When the LexOS Dashboard loads, pressing **F3** will automatically mount and execute your custom WebAssembly environment with full hardware acceleration.
