# LexOS Kiosk Edition 🛡️

**Created by Tomás Perez Gorojovsky**

A hyper-lightweight, Bare-Metal provisioning framework designed to deploy isolated, headless web environments directly from a custom `initramfs`, entirely bypassing the overhead of traditional desktop Linux distributions.

LexOS is explicitly built as a **Sovereign Environment** for high-performance Artificial Intelligence execution (via isolated _Cartridges_) and zero-wear Kiosk deployments.

> [!WARNING]
> **Data Loss Warning**: The installation script (`build_usb_image.sh`) performs destructive operations at the block level (`/dev/sdX`). Flashing the LexOS image will **permanently erase** all data on the target drive. Verify your target device carefully before executing the builder.

## ⚠️ The Problem: OS Bloat in Edge Systems
Deploying POS systems, digital signage, or Edge AI nodes usually involves installing a full OS (like Debian or Ubuntu), stripping it down, and fighting with Window Managers (Wayland/X11). This approach consumes unnecessary CPU/RAM, increases the attack surface, degrades SSD lifespans through constant logging, and introduces unpredictable latencies.

## 💡 The Solution: Bare-Metal Orchestration
**LexOS** acts as its own PID 1 orchestrator written in safe Rust (`kiosk_pid1`). 

It boots a clean Linux kernel, detects physical hardware via `sysfs`, and provisions a **SquashFS Immutable Cell** layered under an **OverlayFS `tmpfs`** (RAM). This guarantees that the underlying physical storage never suffers write-wear, while providing a fully isolated graphical environment (Openbox + Chromium) running under raw Xorg acceleration.

## 🏗️ Core Architecture Highlights

* **Immutable OverlayFS:** The Kiosk OS boots into RAM. Every reboot provides a pristine, mathematically identical environment. Physical drives are never worn out by logs or caches.
* **Rust Bare-Metal PID 1:** Bypasses `systemd` and `sysvinit`. A bespoke 400-line Rust binary handles hardware discovery, kernel module probing, and cell lifecycle.
* **Cartridge Sandboxing (Ring 3 Isolation):** AI models, business logic, and heavy computing engines are packaged into `.sqfs` Cartridges that communicate with the Kiosk frontend via high-speed IPC (Sockets & `/dev/shm`).

> [!NOTE]
> For an in-depth explanation of the boot sequence, hardware probing, and the 7-partition layout, refer to the [ARCHITECTURE GUIDE](docs/ARCHITECTURE.md).

## 🚀 Quick Start & Installation

LexOS does not use traditional installers. It builds itself on-the-fly using the host machine's kernel (`$(uname -r)`), generating an `initramfs` and a customized SquashFS filesystem.

1. Ensure you are running an Ubuntu-based host environment.
2. Clone this repository.
3. Review the [BUILD GUIDE](docs/BUILD_GUIDE.md) to understand dependencies.
4. Execute the builder targeting your empty USB drive (e.g., `/dev/sdc`):
   ```bash
   sudo ./builder/build_usb_image.sh
   ```

## ⚖️ Licensing & Intellectual Property

LexOS is built with a dual-philosophy regarding Open Source and Commercial sovereignty.

> [!IMPORTANT]
> **Licensing Exception (Cartridge Ring 3 Isolation)**
> The foundational Layer 0 components of LexOS (the `kiosk_pid1` orchestrator, the boot sequence, and the builder scripts) are licensed under **GPLv3**.
> 
> However, because LexOS enforces strict process isolation (Ring 3), any **Cartridges** (`.sqfs` payloads), AI Models, or user-space applications executed within the Kiosk Cell are **explicitly exempt** from the viral nature of the GPLv3. 
> 
> Developers and enterprises are fully permitted to run proprietary, commercial, or closed-source software inside LexOS Cartridges without any obligation to disclose their source code.
