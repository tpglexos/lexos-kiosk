# LexOS Kiosk Build & Deployment Guide

This document outlines how to compile and deploy the LexOS Kiosk Edition to a physical drive, as well as how to perform "Hot-Patching" without needing to rewrite the entire partition.

## 1. Prerequisites

To build the LexOS image, you need an Ubuntu-based host machine (the `builder`). 

The build script will require `sudo` privileges to manipulate loop devices, mount partitions, and run `chroot`. It will automatically verify and install the following dependencies if missing:
* `squashfs-tools` (for creating the Immutable Cell)
* `debootstrap` (for creating the Ubuntu base filesystem)
* `parted`, `dosfstools`, `e2fsprogs` (for formatting the target drive)
* `rustc`, `cargo` (for compiling the `kiosk_pid1` orchestrator)

## 2. Compiling the Image from Scratch

> [!TIP]
> **Safety First:** The build script (`build_usb_image.sh`) is non-destructive. It generates a standalone 4GB `.img` file locally instead of wiping your physical drives directly. You decide when and where to flash it.

The master build script is located at `builder/build_usb_image.sh`. 

```bash
cd builder/
sudo ./build_usb_image.sh
```

### What happens during the build?
1. **Image Generation:** The script creates a 4GB raw disk image (`lexos_kiosk_edition.img`) and provisions the 3-partition layout.
2. **PID 1 Compilation:** It invokes `cargo build --release` in the `pid1/` directory to compile the Rust orchestrator.
3. **Initramfs Generation:** It bundles the compiled `kiosk_pid1` and the host's Kernel modules (`/lib/modules/$(uname -r)`) into the `initramfs`.
4. **Cartridge Assembly:** Using `debootstrap` in a staging directory, it installs the minimal Ubuntu Jammy environment, Xorg, and Chrome, and compresses it into a read-only `efemerides.sqfs` file.
5. **Cartridge Slotting:** It copies the `.sqfs` into the P3 Cartridge Storage partition.

Once the script finishes, you can flash the resulting image to a USB drive.

> [!WARNING]
> **Data Destruction:** Building the `.img` is safe and non-destructive — it only writes to a local file. However, flashing it to a device (`sudo dd if=... of=/dev/sdX`) IS highly destructive. Triple-check your target device with `lsblk` before running `dd`, or you will overwrite your host system.

```bash
sudo dd if=../build/lexos_kiosk_edition.img of=/dev/sdX bs=4M status=progress && sync
sudo eject /dev/sdX
```

## 3. Cartridge Hot-Patching (Advanced)

Because the system relies on the **Cartridge Architecture**, P3 is just a dumb storage container for `efemerides.sqfs`. You cannot directly `chroot` into P3 to install packages like in older monolithic versions.

If you need to hot-patch the Cartridge without running a full `debootstrap` rebuild:
1. Mount the `.sqfs` locally using `unsquashfs`.
2. Edit the UI files, configs, or add scripts.
3. Re-compress the directory using `mksquashfs`.
4. Drop the new `.sqfs` directly into your physical USB's P3 partition.

This is the power of the Cartridge architecture: updating the OS is as simple as dragging and dropping a single file.

## 4. Customizing the Default Kiosk App (Direct Boot)

If you don't want to use the default LexOS Dashboard and prefer the Kiosk to boot directly into your own web application (e.g., an internal POS system or an AI web frontend), you can change the default startup URL.

To do this permanently before compiling:
1. Open `builder/build_usb_image.sh` in your editor.
2. Search for the `rc.xml` / `autostart` injection block (around line 348).
3. Find the line that launches Chrome:
   ```bash
   google-chrome-stable --kiosk --no-first-run --no-sandbox "file:///opt/lexicon/lexos_dashboard.html"
   ```
4. Replace `"file:///opt/lexicon/lexos_dashboard.html"` with your desired URL:
   ```bash
   google-chrome-stable --kiosk --no-first-run --no-sandbox "https://my-custom-app.local"
   ```
5. Rebuild the image.

Alternatively, if the USB is already flashed, you can use the `update_usb_keys_and_network_fix.sh` hot-patch script to edit `/etc/xdg/openbox/autostart` directly inside the USB without rebuilding.
