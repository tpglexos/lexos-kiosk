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

> [!WARNING]
> **Data Destruction:** The build script will COMPLETELY WIPE the target drive you specify. Double-check your `/dev/sdX` path before pressing Enter.

The master build script is located at `builder/build_usb_image.sh`. 

```bash
cd builder/
sudo ./build_usb_image.sh
```

### What happens during the build?
1. **Target Selection:** The script will ask you to confirm the target drive (e.g., `/dev/sdc`).
2. **Partitioning:** It will wipe the drive and create the 7-partition LexOS layout.
3. **PID 1 Compilation:** It will invoke `cargo build --release` in the `pid1/` directory to compile the Rust orchestrator.
4. **Initramfs Generation:** It will bundle the compiled `kiosk_pid1`, Busybox, and the host's Kernel modules (`/lib/modules/$(uname -r)`) into a hyper-minimal `initramfs`.
5. **Cell Provisioning:** Using `debootstrap`, it will create a minimal Ubuntu Jammy environment, install Xorg, Openbox, and Google Chrome, and compress it into a read-only `rootfs.sqfs` on Partition 3.

Once the script finishes, you can unplug the USB drive and boot it on any `x86_64` EFI-compatible machine.

## 3. Hot-Patching (Avoiding Full Rebuilds)

Rebuilding the entire `rootfs.sqfs` can take several minutes and causes unnecessary wear on the host's SSD. If you only need to update small files (like the HTML Dashboard or an internal bash script), you can use a "Hot-Patching" technique.

Because the Cell (Partition 3) is a standard `ext4` partition containing a `.sqfs` file, we can't directly edit the SquashFS file. However, LexOS mounts the `.sqfs` as the lower layer of an OverlayFS. 

If we need to modify the system permanently without rebuilding the SquashFS, we can execute scripts on the host machine to temporarily mount Partition 3, extract or modify data, or directly inject files into the Upper Layer during boot.

For instance, the repository contains hot-patch scripts like `update_usb_keys_and_network_fix.sh`. These scripts work by:
1. Mounting the USB's Partition 3 (`/dev/sdX3`).
2. Directly editing the configuration files that are injected during the Kiosk boot sequence (e.g., `start_efem_cell.sh` or `rc.xml`).
3. Unmounting the partition.

This process takes seconds and allows rapid iteration of UI elements or network configurations.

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
