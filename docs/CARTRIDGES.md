# Cartridges: The Edge AI Ecosystem

LexOS separates its foundational Bare-Metal OS (Layer 0) from the actual workloads and business logic. The applications, AI models, and software you want to run on LexOS are packaged into **Cartridges**.

## What is a Cartridge?

A Cartridge is an isolated SquashFS image (`.sqfs`) containing a specific workload. Because LexOS guarantees that the base system is completely immutable (via OverlayFS), you can dynamically swap, load, or unload these Cartridges without ever fearing that they will permanently corrupt the hardware or clutter the filesystem.

### Extreme Performance Example

To illustrate the raw power of this Bare-Metal approach, consider the following Extreme Performance scenario:

Imagine a real-time strategy (RTS) engine handling hundreds of 2D entities, pathfinding, and tile-map rendering. Historically, running a full desktop Linux environment alongside a heavy game engine and an AI model would lead to thermal throttling or UI stutters.

In LexOS:
1. **Cartridge A** runs the 2D RTS Engine using raw Xorg GPU acceleration, entirely free of desktop manager overhead.
2. **Cartridge B** runs a **Small Language Model (SLM)** (like Llama-3-8B or SmolLM) dedicated exclusively to orchestrating the behavior and dialogues of the NPCs on the map.
3. Both Cartridges communicate at light-speed via UNIX Domain Sockets (`IPC`) or Shared Memory (`/dev/shm`).

Because they run in complete isolation (Ring 3 user-space) over an immutable layer, they can fully monopolize the CPU and GPU. If the SLM crashes or leaks memory, the user presses `F12` (Hard Reboot), and the machine returns to a mathematically pristine state in 4 seconds.

## Invoking Cartridges

In the default configuration of the Kiosk Dashboard (`lexos_dashboard.html`), the **F3** and **F4** physical keys are mapped to handle Cartridges:
* **F3 (App Cartridge)**: A hook to execute the viewer or main web interface hosted by the Cartridge (`http://localhost:8080`).
* **F4 (Operational Manual)**: Built-in help documentation, though this key can be easily re-mapped to trigger a secondary Cartridge or an internal IPC socket command.

## ⚖️ Cartridge Licensing & IP Protection (Ring 3 Exemption)

The core architecture of LexOS is open-source, but it is explicitly designed to protect your commercial Intellectual Property.

> [!CAUTION]
> **Understanding the Boundary:**
> The `kiosk_pid1` orchestrator, the kernel boot sequence, and the builder scripts are licensed under **GPLv3**. Any modifications to how the OS boots *must* be open-sourced.
> 
> **However, Cartridges are completely exempt from this rule.**
> 
> Because Cartridges execute strictly in User-Space (Ring 3) as independent payloads, they do **not** form a single cohesive binary with the kernel or PID 1. Therefore, you can package **closed-source, proprietary, or commercial software** inside a Cartridge without violating the GPLv3 viral clause.

This allows developers to confidently deploy proprietary AI models and business logic onto LexOS hardware, knowing their Intellectual Property remains legally protected.
