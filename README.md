# Sovereign Kiosk OS

A highly modular, bare-metal kiosk operating system built on a custom OverlayFS architecture. 

Sovereign Kiosk OS is designed to be lightweight, hardware-agnostic, and lightning fast. It separates the core OS (the Kiosk Cell) from hardware drivers, allowing the system to boot universally while injecting necessary hardware support dynamically at boot time via "Cartridges" (`.sqfs` files).

## Architecture: The Cartridge System

Unlike traditional monolithic Linux distributions, LexOS Kiosk uses a layered OverlayFS architecture:
- **`efemerides.sqfs` (CORE):** The immutable base operating system. It contains the bare minimum to boot and run the Kiosk GUI (Chromium, basic X11/Openbox). It is completely hardware-agnostic.
- **Hardware Cartridges (e.g. `expansion-drivers.sqfs`):** Optional SquashFS containers that hold specific kernel modules and firmware (Wi-Fi, Bluetooth, proprietary GPU drivers). 

At boot time, our custom Rust-based `PID 1` orchestrator scans the storage partition. However, it **strictly autoloads** only the core hardware modules (like `expansion-drivers.sqfs`) into the `lowerdir` of the OS stack. 

All other application cartridges (like `bunker.sqfs` or `demoscene.sqfs`) are intentionally left unmounted during boot. They remain safely inside the storage partition (`/mnt/cartridge_storage/`) so that the Kiosk Cell (or Lexicon Asset Indexer) can discover and mount them dynamically at runtime, *exactly when you open the app*.

This dual-tier system ensures that the core OS remains pristine, boot times remain lightning fast, and hardware drivers never pollute the base image, while keeping user applications completely modular.

---

## Deployment & Installation

### Option 1: The Casual User (USB Plug & Play)
If you just want to run the Kiosk on a machine without configuring partitions:
1. Download or build the full `lexos_kiosk_edition.img`.
2. Flash the image to a USB drive using Rufus, BalenaEtcher, or `dd`.
3. Boot from the USB. The image contains both the Core and the Expansion Drivers pre-packaged.

### Option 2: The Developer (Baremetal / NVMe)
For developers deploying LexOS directly to an NVMe or SATA drive, you don't need to overwrite your entire disk. You can deploy the specific modules you need to your existing partitions.

**1. Modular Building**
The build script (`builder/build_usb_image.sh`) supports partial compilation flags to save hours of development time:

* `sudo bash builder/build_usb_image.sh --core-only`
  * Builds ONLY the base `efemerides.sqfs`. Skips heavy driver packaging.
* `sudo bash builder/build_usb_image.sh --drivers-only`
  * Packages your host system's kernel modules into `expansion-drivers.sqfs`.
* `sudo bash builder/build_usb_image.sh --pid1-only`
  * Rapidly recompiles the Rust `PID 1` orchestrator and updates the `initramfs` in seconds.

**2. Manual NVMe Deployment**
Once built, you can copy the specific artifacts to your baremetal partitions:

```bash
# Update the Boot partition (P2 or ESP)
sudo cp build/vmlinuz-kiosk /mnt/boot_partition/
sudo cp build/initramfs-kiosk.img /mnt/boot_partition/

# Update the Sovereign Root (Cartridge Storage)
sudo cp build/efemerides.sqfs /mnt/sovereign_root/
sudo cp build/expansion-drivers.sqfs /mnt/sovereign_root/
```

When you boot the NVMe, the GROG Menu will detect your `.sqfs` files automatically.

## Creating Custom Application Cartridges

Developers can easily package their own software (like a 3D engine, game, or specialized tools) into a Runtime Cartridge.

**1. Package your application:**
Simply use `mksquashfs` on your application folder to compress it into a read-only cartridge.
```bash
mksquashfs /path/to/my_app/ my_app.sqfs -comp zstd
```

**2. Deploy to Kiosk:**
Copy `my_app.sqfs` to the Sovereign Root partition (`/mnt/cartridge_storage/`).

**3. Runtime Mounting:**
Because application cartridges are intentionally ignored by the PID 1 bootloader to preserve boot speed, your software (or the Lexicon Asset Indexer) should mount it dynamically exactly when needed:
```bash
# Create a mount point
sudo mkdir -p /mnt/apps/my_app

# Mount the cartridge as a read-only loop device
sudo mount -t squashfs -o loop,ro /mnt/cartridge_storage/my_app.sqfs /mnt/apps/my_app
```

## Troubleshooting
- **Network not starting:** Ensure you injected the `expansion-drivers.sqfs` cartridge at boot, as it contains the `iwd` and Realtek/Intel modules required for Wi-Fi.
- **Boot hanging / No Menu:** The Kiosk PID 1 expects `/dev/tty1` to be active. If your bootloader (GRUB/systemd-boot) overrides the console to a serial port (e.g., `console=ttyS0`), the interactive logs will be routed to the serial port.
