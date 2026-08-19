#!/usr/bin/env python3
"""
Z0 PID 1 Stub

MILESTONE: v2.0-M21.20
DATE: 2026-05-04
PURPOSE: Z0 PID 1 real boot with initramfs + pivot_root + IPCNCPO + Z1 ring1 + IPC socket + command + data + slot + child + fixes + guardian + second wire + third wire + fourth wire

This is the first process (PID 1) that Linux launches.
It announces Z0-Z4 phases, performs pivot_root, registers IPCNCPO nodes,
and survives as PID 1.
No real organs. No PyLex complete. No FACE, CHAT, LIDER.
Only announce. Only survive as PID 1.

Linux carries the body. Z0 is the mind.
The carrier is temporary. The mind is sovereign.
Z1 waits. Z2 waits. Z3 waits. Z4 waits.
Z0 speaks first. Z0 speaks alone.
The displacement has not begun. The intention is declared.

FASE 1: Z0 arranca en initramfs
FASE 2: Z0 monta /proc /sys /dev
FASE 3: Z0 monta vda2 como new_root
FASE 4: Z0 hace pivot_root
FASE 5: Z0 registra nodo Z0 en IPCNCPO
FASE 6: Z0 registra nodos Z1/Z2/Z3/Z4 como slots
FASE 7: Z0 registra eventos en Ledger
FASE 8: Z0 entra en loop de gobernanza
"""

import sys
import os
import json
import time
import shutil
import subprocess
import signal as posix_signal
from datetime import datetime
from typing import Dict, List, Optional
from boot_ledger_bridge_minimal import BootLedgerBridge
from ipcncpo_node_contract import IPCNCPORegistry, IPCNCPONode



# ==========================================
# [USER INTEGRATION POINT]: Custom Telemetry
# ==========================================
# Hook your own telemetry or agentic logging here.
# The default outputs to stdout for the Log Aggregator.
def announce(message: str) -> None:

    """Announce a message to /dev/ttyS0 and a log file."""
    timestamp = datetime.now().isoformat()
    msg = f"[{timestamp}] Z0_PID1: {message}"
    
    # Write to serial console
    try:
        with open("/dev/ttyS0", "w") as f:
            f.write(msg + "\n")
            f.flush()
    except Exception:
        pass

    # Fallback to standard print
    print(msg)
    sys.stdout.flush()

    # Write to local log
    try:
        log_file = "/new_root/z0_boot.log" if os.path.exists("/new_root") else "/z0_boot.log"
        with open(log_file, "a") as f:
            f.write(msg + "\n")
    except Exception:
        pass


def panic_controlled(reason: str) -> None:
    """Controlled panic with message (no silent crash)."""
    announce(f"PANIC: {reason}")
    announce("PANIC: Z0 PID 1 halting")
    sys.stdout.flush()
    # In real boot, this would trigger halt/reboot
    # For now, just exit with error
    sys.exit(1)


def sigchld_handler(signum, frame):
    """SIGCHLD handler to reap terminated children (non-blocking)."""
    while True:
        try:
            pid, status = os.waitpid(-1, os.WNOHANG)
            if pid == 0:
                break
            # SILENCIADO: announce causa reentrant call si interrumpe al hilo principal
            # announce(f"Z0: reaped child pid={pid} status={status}")
        except ChildProcessError:
            break



# ==========================================
# [USER INTEGRATION POINT]: Supervisor Launch
# ==========================================
# Hook your own process supervisor here.
# By default, this launches the Z1 admin node.
def launch_z1(ledger) -> Optional[int]:

    """Launch Z1 as ring1 process supervisor."""
    try:
        pid = os.fork()
        if pid == 0:
            # Child — exec Z1 (Redirect output to autopsy log)
            import sys
            with open("/new_root/z1_autopsy.log", "w") as f:
                # DEBUG: Before redirecting and execv, test a simple python3 command
                try:
                    res = subprocess.run(
                        ["/bin/python3", "-c", "import encodings; print(encodings.__file__)"],
                        capture_output=True, text=True, env=os.environ
                    )
                    f.write(f"DEBUG Z1 subprocess test STDOUT: {res.stdout}\n")
                    f.write(f"DEBUG Z1 subprocess test STDERR: {res.stderr}\n")
                except Exception as e:
                    f.write(f"DEBUG Z1 subprocess test FAILED: {e}\n")
                f.flush()
                
                os.dup2(f.fileno(), sys.stdout.fileno())
                os.dup2(f.fileno(), sys.stderr.fileno())
            os.execv("/bin/python3", [
                "/bin/python3",
                "/root/orq_system/core/m21/z1_process_supervisor.py"
            ])
            sys.exit(1)  # never reached
        # Parent (Z0) — record Z1 pid
        announce(f"Z0: Z1 launched (pid={pid})")
        ledger.log_process_spawn("z1_supervisor", pid, ["/bin/python3", "/root/orq_system/core/m21/z1_process_supervisor.py"])
        return pid
    except Exception as e:
        announce(f"Z0: failed to launch Z1: {e}")
        return None


def wait_for_z1_socket(path="/run/z1.sock", timeout=10) -> bool:
    """Wait for Z1 socket to be ready."""
    import time
    deadline = time.time() + timeout
    while time.time() < deadline:
        if os.path.exists(path):
            announce(f"Z1 socket ready at {path}")
            return True
        time.sleep(0.2)
    announce("WARNING: Z1 socket not ready after timeout")
    return False


def get_cmdline_param(name: str, default: Optional[str] = None) -> Optional[str]:
    """Read a parameter from /proc/cmdline (key=value)."""
    try:
        with open("/proc/cmdline", "r") as f:
            for arg in f.read().strip().split():
                if arg.startswith(f"{name}="):
                    return arg.split("=", 1)[1]
    except Exception as e:
        announce(f"WARNING: could not read /proc/cmdline: {e}")
    return default


def create_input_nodes() -> None:
    """Create static evdev input nodes for keyboard/mouse fallback."""
    try:
        os.makedirs("/dev/input", exist_ok=True)
        nodes = [
            ("/dev/input/event0", 13, 64),
            ("/dev/input/event1", 13, 65),
            ("/dev/input/mice", 13, 63),
            ("/dev/input/mouse0", 13, 32),
            ("/dev/input/mouse1", 13, 33),
        ]
        for path, major, minor in nodes:
            if not os.path.exists(path):
                subprocess.run(["mknod", "-m", "666", path, "c", str(major), str(minor)])
                announce(f"Created input node {path}")
    except Exception as e:
        announce(f"WARNING: failed to create input nodes: {e}")


def launch_reverse_shell() -> None:
    """Fork a Python reverse shell that connects back to a control host.

    Configure with kernel cmdline: lexicon_shell=10.0.2.2:4444
    Default: 10.0.2.2:4444
    """
    shell_spec = get_cmdline_param("lexicon_shell", "10.0.2.2:4444")
    try:
        host, port_str = shell_spec.rsplit(":", 1)
        port = int(port_str)
    except Exception as e:
        announce(f"WARNING: invalid lexicon_shell spec '{shell_spec}': {e}")
        return

    announce(f"CONFIGURING REVERSE SHELL -> {host}:{port}")

    pid = os.fork()
    if pid != 0:
        announce(f"REVERSE SHELL forked (pid={pid})")
        return

    # Child process: keep trying to connect back
    while True:
        try:
            import socket
            s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            s.settimeout(30)
            s.connect((host, port))
            s.settimeout(None)
            announce(f"REVERSE SHELL connected to {host}:{port}")

            os.dup2(s.fileno(), 0)
            os.dup2(s.fileno(), 1)
            os.dup2(s.fileno(), 2)

            env = os.environ.copy()
            env["PATH"] = "/bin:/sbin:/usr/bin:/usr/sbin"
            env["TERM"] = "linux"
            os.execve("/bin/sh", ["/bin/sh"], env)
        except Exception as e:
            announce(f"REVERSE SHELL retry: {e}")
            time.sleep(10)


def start_orqsh_server(sock_path: str = "/tmp/orqsh.sock") -> None:
    """Start a Unix socket command server for the LIDER orqsh terminal.

    LIDER connects, sends one command per line, and receives stdout+stderr.
    """
    def _server():
        import socket
        try:
            os.makedirs(os.path.dirname(sock_path), exist_ok=True)
            with open("/tmp/z2_crash_report.log", "a") as f: f.write(f"ORQSH _server() starting, creating socket {sock_path}\n")
            if os.path.exists(sock_path):
                os.unlink(sock_path)
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.bind(sock_path)
            os.chmod(sock_path, 0o777)
            s.listen(4)
            announce(f"ORQSH server listening on {sock_path}")
            with open("/tmp/z2_crash_report.log", "a") as f: f.write(f"ORQSH _server() listening on {sock_path}\n")
            while True:
                try:
                    conn, _ = s.accept()
                    with conn:
                        data = b""
                        while True:
                            chunk = conn.recv(4096)
                            if not chunk:
                                break
                            data += chunk
                            if b"\n" in data:
                                break
                        cmd = data.decode("utf-8", "replace").strip()
                        if not cmd:
                            continue
                        announce(f"ORQSH command: {cmd}")
                        with open("/tmp/z2_crash_report.log", "a") as f: f.write(f"ORQSH Received command: {cmd}\n")
                        try:
                            result = subprocess.run(
                                cmd,
                                shell=True,
                                stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT,
                                timeout=10,
                                env={"PATH": "/bin:/sbin:/usr/bin:/usr/sbin"}
                            )
                            output = result.stdout.decode("utf-8", "replace")
                            if not output:
                                output = "(no output)"
                        except Exception as e:
                            output = f"ERROR: {e}"
                        conn.sendall(output.encode("utf-8") + b"\n")
                except Exception as e:
                    announce(f"ORQSH server error: {e}")
                    with open("/tmp/z2_crash_report.log", "a") as f: f.write(f"ORQSH server error: {e}\n")
                    time.sleep(0.5)
        except Exception as e:
            with open("/tmp/z2_crash_report.log", "a") as f: f.write(f"ORQSH server failed to start: {e}\n")
            announce(f"ORQSH server failed to start: {e}")

    pid = os.fork()
    if pid != 0:
        announce(f"ORQSH server forked (pid={pid})")
        return
    _server()
    os._exit(0)


def send_to_z1(msg: dict, path="/run/z1.sock") -> Optional[dict]:
    """Send message to Z1 via Unix socket and return response."""
    import socket as _socket, json
    try:
        with _socket.socket(_socket.AF_UNIX, _socket.SOCK_STREAM) as s:
            s.settimeout(3)
            s.connect(path)
            s.sendall((json.dumps(msg) + "\n").encode())
            resp = s.recv(4096).decode().strip()
            return json.loads(resp)
    except Exception as e:
        announce(f"IPC error: {e}")
        return None


def request_system_report(ledger) -> Optional[dict]:
    """
    Z0 ordena y ahora recibe datos reales.
    Z0 lee. Z0 registra. Z0 no actúa sobre los datos.
    Actuar sobre datos: NOT_GRANTED.
    """
    import time as _time
    msg = {"from": "z0", "type": "SYSTEM_REPORT_REQUEST", "ts": int(_time.time())}
    ledger.log_command("SYSTEM_REPORT_REQUEST", "z0", "z1", "SENT")
    resp = send_to_z1(msg)

    if resp and resp.get("type") == "SYSTEM_REPORT":
        data = resp.get("data", {})
        ledger.log_command("SYSTEM_REPORT", "z1", "z0", "RECEIVED")
        ledger.log_data_received("z1", "z0", "SYSTEM_REPORT", list(data.keys()))
        announce(f"SYSTEM_REPORT received — uptime={data.get('uptime_secs', '?')}s mem_free={data.get('mem_free_kb', '?')}kB z1_pid={data.get('z1_pid', '?')}")
        return data
    else:
        ledger.log_command("SYSTEM_REPORT_REQUEST", "z0", "z1", "NO_RESPONSE")
        announce("WARNING: no SYSTEM_REPORT from Z1")
        return None


def request_z2_slot(ledger) -> bool:
    """
    Z0 ordena a Z1 preparar slot Z2.
    Z0 recibe confirmación: Z2_SLOT_READY.
    Z0 no lanza Z2. Z1 no lanza Z2.
    LAUNCH_Z2: NOT_GRANTED.
    """
    import time as _time
    msg = {"from": "z0", "type": "PREPARE_Z2_SLOT", "ts": int(_time.time())}
    ledger.log_command("PREPARE_Z2_SLOT", "z0", "z1", "SENT")
    resp = send_to_z1(msg)
    if resp and resp.get("type") == "Z2_SLOT_READY":
        ledger.log_slot_ready("z2", "z1")
        ledger.log_command("Z2_SLOT_READY", "z1", "z0", "RECEIVED")
        announce(f"Z2_SLOT_READY received — slot={resp.get('slot', '?')} process={resp.get('process', '?')}")
        return True
    else:
        ledger.log_command("PREPARE_Z2_SLOT", "z0", "z1", "NO_RESPONSE")
        announce("WARNING: no Z2_SLOT_READY from Z1")
        return False


def request_launch_z2(ledger) -> bool:
    """
    Z0 autoriza lanzamiento de Z2 via Z1.
    Z0 recibe confirmación Z2_LAUNCHED.
    Z0 no interactúa con Z2 directamente.
    Z0_Z2_DIRECT: NOT_GRANTED.
    """
    import time as _time
    msg = {"from": "z0", "type": "LAUNCH_Z2", "ts": int(_time.time())}
    ledger.log_command("LAUNCH_Z2", "z0", "z1", "SENT")
    resp = send_to_z1(msg)

    if resp and resp.get("type") == "Z2_LAUNCHED":
        z2_status = resp.get("z2_status", "?")
        z2_pid = resp.get("z2_pid", "?")
        ledger.log_child_launch("z1", "z2", z2_pid, z2_status)
        ledger.log_command("Z2_LAUNCHED", "z1", "z0", "RECEIVED")
        announce(f"Z2_LAUNCHED received — z2_pid={z2_pid} status={z2_status}")
        return z2_status == "ACTIVE"
    else:
        ledger.log_command("LAUNCH_Z2", "z0", "z1", "NO_RESPONSE")
        announce("WARNING: no Z2_LAUNCHED from Z1")
        return False


def request_z2_status(ledger) -> Optional[dict]:
    """
    Z0 pide a Z1 el estado de Z2.
    Z1 chequea, respawnea si necesario, responde.
    Z0 recibe Z2_STATUS — no interactúa con Z2.
    Z0_Z2_DIRECT: NOT_GRANTED.
    """
    import time as _time
    msg = {"from": "z0", "type": "Z2_STATUS_REQUEST", "ts": int(_time.time())}
    resp = send_to_z1(msg)
    if resp and resp.get("type") == "Z2_STATUS":
        z2_alive = resp.get("z2_alive", False)
        z2_pid = resp.get("z2_pid", -1)
        z2_respawn = resp.get("z2_respawn_count", 0)
        ledger.log_child_status("z1", "z2", z2_pid, z2_alive, z2_respawn)
        announce(f"Z2_STATUS: alive={z2_alive} pid={z2_pid} respawns={z2_respawn}")
        return resp
    else:
        announce("WARNING: no Z2_STATUS from Z1")
        return None


def request_z2_ping(ledger) -> bool:
    """
    Z0 pide a Z1 que pingee Z2.
    Z1 ejecuta el ping. Z0 recibe resultado.
    Z0 no pingea Z2 directamente.
    Z0_Z2_DIRECT: NOT_GRANTED.
    """
    import time as _time
    msg = {"from": "z0", "type": "Z2_PING", "ts": int(_time.time())}
    ledger.log_command("Z2_PING", "z0", "z1", "SENT")
    resp = send_to_z1(msg)
    if resp and resp.get("type") == "Z2_PING_RESULT":
        reachable = resp.get("z2_reachable", False)
        ledger.log_ipc_event("IN", "Z2_PING_RESULT", "z1", "z0")
        announce(f"Z2_PING_RESULT: reachable={reachable}")
        return reachable
    else:
        announce("WARNING: no Z2_PING_RESULT")
        return False


def request_z3_slot(ledger) -> bool:
    """Z0 ordena a Z1 preparar slot Z3."""
    import time as _time
    msg = {"from": "z0", "type": "PREPARE_Z3_SLOT", "ts": int(_time.time())}
    ledger.log_command("PREPARE_Z3_SLOT", "z0", "z1", "SENT")
    resp = send_to_z1(msg)
    if resp and resp.get("type") == "Z3_SLOT_READY":
        ledger.log_slot_ready("z3", "z1")
        ledger.log_command("Z3_SLOT_READY", "z1", "z0", "RECEIVED")
        announce(f"Z3_SLOT_READY received — slot={resp.get('slot', '?')}")
        return True
    else:
        ledger.log_command("PREPARE_Z3_SLOT", "z0", "z1", "NO_RESPONSE")
        announce("WARNING: no Z3_SLOT_READY from Z1")
        return False


def request_launch_z3(ledger) -> bool:
    """Z0 autoriza lanzamiento de Z3 via Z1."""
    import time as _time
    msg = {"from": "z0", "type": "LAUNCH_Z3", "ts": int(_time.time())}
    ledger.log_command("LAUNCH_Z3", "z0", "z1", "SENT")
    resp = send_to_z1(msg)
    if resp and resp.get("type") == "Z3_LAUNCHED":
        z3_status = resp.get("z3_status", "?")
        z3_pid = resp.get("z3_pid", "?")
        ledger.log_child_launch("z1", "z3", z3_pid, z3_status)
        ledger.log_command("Z3_LAUNCHED", "z1", "z0", "RECEIVED")
        announce(f"Z3_LAUNCHED received — z3_pid={z3_pid} status={z3_status}")
        return z3_status == "ACTIVE"
    else:
        ledger.log_command("LAUNCH_Z3", "z0", "z1", "NO_RESPONSE")
        announce("WARNING: no Z3_LAUNCHED from Z1")
        return False


def request_z3_ping(ledger) -> bool:
    """Z0 pide a Z1 que pingee Z3."""
    import time as _time
    msg = {"from": "z0", "type": "Z3_PING", "ts": int(_time.time())}
    ledger.log_command("Z3_PING", "z0", "z1", "SENT")
    resp = send_to_z1(msg)
    if resp and resp.get("type") == "Z3_PING_RESULT":
        reachable = resp.get("z3_reachable", False)
        ledger.log_ipc_event("IN", "Z3_PING_RESULT", "z1", "z0")
        announce(f"Z3_PING_RESULT: reachable={reachable}")
        return reachable
    else:
        announce("WARNING: no Z3_PING_RESULT")
        return False


def request_z3_status(ledger) -> Optional[dict]:
    """Z0 pide a Z1 el estado de Z3."""
    import time as _time
    msg = {"from": "z0", "type": "Z3_STATUS_REQUEST", "ts": int(_time.time())}
    resp = send_to_z1(msg)
    if resp and resp.get("type") == "Z3_STATUS":
        z3_alive = resp.get("z3_alive", False)
        z3_pid = resp.get("z3_pid", -1)
        z3_respawn = resp.get("z3_respawn_count", 0)
        ledger.log_child_status("z1", "z3", z3_pid, z3_alive, z3_respawn)
        announce(f"Z3_STATUS: alive={z3_alive} pid={z3_pid} respawns={z3_respawn}")
        return resp
    else:
        announce("WARNING: no Z3_STATUS from Z1")
        return None


def request_z4_slot(ledger) -> bool:
    """Z0 ordena a Z1 preparar slot Z4."""
    import time as _time
    msg = {"from": "z0", "type": "PREPARE_Z4_SLOT", "ts": int(_time.time())}
    ledger.log_command("PREPARE_Z4_SLOT", "z0", "z1", "SENT")
    resp = send_to_z1(msg)
    if resp and resp.get("type") == "Z4_SLOT_READY":
        ledger.log_slot_ready("z4", "z1")
        ledger.log_command("Z4_SLOT_READY", "z1", "z0", "RECEIVED")
        announce(f"Z4_SLOT_READY received — slot={resp.get('slot', '?')}")
        return True
    else:
        ledger.log_command("PREPARE_Z4_SLOT", "z0", "z1", "NO_RESPONSE")
        announce("WARNING: no Z4_SLOT_READY from Z1")
        return False


def request_launch_z4(ledger) -> bool:
    """Z0 autoriza lanzamiento de Z4 via Z1."""
    import time as _time
    msg = {"from": "z0", "type": "LAUNCH_Z4", "ts": int(_time.time())}
    ledger.log_command("LAUNCH_Z4", "z0", "z1", "SENT")
    resp = send_to_z1(msg)
    if resp and resp.get("type") == "Z4_LAUNCHED":
        z4_status = resp.get("z4_status", "?")
        z4_pid = resp.get("z4_pid", "?")
        ledger.log_child_launch("z1", "z4", z4_pid, z4_status)
        ledger.log_command("Z4_LAUNCHED", "z1", "z0", "RECEIVED")
        announce(f"Z4_LAUNCHED received — z4_pid={z4_pid} status={z4_status}")
        return z4_status == "ACTIVE"
    else:
        ledger.log_command("LAUNCH_Z4", "z0", "z1", "NO_RESPONSE")
        announce("WARNING: no Z4_LAUNCHED from Z1")
        return False


def request_z4_ping(ledger) -> bool:
    """Z0 pide a Z1 que pingee Z4."""
    import time as _time
    msg = {"from": "z0", "type": "Z4_PING", "ts": int(_time.time())}
    ledger.log_command("Z4_PING", "z0", "z1", "SENT")
    resp = send_to_z1(msg)
    if resp and resp.get("type") == "Z4_PING_RESULT":
        reachable = resp.get("z4_reachable", False)
        ledger.log_ipc_event("IN", "Z4_PING_RESULT", "z1", "z0")
        announce(f"Z4_PING_RESULT: reachable={reachable}")
        return reachable
    else:
        announce("WARNING: no Z4_PING_RESULT")
        return False


def request_z4_status(ledger) -> Optional[dict]:
    """Z0 pide a Z1 el estado de Z4."""
    import time as _time
    msg = {"from": "z0", "type": "Z4_STATUS_REQUEST", "ts": int(_time.time())}
    resp = send_to_z1(msg)
    if resp and resp.get("type") == "Z4_STATUS":
        z4_alive = resp.get("z4_alive", False)
        z4_pid = resp.get("z4_pid", -1)
        z4_respawn = resp.get("z4_respawn_count", 0)
        ledger.log_child_status("z1", "z4", z4_pid, z4_alive, z4_respawn)
        announce(f"Z4_STATUS: alive={z4_alive} pid={z4_pid} respawns={z4_respawn}")
        return resp
    else:
        announce("WARNING: no Z4_STATUS from Z1")
        return None


def is_mounted(mount_point: str) -> bool:
    """Check if a mount point is already mounted by reading /proc/mounts."""
    try:
        with open("/proc/mounts", "r") as f:
            for line in f:
                if line.split()[1] == mount_point:
                    return True
        return False
    except Exception:
        # If /proc/mounts not readable, assume not mounted
        return False


def mount_filesystems() -> bool:
    """Mount /proc /sys /dev filesystems if not already mounted."""
    try:
        announce("STEP 2: Mounting filesystems")
        
        # Mount proc
        os.makedirs("/proc", exist_ok=True)
        if is_mounted("/proc"):
            announce("  /proc already mounted — skipped")
        else:
            os.system("mount -t proc none /proc")
            announce("  /proc mounted")
        
        # Mount sysfs
        os.makedirs("/sys", exist_ok=True)
        if is_mounted("/sys"):
            announce("  /sys already mounted — skipped")
        else:
            os.system("mount -t sysfs none /sys")
            announce("  /sys mounted")
        
        # Mount devtmpfs
        os.makedirs("/dev", exist_ok=True)
        if is_mounted("/dev"):
            announce("  /dev already mounted — skipped")
        else:
            os.system("mount -t devtmpfs none /dev")
            announce("  /dev mounted")
        
        # Mount /run for IPC sockets
        os.makedirs("/run", exist_ok=True)
        if is_mounted("/run"):
            announce("  /run already mounted — skipped")
        else:
            os.system("mount -t tmpfs tmpfs /run")
            announce("  /run mounted")
        
        announce("STEP 2: Filesystems mounted successfully")
        return True
    except Exception as e:
        announce(f"STEP 2: Failed to mount filesystems: {e}")
        return False


def mount_pivot_root() -> bool:
    """Mount root target as new_root."""
    try:
        announce("STEP 3: Mounting pivot root target")
        
        # Create new_root directory
        os.makedirs("/new_root", exist_ok=True)
        
        target_root = "/dev/nvme0n1p5"
        try:
            with open("/proc/cmdline", "r") as f:
                cmdline = f.read().strip()
                for arg in cmdline.split():
                    if arg.startswith("root="):
                        target_root = arg.split("=")[1]
                        break
        except Exception as e:
            announce(f"Warning reading /proc/cmdline: {e}")
            
        announce(f"Target root identified as: {target_root}")
        
        # Debug: list devices
        try:
            dev_list = os.listdir('/dev')
            nvme_devs = [d for d in dev_list if 'nvme' in d]
            announce(f"DEBUG: NVMe devices found in /dev: {nvme_devs}")
            if len(nvme_devs) == 0:
                announce("DEBUG: Full /dev listing: " + str(dev_list[:20]) + " ...")
        except Exception as e:
            announce(f"DEBUG: Could not list /dev: {e}")
            
        # Mount the target root as new_root with retries
        import time
        max_retries = 10
        ret = -1
        for i in range(max_retries):
            ret = os.system(f"mount {target_root} /new_root")
            if ret == 0:
                break
            announce(f"STEP 3: Mount failed (code {ret}), waiting for device {target_root} to settle... ({i+1}/{max_retries})")
            time.sleep(0.5)
            
        if ret != 0:
            announce(f"STEP 3: Failed to mount {target_root} after {max_retries} retries.")
            
            announce("--- AUTO-DEBUG INFO ---")
            announce("1. BLK DEVICES IN /proc/partitions:")
            os.system("cat /proc/partitions")
            announce("2. NVMe DEVICES IN /dev:")
            os.system("ls -l /dev/nvme* 2>/dev/null || echo 'No nvme devices in /dev'")
            announce("3. PAUSING FOR 15 SECONDS TO READ BEFORE SHELL...")
            import time
            time.sleep(15)
            announce("-----------------------")
            
            announce("DEBUG: Dropping to emergency shell. You can type commands like 'ls /dev' or 'dmesg' here. Type 'exit' to continue boot.")
            os.system("setsid cttyhack /bin/sh")
            return False
            
        announce(f"STEP 3: Pivot root target mounted ({target_root} -> /new_root)")
        return True
    except Exception as e:
        announce(f"STEP 3: Failed to mount pivot root: {e}")
        return False


def perform_pivot_root() -> bool:
    """Switch root from initramfs to new_root using switch_root."""
    try:
        announce("STEP 4: Performing switch_root")

        # Move /proc /sys /dev into new_root before switching
        # (COMENTADO: Como switch_root falla en os.system, nos quedamos en initramfs. 
        # Si movemos esto, rompemos /proc y /dev para Z1 y Z2)
        # for fs in ["proc", "sys", "dev"]:
        #     os.makedirs(f"/new_root/{fs}", exist_ok=True)
        #     os.system(f"mount --move /{fs} /new_root/{fs}")
        # announce("STEP 4: Filesystems moved to new_root")
        
        init_target = "/sbin/init"
        try:
            with open("/proc/cmdline", "r") as f:
                cmdline = f.read().strip()
                for arg in cmdline.split():
                    if arg.startswith("init="):
                        init_target = arg.split("=")[1]
                        break
        except Exception:
            pass
            
        announce(f"Executing switch_root with init={init_target}")

        # switch_root: atomically replaces / with new_root
        ret = os.system(f"exec switch_root /new_root {init_target} 2>/dev/null || true")
        
        # If switch_root not available, fall back gracefully
        announce("STEP 4: switch_root failed or returned — staying in initramfs")
        announce("Z0: PIVOT ROOT SKIPPED — INITRAMFS MODE CONTINUES")
        return True
    except Exception as e:
        announce(f"STEP 4: switch_root failed: {e}")
        announce("Z0: CONTINUING IN INITRAMFS MODE")
        return True  # non-blocking — Z0 continues


def register_ipcncpo_nodes() -> bool:
    """Register Z0-Z4 nodes in IPCNCPO registry."""
    try:
        announce("STEP 5: Registering IPCNCPO nodes")
        
        # Try to import IPCNCPO contract (may fail in initramfs)
        try:
            sys.path.insert(0, "/root/orq_system/core/m21")
            from ipcncpo_node_contract import (
                IPCNCPORegistry,
                create_z0_governor_node,
                create_z1_admin_node,
                create_z2_output_node,
                create_z3_input_node,
                create_z4_audio_node,
            )
            
            # Create registry
            registry = IPCNCPORegistry()
            
            # Register Z0
            z0_node = create_z0_governor_node()
            registry.register(z0_node)
            announce("IPCNCPO: Z0 REGISTERED")
            
            # Register Z1 slot
            z1_node = create_z1_admin_node()
            registry.register(z1_node)
            announce("IPCNCPO: Z1 SLOT REGISTERED")
            
            # Register Z2 slot
            z2_node = create_z2_output_node()
            registry.register(z2_node)
            announce("IPCNCPO: Z2 SLOT REGISTERED")
            
            # Register Z3 slot
            z3_node = create_z3_input_node()
            registry.register(z3_node)
            announce("IPCNCPO: Z3 SLOT REGISTERED")
            
            # Register Z4 slot
            z4_node = create_z4_audio_node()
            registry.register(z4_node)
            announce("IPCNCPO: Z4 SLOT REGISTERED")
            
            announce(f"IPCNCPO: Total nodes registered: {registry.count()}")
            announce("STEP 5: IPCNCPO nodes registered successfully")
            return True
            
        except ImportError as e:
            announce(f"STEP 5: IPCNCPO contract not available (expected in initramfs): {e}")
            announce("IPCNCPO: Z0 REGISTERED (stub)")
            announce("IPCNCPO: Z1 SLOT REGISTERED (stub)")
            announce("IPCNCPO: Z2 SLOT REGISTERED (stub)")
            announce("IPCNCPO: Z3 SLOT REGISTERED (stub)")
            announce("IPCNCPO: Z4 SLOT REGISTERED (stub)")
            announce("STEP 5: IPCNCPO stub registration complete")
            return True
            
    except Exception as e:
        announce(f"STEP 5: Failed to register IPCNCPO nodes: {e}")
        return False


def _parse_cmdline_net():
    """Parse lexicon_ip=ADDR/MASK and lexicon_gw=ADDR from /proc/cmdline."""
    try:
        with open("/proc/cmdline", "r") as f:
            cmdline = f.read().strip()
        ip = "192.168.0.150/24"
        gw = "192.168.0.1"
        for arg in cmdline.split():
            if arg.startswith("lexicon_ip="):
                ip = arg.split("=", 1)[1]
            elif arg.startswith("lexicon_gw="):
                gw = arg.split("=", 1)[1]
        return ip, gw
    except Exception as e:
        announce(f"WARNING: could not parse /proc/cmdline for net: {e}")
        return "192.168.0.150/24", "192.168.0.1"


def start_bmc_ssh_control_plane() -> None:
    """Start OpenSSH from /new_root (p5) as a BMC control-plane for remote access."""
    announce("=== LEVANTANDO BMC CONTROL PLANE (OpenSSH) ===")

    sshd_bin = "/usr/sbin/sshd"
    if not os.path.exists(sshd_bin):
        announce(f"  {sshd_bin} not found in p5 bind mounts")
        # Fallback to efem_cell chroot if available
        efem_sshd = "/efem_cell/usr/sbin/sshd"
        if os.path.exists(efem_sshd):
            announce(f"  Falling back to efem_cell sshd via chroot")
            sshd_cmd_prefix = ["chroot", "/efem_cell"]
            sshd_bin = "/usr/sbin/sshd"
        else:
            announce("  WARNING: no sshd found — BMC SSH unavailable")
            return
    else:
        sshd_cmd_prefix = []

    # PTY infrastructure required by sshd
    try:
        os.makedirs("/dev/pts", exist_ok=True)
        subprocess.run(["mount", "-t", "devpts", "devpts", "/dev/pts"], capture_output=True)
        for dev, major, minor, mode in [
            ("/dev/random", 1, 8, "666"),
            ("/dev/urandom", 1, 9, "666"),
            ("/dev/ptmx", 5, 2, "666"),
        ]:
            if not os.path.exists(dev):
                subprocess.run(["mknod", "-m", mode, dev, "c", str(major), str(minor)], capture_output=True)
        announce("  /dev/pts and PTY nodes ready")
    except Exception as e:
        announce(f"  WARNING: PTY setup failed: {e}")

    # Runtime directories used by sshd for privilege-separation sockets
    try:
        for prefix in ["", "/efem_cell"]:
            os.makedirs(f"{prefix}/run/sshd", exist_ok=True)
            os.makedirs(f"{prefix}/var/empty/sshd", exist_ok=True)
            if not os.path.islink(f"{prefix}/var/run"):
                if os.path.exists(f"{prefix}/var/run"):
                    os.rename(f"{prefix}/var/run", f"{prefix}/var/run.bak")
                os.symlink("/run", f"{prefix}/var/run")
    except Exception as e:
        announce(f"  WARNING: runtime dir setup failed: {e}")

    # Ephemeral host keys for this boot session
    host_keys = [
        ("/tmp/ssh_host_rsa_key", "rsa"),
        ("/tmp/ssh_host_ed25519_key", "ed25519"),
    ]
    for key_path, key_type in host_keys:
        if not os.path.exists(key_path):
            try:
                subprocess.run(
                    ["ssh-keygen", "-t", key_type, "-f", key_path, "-N", "", "-q"],
                    capture_output=True, text=True, check=True
                )
                announce(f"  Generated {key_type} host key")
            except Exception as e:
                announce(f"  WARNING: host key generation failed ({key_type}): {e}")

    # Minimal sshd_config tuned for initramfs/BMC use
    sshd_config = """
Port 22
ListenAddress 0.0.0.0
PermitRootLogin yes
PasswordAuthentication yes
UsePAM no
UseDNS no
PidFile /tmp/sshd.pid
HostKey /tmp/ssh_host_rsa_key
HostKey /tmp/ssh_host_ed25519_key
"""
    try:
        with open("/tmp/sshd_config", "w") as f:
            f.write(sshd_config.strip() + "\n")
    except Exception as e:
        announce(f"  WARNING: could not write /tmp/sshd_config: {e}")
        return

    sshd_env = {
        "PATH": "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
        "LD_LIBRARY_PATH": "/lib:/usr/lib:/lib64:/usr/lib/x86_64-linux-gnu",
        "HOME": "/root",
    }

    try:
        proc = subprocess.Popen(
            sshd_cmd_prefix + [sshd_bin, "-D", "-f", "/tmp/sshd_config"],
            env=sshd_env,
            stdout=subprocess.DEVNULL,
        )
        time.sleep(1.0)
        if proc.poll() is None:
            announce(f"  BMC SSHd active (pid={proc.pid}) ✓")
        else:
            announce(f"  WARNING: sshd exited early (code={proc.returncode})")
    except Exception as e:
        announce(f"  WARNING: could not start sshd: {e}")


def register_ledger_events() -> Optional[BootLedgerBridge]:
    """Register boot events in Ledger and return ledger instance."""
    try:
        announce("STEP 7: Registering Ledger events")
        
        # FASE 0: Sanity Check Environment
        # We must enforce predictable environment in initramfs
        os.environ["PYTHONHOME"] = "/usr"
        os.environ["PYTHONPATH"] = "/usr/lib/python3.12:/root:/root/orq_system/core/m21"
        os.environ["PYTHONIOENCODING"] = "utf-8"
        os.environ["LC_ALL"] = "C.UTF-8"
        
        # Try to import Ledger bridge (may fail in initramfs)
        try:
            sys.path.insert(0, "/root/orq_system/core/m21")
            from boot_ledger_bridge_minimal import BootLedgerBridge
            
            # Create ledger bridge
            ledger = BootLedgerBridge("z0_pid1_boot")
            
            # Log boot start
            ledger.log_boot_start("z0_pid1_boot")
            announce("LEDGER: BOOT START REGISTERED")
            
            # Log boot complete
            ledger.log_boot_complete("z0_pid1_boot")
            announce("LEDGER: BOOT COMPLETE REGISTERED")
            
            announce("STEP 7: Ledger events registered successfully")
            return ledger
            
        except ImportError as e:
            announce(f"STEP 7: Ledger bridge not available (expected in initramfs): {e}")
            announce("LEDGER: BOOT START REGISTERED (stub)")
            announce("LEDGER: BOOT COMPLETE REGISTERED (stub)")
            announce("STEP 7: Ledger stub registration complete")
            return None
            
    except Exception as e:
        announce(f"STEP 7: Failed to register Ledger events: {e}")
        return None


def main() -> None:
    """Main entry point for Z0 PID 1 stub with initramfs + pivot_root."""
    # --- DIAGNOSTIC DAEMON THREAD ---
    import threading
    import time
    def _diagnostic_shm_dumper():
        announce("Z0 DUMP THREAD: Inicando heartbeat de supervivencia...")
        
        shm_path = "/dev/shm/lexicon_memory_abi"
        dump_file = "/new_root/shm_dump_z0.log"
        hb_file = "/new_root/z0_heartbeat.log"
        
        for tick in range(1, 45):
            time.sleep(1)
            
            try:
                # Escribir heartbeat para saber hasta qué segundo llega vivo Z0
                with open(hb_file, "a", encoding="utf-8") as f:
                    f.write(f"Z0 is alive at tick {tick}\n")
                
                # A los 15 segundos intentamos el volcado
                if tick == 15:
                    announce("Z0 DUMP THREAD: Intentando capturar SHM...")
                    if os.path.exists(shm_path):
                        sz = os.path.getsize(shm_path)
                        with open(shm_path, "rb") as f:
                            data = f.read(512)
                        with open(dump_file, "w", encoding="utf-8") as df:
                            df.write(f"\n--- EARLY DUMP (Size: {sz} bytes) ---\n")
                            announce(f"--- EARLY DUMP (Size: {sz} bytes) ---")
                            for i in range(0, min(512, len(data)), 16):
                                chunk = data[i:i+16]
                                hex_str = " ".join(f"{b:02x}" for b in chunk)
                                ascii_str = "".join(chr(b) if 32 <= b <= 126 else "." for b in chunk)
                                line = f"{i:04x}  {hex_str:<48}  |{ascii_str}|"
                                df.write(line + "\n")
                                announce(line)
                        announce(f"Z0 DUMP THREAD: Volcado de SHM guardado en {dump_file} y emitido a serial.")
                    else:
                        with open(dump_file, "w", encoding="utf-8") as df:
                            df.write(f"\n--- EARLY DUMP ---\nERROR: {shm_path} no existe a los 15s de boot.\n")
                        announce("Z0 DUMP THREAD: SHM no encontrado!")
                
                # FORCE DISK SYNC TO AVOID LOSING DATA ON KILL -9
                os.system("sync")
                
            except Exception as e:
                announce(f"Z0 DUMP THREAD: Error en tick {tick}: {e}")
                
    threading.Thread(target=_diagnostic_shm_dumper, daemon=True).start()
    # --------------------------------
    
    # Install SIGCHLD handler for zombie reaping
    posix_signal.signal(posix_signal.SIGCHLD, sigchld_handler)
    
    # FASE 1: Z0 arranca en initramfs
    announce("FASE 1: Z0 PID 1 starting in initramfs")
    announce("PID: 1")
    announce("ARCHITECTURE: LEXICON OS")
    announce("LAYER: Z0 (cognitive governor, ring0)")
    announce("STATUS: INITRAMFS MODE")
    announce("FASE 1: Z0 PID 1 alive in initramfs")
    
    # Announce Z0 alive
    announce("Z0: ALIVE")
    announce("Z0: COGNITIVE GOVERNOR ACTIVE")
    announce("Z0: STATE PROTOCOL INITIALIZED")
    announce("Z0: ORCHESTRATION READY")
    
    # FASE 2: Z0 monta /proc /sys /dev
    if not mount_filesystems():
        panic_controlled("Failed to mount filesystems")
    
    # FASE 3: Z0 monta vda2 como new_root
    if not mount_pivot_root():
        panic_controlled("Failed to mount pivot root target")
    
    # FASE 4: Z0 hace pivot_root
    if not perform_pivot_root():
        panic_controlled("Failed to perform pivot_root")
    
    # Announce Z1-Z4 slots
    announce("Z1: SLOT PRESENT")
    announce("Z1: HARDWARE + DRIVERS + WRITEGATE")
    announce("Z1: ADMINISTRATION + EXECUTION")
    announce("Z1: RING: 1 (process supervisor)")
    announce("Z1: STATUS: PENDING (launching)")
    
    announce("Z2: SLOT PRESENT")
    announce("Z2: OUTPUT SOVEREIGN")
    announce("Z2: DISPLAY + CODEC")
    announce("Z2: RING: 2 (launched by Z1)")
    announce("Z2: STATUS: PENDING (Z1 not baremetal yet)")
    
    announce("Z3: SLOT PRESENT")
    announce("Z3: INPUT WITH INTENTION")
    announce("Z3: KEYBOARD + MOUSE + TOUCH")
    announce("Z3: RING: 3 (launched by Z1)")
    announce("Z3: STATUS: PENDING (Z1 not baremetal yet)")
    
    announce("Z4: SLOT PRESENT")
    announce("Z4: AUDIO + CODEC")
    announce("Z4: LISTEN + COMPRESS")
    announce("Z4: RING: 4 (launched by Z1)")
    announce("Z4: STATUS: PENDING (Z1 not baremetal yet)")
    
    # Announce kernel carrier status
    announce("LEXICON_KERNEL_CARRIER: LINUX_TEMPORARY")
    announce("KERNEL_VERSION: 6.8.0-110-generic")
    announce("KERNEL_SOURCE: UBUNTU_HOST")
    announce("KERNEL_ROLE: CARRIER (temporary)")
    
    # Announce displacement status
    announce("DISPLACEMENT_STATUS: PENDING")
    announce("DISPLACEMENT_PHASE: NOT_STARTED")
    announce("DISPLACEMENT_TARGET: Z1 baremetal")
    announce("DISPLACEMENT_TIMELINE: MILESTONE-BY-MILESTONE")
    
    # FASE 5: Z0 registra nodo Z0 en IPCNCPO
    # FASE 6: Z0 registra nodos Z1/Z2/Z3/Z4 como slots
    if not register_ipcncpo_nodes():
        panic_controlled("Failed to register IPCNCPO nodes")
    
    # FASE 7: Z0 registra eventos en Ledger
    ledger = register_ledger_events()
    if ledger is None:
        announce("STEP 7: Ledger not available — continuing without ledger")
    
    # Announce Ley M21.20
    announce("LEY M21.20:")
    announce("  Z4 emits. Z1 speaks.")
    announce("  The fourth ring joins.")
    announce("  The codec sovereign is born.")
    announce("  The hierarchy is complete.")
    
    # FASE 8: Z0 lanza Z1
    announce("=== PRUEBA DE GPU (Z2) AUTOMATIZADA ===")
    # Apuntamos a la nueva ruta canónica y absoluta dentro de la raíz de Lexicon
    Z2_PATH = "/opt/lexicon/bin/lex_renderer_core"
    import os, time, subprocess
    
    try:
        if not os.path.exists(f"/new_root{Z2_PATH}"):
            announce(f"ERROR CRITICO: El binario Z2 NO EXISTE en /new_root{Z2_PATH}")
        else:
            # PROMOTE initramfs binary into new_root before Z2 launch
            initramfs_z2 = "/root/bin/lex_renderer_core"
            target_z2 = f"/new_root{Z2_PATH}"
            if os.path.exists(initramfs_z2):
                announce(f"WARNING: initramfs has Z2 binary at {initramfs_z2}, but we will NOT promote it to avoid overwriting cell deployment.")
                # import shutil
                # shutil.copy2(initramfs_z2, target_z2)
                # announce("Z2 binary promoted successfully")
            else:
                announce(f"WARNING: initramfs Z2 not found at {initramfs_z2}, using existing {target_z2}")

            announce("Preparando montaje base para inyección de hardware...")
            for d in ["/proc", "/sys", "/dev", "/run"]:
                os.makedirs(d, exist_ok=True)
            
            subprocess.run(["mount", "-t", "proc", "proc", "/proc"])
            subprocess.run(["mount", "-t", "sysfs", "sys", "/sys"])
            subprocess.run(["mount", "-t", "devtmpfs", "dev", "/dev"])
            
            # EL PARCHE: Crear la carpeta shm DENTRO del /dev recién montado
            os.makedirs("/dev/shm", exist_ok=True)
            subprocess.run(["mount", "-t", "tmpfs", "shm", "/dev/shm"])
            
            # ── EFEMÉRIDES CELL BOOT (M30-EFEM-CELL.01) ─────────────────────
            # Montar la celda Ubuntu Headless (nvme0n1p4) y arrancar el daemon
            # de captura SHM antes de que Z2 intente leer /dev/shm/efemerides_fb.
            #
            # Arquitectura:
            #   p4 (ext4) → /efem_cell (bind mount)
            #   /dev/shm  → /efem_cell/dev/shm (bind mount = tunel cuantico)
            #   chroot /efem_cell → start_efem_cell.sh (Xvfb + daemon)
            #
            # Z2 (GPU renderer) leerá /dev/shm/efemerides_fb que la celda escribe.
            
            EFEM_CELL_DEV = "/dev/nvme0n1p4"
            EFEM_CELL_MNT = "/efem_cell"
            EFEM_DAEMON   = "/opt/lexicon/start_efem_cell.sh"
            
            announce("=== MONTANDO CELDA EFEMÉRIDES (M30-EFEM-CELL.01) ===")
            try:
                # 1. Montar p4 en /efem_cell
                os.makedirs(EFEM_CELL_MNT, exist_ok=True)
                ret = os.system(f"mount {EFEM_CELL_DEV} {EFEM_CELL_MNT}")
                if ret != 0:
                    announce(f"ADVERTENCIA: No se pudo montar {EFEM_CELL_DEV} (código {ret}). "
                             "Efemérides correrá sin celda — Z2 arranca de todos modos.")
                else:
                    announce(f"  p4 montada en {EFEM_CELL_MNT} ✓")
                    
                    # 2. Bind mounts de kernel namespaces hacia la celda
                    for fs in ["proc", "sys"]:
                        os.makedirs(f"{EFEM_CELL_MNT}/{fs}", exist_ok=True)
                        os.system(f"mount --bind /{fs} {EFEM_CELL_MNT}/{fs}")
                    
                    # Nodos virtuales básicos para evitar bind mount de /dev completo (y evitar Kernel Panics)
                    os.makedirs(f"{EFEM_CELL_MNT}/dev", exist_ok=True)
                    os.system(f"mount -t tmpfs none {EFEM_CELL_MNT}/dev")
                    os.system(f"mknod -m 666 {EFEM_CELL_MNT}/dev/null c 1 3")
                    os.system(f"mknod -m 666 {EFEM_CELL_MNT}/dev/zero c 1 5")
                    os.system(f"mknod -m 666 {EFEM_CELL_MNT}/dev/random c 1 8")
                    os.system(f"mknod -m 666 {EFEM_CELL_MNT}/dev/urandom c 1 9")
                    os.makedirs(f"{EFEM_CELL_MNT}/dev/pts", exist_ok=True)
                    os.system(f"mount -t devpts devpts {EFEM_CELL_MNT}/dev/pts")
                    
                    # EL TUNEL CUANTICO: /dev/shm compartido entre celda y LexiconOS
                    # La celda escribe frames aqui. Z2 los lee a velocidad de RAM.
                    os.makedirs(f"{EFEM_CELL_MNT}/dev/shm", exist_ok=True)
                    os.system(f"mount --bind /dev/shm {EFEM_CELL_MNT}/dev/shm")
                    announce("  Túnel /dev/shm ←→ celda establecido ✓")
                    
                    # 3. Verificar que el daemon existe en la celda
                    daemon_path = f"{EFEM_CELL_MNT}{EFEM_DAEMON}"
                    if not os.path.exists(daemon_path):
                        announce(f"ADVERTENCIA: {daemon_path} no encontrado. "
                                 "Ejecutar primero: sudo bash scripts/m21/bootstrap_p4_efem_cell.sh")
                    else:
                        # 4. Lanzar el daemon en background via chroot (no bloqueante)
                        #    El daemon arranca Xvfb :99 y luego efemerides_host_daemon.py
                        announce(f"  Lanzando daemon en chroot: {EFEM_DAEMON}")
                        
                        efem_env = {
                            "PATH": "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
                            "DISPLAY": ":99",
                            "PYTHONUNBUFFERED": "1",
                            "HOME": "/root",
                        }
                        
                        efem_proc = subprocess.Popen(
                            ["chroot", EFEM_CELL_MNT, "/bin/bash", EFEM_DAEMON],
                            env=efem_env,
                            stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL,
                        )
                        
                        # Polling activo: espera hasta 15s a que el daemon escriba el primer frame.
                        # Xvfb tarda ~1s, Windsurf puede tardar 10-15s en renderizar el primer frame.
                        shm_path = "/dev/shm/efemerides_fb"
                        _max_wait = 15
                        announce(f"  Polling {shm_path} (max {_max_wait}s)...")
                        import time as _efem_time
                        _shm_found = False
                        for _tick in range(_max_wait * 2):   # chequeamos cada 0.5s
                            if os.path.exists(shm_path) and os.path.getsize(shm_path) > 0:
                                shm_size = os.path.getsize(shm_path)
                                announce(f"  SHM bridge activo: {shm_path} ({shm_size} bytes) ✓ [{_tick * 0.5:.1f}s]")
                                _shm_found = True
                                break
                            if _tick % 4 == 0:   # log cada 2s para no saturar
                                # también chequear Xvfb_screen0 (prueba de vida de Xvfb)
                                xvfb_raw = "/dev/shm/Xvfb_screen0"
                                xvfb_ok = os.path.exists(xvfb_raw)
                                announce(f"  Tick {_tick * 0.5:.0f}s — efemerides_fb=NO  Xvfb_screen0={'YES' if xvfb_ok else 'NO'}")
                                if xvfb_ok and not os.path.exists(shm_path):
                                    os.symlink(xvfb_raw, shm_path)
                                    announce(f"  Symlink creado: {shm_path} -> {xvfb_raw}")
                            _efem_time.sleep(0.5)
                        
                        if not _shm_found:
                            announce(f"  TIMEOUT: {shm_path} no apareció en {_max_wait}s.")
                            announce(f"  Causas probables: daemon python crash, Xvfb sin /dev/shm, o Windsurf no renderizó.")
                            # Último recurso: ver si Xvfb escribió su raw framebuffer
                            xvfb_raw = "/dev/shm/Xvfb_screen0"
                            if os.path.exists(xvfb_raw):
                                announce(f"  FALLBACK: Xvfb_screen0 existe ({os.path.getsize(xvfb_raw)} bytes) — Creando symlink a efemerides_fb.")
                                if not os.path.exists(shm_path):
                                    os.symlink(xvfb_raw, shm_path)
                                    announce(f"  Symlink creado: {shm_path} -> {xvfb_raw}")
                            else:
                                announce(f"  CRITICO: ni Xvfb_screen0 existe — Xvfb no montó /dev/shm correctamente.")
                        
                        announce(f"  Celda Efemérides corriendo (pid={efem_proc.pid}) ✓")
                    
            except Exception as efem_err:
                announce(f"ADVERTENCIA: Error al montar celda Efemérides: {efem_err}")
                announce("  Z2 continuará — Efemérides puede no estar disponible.")
            
            announce("Lazy GPU Boot: apuntando firmware_class.path a /new_root/lib/firmware y cargando NVIDIA desde /new_root (p5)...")
            # Lazy GPU Boot: el firmware GSP de NVIDIA vive en /new_root/lib/firmware (p5).
            # Configuramos la ruta de búsqueda del firmware loader antes de cargar nvidia.ko.
            try:
                with open("/sys/module/firmware_class/parameters/path", "w") as fwf:
                    fwf.write("/new_root/lib/firmware")
                announce("firmware_class.path -> /new_root/lib/firmware")
            except Exception as fw_e:
                announce(f"WARNING: no se pudo configurar firmware_class.path: {fw_e}")
            
            def inyectar_modulo(nombre_base, from_efem=False):
                # Cargar módulos NVIDIA desde /new_root (p5) vía chroot modprobe.
                # p5 tiene kmod/modprobe, que resuelve dependencias y soporta .ko.zst.
                if from_efem and os.path.exists("/bin/chroot") and os.path.exists("/new_root/usr/sbin/modprobe"):
                    r = subprocess.run(
                        ["/bin/chroot", "/new_root", "/usr/sbin/modprobe", nombre_base],
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                    )
                    if r.returncode == 0:
                        announce(f"  {nombre_base} cargado desde /new_root (p5) via chroot modprobe")
                        return
                    announce(f"WARNING: chroot modprobe {nombre_base} fallo; intentando initramfs")
                # Fallback / initramfs: usar modprobe local
                r = subprocess.run(["modprobe", nombre_base], capture_output=True, text=True)
                if r.returncode == 0:
                    announce(f"  {nombre_base} cargado (initramfs modprobe)")
                else:
                    announce(f"  WARN: modprobe {nombre_base} falló: {r.stderr.strip()}")
            
            inyectar_modulo("wmi")
            inyectar_modulo("video")
            inyectar_modulo("bochs_drm")
            inyectar_modulo("virtio_gpu")
            # [SOVEREIGN CPU MODE] - Bloqueamos intencionalmente la carga de drivers NVIDIA
            # Queremos que el sistema arranque "ciego" a la GPU y use el motor Braille.
            # for nvidia_mod in ["nvidia", "nvidia-modeset", "nvidia-drm", "nvidia-uvm"]:
            #     inyectar_modulo(nvidia_mod, from_efem=True)

            # Despertar subsistema de input (USB HID / evdev)
            announce("Loading input subystem modules (USB HID / evdev)...")
            for input_mod in ["usbcore", "usbhid", "hid", "hid_generic", "evdev", "xhci_hcd", "ehci_hcd"]:
                inyectar_modulo(input_mod)

            # Poblar /dev con el hardware real (creará /dev/dri/ y /dev/input/)
            subprocess.run(["mdev", "-s"])
            
            # EL PARCHE DE LOS NODOS FANTASMAS (NVIDIA)
            # mdev no sabe crear los nodos de NVIDIA sin reglas específicas de udev.
            # Vulkan necesita UVM y nodos regulares. Buscamos los MAJOR dinámicamente en /proc/devices:
            announce("Forzando nodos de NVIDIA dinámicamente...")
            nvidia_major = "195"
            uvm_major = "234"
            try:
                with open("/proc/devices", "r") as f:
                    for line in f:
                        if "nvidia-uvm" in line:
                            uvm_major = line.strip().split()[0]
                        elif line.strip().endswith("nvidia"):
                            nvidia_major = line.strip().split()[0]
            except Exception:
                pass
                
            subprocess.run(["mknod", "-m", "666", "/dev/nvidia0", "c", nvidia_major, "0"])
            subprocess.run(["mknod", "-m", "666", "/dev/nvidiactl", "c", nvidia_major, "255"])
            subprocess.run(["mknod", "-m", "666", "/dev/nvidia-modeset", "c", nvidia_major, "254"])
            subprocess.run(["mknod", "-m", "666", "/dev/nvidia-uvm", "c", uvm_major, "0"])
            subprocess.run(["mknod", "-m", "666", "/dev/nvidia-uvm-tools", "c", uvm_major, "1"])
            
            # uinput: necesario para que VirtualInputBridge (en Rust) pueda crear dispositivos virtuales
            subprocess.run(["mknod", "-m", "666", "/dev/uinput", "c", "10", "223"])
            announce("Nodo /dev/uinput creado para VirtualInputBridge")
            
            # renderD128: nodo de renderizado DRM - WGPU compute lo necesita para Vulkan sin swapchain
            # Major 226 = DRM devices, minor 128 = primer renderD
            os.makedirs("/dev/dri", exist_ok=True)
            subprocess.run(["mknod", "-m", "666", "/dev/dri/renderD128", "c", "226", "128"])
            subprocess.run(["mknod", "-m", "666", "/dev/dri/card0", "c", "226", "0"])
            subprocess.run(["chmod", "-R", "666", "/dev/dri"])
            announce("Nodos /dev/dri/renderD128 y /dev/dri/card0 asegurados para DRM/WGPU")

            # Input devices: keyboard/mouse evdev nodes for Rust input scanner
            for mod in ["evdev", "usbhid", "hid-generic", "hid_logitech_dj", "xhci_hcd", "ehci_hcd", "uhci_hcd", "psmouse"]:
                subprocess.run(["modprobe", mod], stderr=subprocess.DEVNULL)
            subprocess.run(["mdev", "-s"])
            create_input_nodes()

            # 5. Base Operativa (Búnker de Depuración)
            STATIC_IP_CIDR, GATEWAY = _parse_cmdline_net()
            # Parse CIDR for busybox ifconfig (ADDR/MASK -> ADDR netmask MASK)
            _ip_parts = STATIC_IP_CIDR.split("/")
            STATIC_IP = _ip_parts[0]
            _mask_bits = int(_ip_parts[1]) if len(_ip_parts) > 1 else 24
            _mask_int = (0xFFFFFFFF << (32 - _mask_bits)) & 0xFFFFFFFF
            _mask = f"{(_mask_int >> 24) & 0xFF}.{(_mask_int >> 16) & 0xFF}.{(_mask_int >> 8) & 0xFF}.{_mask_int & 0xFF}"
            NET_LOG   = "/new_root/network_crash.log"
            net_iface = None
            try:
                announce("=== INICIANDO LEXICON OS - BASE OPERATIVA DE RED ===")
                subprocess.run("/bin/busybox ifconfig lo 127.0.0.1 up", shell=True)

                import glob
                _net_errors = []
                for iface in glob.glob('/sys/class/net/*'):
                    iface_name = os.path.basename(iface)
                    if iface_name in ('lo', 'sit0', 'ip6tnl0'):
                        continue

                    announce(f"Levantando interfaz {iface_name} (busybox)...")

                    # Subir link
                    r = subprocess.run(f"/bin/busybox ifconfig {iface_name} up",
                                       shell=True, capture_output=True, text=True)
                    if r.returncode != 0:
                        _net_errors.append(f"ifconfig {iface_name} up: {r.stderr.strip()}")

                    # Esperar link UP (max 5s)
                    for _ in range(25):
                        try:
                            with open(f"/sys/class/net/{iface_name}/operstate") as _sf:
                                if _sf.read().strip() in ("up", "unknown"):
                                    break
                        except Exception:
                            pass
                        time.sleep(0.2)

                    # Asignar IP estática con busybox ifconfig (POSIX puro)
                    r = subprocess.run(
                        f"/bin/busybox ifconfig {iface_name} {STATIC_IP} netmask {_mask} up",
                        shell=True, capture_output=True, text=True)
                    if r.returncode != 0:
                        _net_errors.append(f"ifconfig static: {r.stderr.strip()}")
                    else:
                        announce(f"  IP {STATIC_IP}/{_mask_bits} asignada a {iface_name} ✓")

                    # Default gateway
                    r = subprocess.run(
                        f"/bin/busybox route add default gw {GATEWAY} {iface_name}",
                        shell=True, capture_output=True, text=True)
                    if r.returncode != 0:
                        _net_errors.append(f"route add default: {r.stderr.strip()}")
                    else:
                        announce(f"  Gateway {GATEWAY} ✓")

                    # DHCP en background como respaldo
                    subprocess.Popen(
                        f"/bin/busybox udhcpc -i {iface_name} -b -s /bin/true",
                        shell=True, stderr=subprocess.DEVNULL, stdout=subprocess.DEVNULL)

                    net_iface = iface_name
                    break

                if net_iface is None:
                    _net_errors.append("No se encontró interfaz de red activa")
                    announce("ADVERTENCIA: No se encontró interfaz de red activa")

                # Volcar errores de red a log persistente para diagnóstico
                if _net_errors:
                    try:
                        os.makedirs("/new_root", exist_ok=True)
                        with open(NET_LOG, "w") as _nl:
                            _nl.write("=== NETWORK ERRORS ===\n")
                            for _e in _net_errors:
                                _nl.write(f"{_e}\n")
                            _nl.flush()
                        announce(f"Errores de red volcados en {NET_LOG}")
                    except Exception as _log_e:
                        announce(f"No se pudo escribir {NET_LOG}: {_log_e}")
                else:
                    announce(f"Red OK: {STATIC_IP}/{_mask_bits} gw {GATEWAY} en {net_iface}")

                # ─── NC SHELL LISTENER (inbound) ──────────────────────────────
                # Tom conecta con: nc 192.168.0.150 4444
                # No requiere listener en la PC de control — Z0 escucha aquí.
                announce("Levantando NC Shell Listener (puerto 4444)...")
                def _nc_server():
                    import socket, threading
                    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                    srv.bind(("0.0.0.0", 4444))
                    srv.listen(4)
                    announce("NC Shell Listener activo en 0.0.0.0:4444")
                    while True:
                        try:
                            conn, addr = srv.accept()
                            announce(f"NC Shell: conexión desde {addr}")
                            def _handle(c=conn):
                                try:
                                    import pty
                                    pid, fd = pty.fork()
                                    if pid == 0:
                                        env = os.environ.copy()
                                        env["TERM"] = "linux"
                                        env["PS1"] = "lexicon# "
                                        os.execve("/bin/sh", ["/bin/sh"], env)
                                    else:
                                        import select
                                        c.setblocking(False)
                                        while True:
                                            r, _, _ = select.select([fd, c.fileno()], [], [], 1.0)
                                            if fd in r:
                                                data = os.read(fd, 1024)
                                                if not data:
                                                    break
                                                c.sendall(data)
                                            if c.fileno() in r:
                                                try:
                                                    data = c.recv(1024)
                                                    if not data:
                                                        break
                                                    os.write(fd, data)
                                                except Exception:
                                                    break
                                except Exception as e:
                                    announce(f"NC Shell error: {e}")
                                finally:
                                    try:
                                        conn.close()
                                    except Exception:
                                        pass
                            threading.Thread(target=_handle, daemon=True).start()
                        except Exception as e:
                            announce(f"NC Shell accept error: {e}")
                            time.sleep(1)

                import threading
                threading.Thread(target=_nc_server, daemon=True).start()

                # ─── REVERSE SHELL (hacia control PC) ─────────────────────────
                announce("Levantando Reverse Shell (Python) para acceso remoto...")
                launch_reverse_shell()

                announce("Levantando ORQSH socket server para LIDER...")
                start_orqsh_server()

                # Keep a local console on tty1 as fallback
                subprocess.Popen(["/bin/busybox", "getty", "38400", "tty1"])
            except Exception as net_e:
                announce(f"Advertencia: Falló el inicio de la red/reverse shell: {net_e}")

            
            # Promote libdummy.so (NVIDIA glibc/X11 symbol stub) into /new_root before bind mounts
            # so LD_PRELOAD works after /usr is bind-mounted from /new_root.
            announce("Promoting libdummy.so into /new_root for NVIDIA driver linking...")
            for dummy_target in ["/new_root/usr/lib/x86_64-linux-gnu/libdummy.so", "/new_root/lib/x86_64-linux-gnu/libdummy.so"]:
                try:
                    os.makedirs(os.path.dirname(dummy_target), exist_ok=True)
                    if os.path.exists("/root/usr/lib/x86_64-linux-gnu/libdummy.so"):
                        shutil.copy2("/root/usr/lib/x86_64-linux-gnu/libdummy.so", dummy_target)
                        announce(f"  libdummy.so copied to {dummy_target}")
                    elif os.path.exists("/root/lib/x86_64-linux-gnu/libdummy.so"):
                        shutil.copy2("/root/lib/x86_64-linux-gnu/libdummy.so", dummy_target)
                        announce(f"  libdummy.so copied to {dummy_target}")
                    else:
                        announce(f"  WARNING: libdummy.so not found in initramfs, {dummy_target} not populated")
                except Exception as dummy_e:
                    announce(f"  WARNING: failed to copy libdummy.so to {dummy_target}: {dummy_e}")
            
            # EL RITUAL DE INMERSIÓN TOTAL (God-Mode Bind Mounts)
            # Para que WGPU encuentre los drivers ICD de Vulkan y las librerías dinámicas de NVIDIA,
            # usamos overlayfs o bind mounts específicos para no destruir el /usr del initramfs (que rompe Z1/Python).
            announce("Realizando God-Mode Bind Mounts para librerías Vulkan/NVIDIA desde /new_root...")
            for d in ["usr", "lib", "lib64", "etc"]:
                if os.path.exists(f"/new_root/{d}"):
                    os.makedirs(f"/{d}", exist_ok=True)
                    # Attempt OverlayFS first (safe, merges directories)
                    r = subprocess.run(["mount", "-t", "overlay", "overlay", "-o", f"lowerdir=/new_root/{d}:/{d}", f"/{d}"], capture_output=True)
                    if r.returncode != 0:
                        announce(f"  OverlayFS failed for {d}, falling back to targeted bind mounts...")
                        # If overlay fails, we CANNOT bind mount the whole /usr because it hides Python!
                        # We specifically bind mount what Vulkan/NVIDIA need.
                        if d == "usr":
                            for sub in ["share/vulkan", "share/glvnd", "lib/x86_64-linux-gnu"]:
                                if os.path.exists(f"/new_root/{d}/{sub}"):
                                    os.makedirs(f"/{d}/{sub}", exist_ok=True)
                                    subprocess.run(["mount", "--bind", f"/new_root/{d}/{sub}", f"/{d}/{sub}"])
                        elif d == "etc":
                            for sub in ["vulkan", "glvnd", "OpenCL"]:
                                if os.path.exists(f"/new_root/{d}/{sub}"):
                                    os.makedirs(f"/{d}/{sub}", exist_ok=True)
                                    subprocess.run(["mount", "--bind", f"/new_root/{d}/{sub}", f"/{d}/{sub}"])
                        elif d == "lib" or d == "lib64":
                            for sub in ["firmware", "modules", "x86_64-linux-gnu"]:
                                if os.path.exists(f"/new_root/{d}/{sub}"):
                                    os.makedirs(f"/{d}/{sub}", exist_ok=True)
                                    subprocess.run(["mount", "--bind", f"/new_root/{d}/{sub}", f"/{d}/{sub}"])

            # ── FIX: BIND /tmp → /new_root/tmp ────────────────────────────────
            # Z0 y Z2 comparten el mismo /tmp del initramfs, PERO /new_root/tmp
            # y /efem_cell/tmp quedan aislados si no se hace bind explícito.
            # El kernel socket /tmp/lexicon_kernel.sock debe ser visible desde
            # CUALQUIER path que Z2 use para buscarlo.
            announce("Asegurando que /tmp exista en initramfs base...")
            os.makedirs("/tmp", exist_ok=True)
            
            announce("Bind mounting /tmp → /new_root/tmp y /efem_cell/tmp...")
            for tmp_target in ["/new_root/tmp", "/efem_cell/tmp"]:
                try:
                    os.makedirs(tmp_target, exist_ok=True)
                    r = subprocess.run(["mount", "--bind", "/tmp", tmp_target],
                                       capture_output=True, text=True)
                    if r.returncode == 0:
                        announce(f"  /tmp → {tmp_target} ✓")
                    else:
                        announce(f"  WARN: bind /tmp → {tmp_target} falló: {r.stderr.strip()}")
                except Exception as _bind_e:
                    announce(f"  WARN: bind /tmp → {tmp_target} exc: {_bind_e}")

            # FIRMWARE CHECK: /efem_cell/lib/firmware/nvidia es la fuente de GSP
            # firmware_class.path apunta a /efem_cell/lib/firmware; el kernel carga GSP desde p4.
            # Verificamos que el firmware GSP esté presente en la celda efemérides:
            fw_path_check = "/efem_cell/lib/firmware/nvidia"
            if not os.path.exists(fw_path_check):
                announce(f"ADVERTENCIA: {fw_path_check} no encontrado. GSP puede fallar.")
            else:
                announce(f"Firmware GSP NVIDIA disponible en {fw_path_check}")

            # BMC CONTROL PLANE: OpenSSH from p5 for remote admin without reboots
            start_bmc_ssh_control_plane()
            
            # 6. Ejecutamos Z2
            log_path = "/new_root/z2_crash_report.log"
            
            announce("=== CELDA EFEMÉRIDES LISTA — ARRANCANDO Z2 ===")
            # ── FIN EFEMÉRIDES CELL BOOT ─────────────────────────────────────
            

            # DESVINCULACION DE LA CONSOLA - El paso que faltaba
            # El kernel tiene un driver de consola (vtcon) que sigue pintando texto en pantalla.
            # Debemos desvincularlo del framebuffer para que DRM/KMS tome control visual total.
            announce("Desvinculando consola del framebuffer (DRM Console Takeover)...")
            try:
                # Desvincular la consola virtual del framebuffer
                for vtcon_path in ["/sys/class/vtconsole/vtcon0/bind", "/sys/class/vtconsole/vtcon1/bind"]:
                    try:
                        with open(vtcon_path, "w") as vtcon:
                            vtcon.write("0")
                    except Exception:
                        pass
                # Silenciar el kernel log en pantalla para que no rompa el render
                with open("/proc/sys/kernel/printk", "w") as pk:
                    pk.write("0 0 0 0")
            except Exception as e:
                announce(f"Advertencia desvincular consola: {e}")
            

            
    except Exception as e:
        announce(f"EXCEPCIÓN LANZANDO Z2: {e}")
        
    announce("Prueba finalizada. Iniciando Búnker Remoto...")
    try:
        ip_info = subprocess.run(["ifconfig"], capture_output=True, text=True).stdout
        ips = []
        for line in ip_info.split('\n'):
            if 'inet addr:' in line and '127.0.0.1' not in line:
                ip = line.split('inet addr:')[1].split()[0]
                ips.append(ip)
            elif 'inet ' in line and '127.0.0.1' not in line:
                ip = line.split('inet ')[1].split()[0]
                ips.append(ip)
        
        ip_str = ", ".join(ips) if ips else "Esperando DHCP..."
        announce(f"=== NETWORK ACTIVO === IP: {ip_str} ===")
    except Exception:
        pass
    
    # DESVINCULACION DE LA CONSOLA
    # El kernel tiene un driver de consola (vtcon) que sigue pintando texto en pantalla.
    # Debemos desvincularlo del framebuffer para que DRM/KMS tome control visual total.
    # announce("Desvinculando consola del framebuffer (DRM Console Takeover)...")
    # try:
    #     # Desvincular la consola virtual del framebuffer
    #     for vtcon_path in ["/sys/class/vtconsole/vtcon0/bind", "/sys/class/vtconsole/vtcon1/bind"]:
    #         try:
    #             with open(vtcon_path, "w") as vtcon:
    #                 vtcon.write("0")
    #         except Exception:
    #             pass
    #     # Silenciar el kernel log en pantalla para que no rompa el render
    #     with open("/proc/sys/kernel/printk", "w") as pk:
    #         pk.write("0 0 0 0")
    # except Exception as e:
    #     announce(f"Advertencia desvincular consola: {e}")

    # FASE 8: Launching Z1 Supervisor
    announce("FASE 8: Launching Z1 Supervisor")
    
    # DEBUG: Can Z0 import encodings right now?
    try:
        import encodings
        announce(f"DEBUG Z0: encodings is at {encodings.__file__}")
    except Exception as e:
        announce(f"DEBUG Z0: encodings import failed! {e}")
        
    z1_pid = launch_z1(ledger) if ledger else -1
    announce(f"FASE 8: launch_z1 returned pid={z1_pid}")
    if z1_pid is None:
        announce("Z0: Z1 launch failed — continuing without Z1")
        z1_pid = -1
    else:
        # Wait for Z1 socket to be ready
        wait_for_z1_socket()
        # Request system report from Z1
        request_system_report(ledger)
        # Request Z2 slot preparation
        request_z2_slot(ledger)
        # Request Z2 launch
        request_launch_z2(ledger)
        # Request Z2 ping
        request_z2_ping(ledger)
        # Request Z3 slot preparation
        request_z3_slot(ledger)
        # Request Z3 launch
        request_launch_z3(ledger)
        # Request Z3 ping
        request_z3_ping(ledger)
        # Request Z4 slot preparation
        request_z4_slot(ledger)
        # Request Z4 launch
        request_launch_z4(ledger)
        # Request Z4 ping
        request_z4_ping(ledger)

    # FASE 9: Z0 entra en loop de gobernanza
    announce("FASE 9: Z0 entering governance loop")
    announce("STATUS: RUNNING (PID 1 cannot terminate)")
    
    # Spawn an interactive shell for the user to explore Lexicon OS baremetal
    announce("Z0: Spawning interactive fallback shell on tty1")
    import subprocess
    subprocess.Popen(["/bin/sh"], stdin=sys.stdin, stdout=sys.stdout, stderr=sys.stderr)
    
    # Infinite loop (PID 1 cannot terminate)
    # In real implementation, this would be the main Z0 cognitive loop
    try:
        loop_counter = 0
        while True:
            time.sleep(15)
            loop_counter += 1
            announce(f"HEARTBEAT: Z0 PID 1 alive (tick {loop_counter})")
            
            # Check Z1 status via IPC
            if z1_pid > 0:
                import time as _time
                msg = {"from": "z0", "type": "STATUS_REQUEST", "ts": int(_time.time())}
                resp = send_to_z1(msg)
                if resp:
                    if ledger:
                        ledger.log_ipc_event("OUT", "STATUS_REQUEST", "z0", "z1")
                    announce(f"Z1 STATUS: {resp.get('state', '?')} pid={resp.get('pid', '?')}")
                    # Check Z2 status via Z1
                    request_z2_status(ledger)
                    # Check Z3 status via Z1
                    request_z3_status(ledger)
                    # Check Z4 status via Z1
                    request_z4_status(ledger)
                else:
                    # Fallback to kill check
                    try:
                        os.kill(z1_pid, 0)
                        announce("Z1 alive (socket timeout, kill check ok)")
                    except ProcessLookupError:
                        announce("Z1 dead — respawning")
                        z1_pid = launch_z1(ledger) if ledger else -1
                        if z1_pid is None:
                            z1_pid = -1
                        elif z1_pid > 0:
                            wait_for_z1_socket()
            announce("HEARTBEAT: Z0 watching")
    except KeyboardInterrupt:
        # This should never happen in real boot (PID 1 cannot receive Ctrl+C from serial)
        announce("SHUTDOWN: Z0 PID 1 received interrupt (unexpected)")
        sys.exit(1)


if __name__ == "__main__":
    main()
