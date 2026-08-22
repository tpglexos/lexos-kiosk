#!/usr/bin/env python3
"""
efemerides_host_daemon.py  — M30-EFEM-DAEMON.04

Daemon de captura de pantalla y puente SHM para Efemérides.

CAMBIOS M30-EFEM-DAEMON.04 (GLIBC FIX):
  - ELIMINADO xdotool: su libxkbcommon requiere GLIBC_2.38, roto en P4 (Ubuntu 22.04)
  - REEMPLAZADO por inyección X11 directa via ctypes + libX11 + libXtst
  - libX11.so.6 y libXtst.so.6 son estables y NO requieren GLIBC_2.38
  - La inyección de input ahora es 100% autónoma: sin procesos externos
"""
import time
import os
import mmap
import mss
import threading
import socket
import json
import subprocess
import sys
import ctypes
import ctypes.util
import shutil
import traceback

# ── Configuración del puente SHM ─────────────────────────────────────────────
SHM_FILE   = "/dev/shm/efemerides_fb"
WIDTH      = int(sys.argv[1]) if len(sys.argv) > 2 else 1860
HEIGHT     = int(sys.argv[2]) if len(sys.argv) > 2 else 1022
CHANNELS   = 4
SHM_SIZE   = WIDTH * HEIGHT * CHANNELS
TARGET_FPS = 30

# ── Log de lanzamientos persistente ─────────────────────────────────────────
LAUNCH_LOG = "/opt/lexicon/efem_launch.log"

def _llog(msg: str):
    """Escribe al log de lanzamientos Y a stdout (doble canal)."""
    import datetime
    ts = datetime.datetime.now().strftime("%H:%M:%S.%f")[:-3]
    line = f"[{ts}] {msg}\n"
    print(f"[EFEM-LAUNCH] {msg}", flush=True)
    try:
        with open(LAUNCH_LOG, "a") as f:
            f.write(line)
    except Exception:
        pass

# ── Auto-detección de modo ───────────────────────────────────────────────────
DISPLAY   = os.environ.get("DISPLAY", ":0")
CELL_MODE = (DISPLAY == ":99")

print(f"[EFEMÉRIDES] Modo: {'CELDA (Xvfb :99)' if CELL_MODE else 'HOST (DISPLAY=' + DISPLAY + ')'}", flush=True)
print(f"[EFEMÉRIDES] Resolución SHM target: {WIDTH}x{HEIGHT} × {CHANNELS}ch = {SHM_SIZE} bytes", flush=True)
print(f"[EFEMÉRIDES] Iniciando Host Daemon v04 (SHM capture + ctypes X11 input)", flush=True)
print(f"[EFEMÉRIDES] PID={os.getpid()}  DISPLAY={DISPLAY}", flush=True)


# ══════════════════════════════════════════════════════════════════════════════
# CAPA DE INYECCIÓN X11 DIRECTA (ctypes → libX11 + libXtst)
# Sin dependencias de xdotool ni de libxkbcommon
# ══════════════════════════════════════════════════════════════════════════════

class X11Injector:
    """
    Inyecta eventos de ratón y teclado en un display X11 usando
    libX11.so.6 + libXtst.so.6 via ctypes.
    
    Estas librerías existen en cualquier Ubuntu 22.04+ y solo
    requieren GLIBC_2.17 — compatible con P4 sin problemas.
    """

    # Constantes X11
    KeyPress   = 2
    KeyRelease = 3
    ButtonPress   = 4
    ButtonRelease = 5
    MotionNotify  = 6
    CurrentTime   = 0

    def __init__(self, display_str: str):
        self.ok = False
        self._dpy = None
        try:
            self._libX11  = ctypes.cdll.LoadLibrary("libX11.so.6")
            self._libXtst = ctypes.cdll.LoadLibrary("libXtst.so.6")
        except OSError as e:
            print(f"[EFEMÉRIDES] ctypes: no se pudo cargar libX11/libXtst: {e}", flush=True)
            return

        # Prototipos
        self._libX11.XOpenDisplay.restype  = ctypes.c_void_p
        self._libX11.XOpenDisplay.argtypes = [ctypes.c_char_p]
        self._libX11.XFlush.argtypes       = [ctypes.c_void_p]
        self._libX11.XCloseDisplay.argtypes= [ctypes.c_void_p]
        self._libX11.XStringToKeysym.restype  = ctypes.c_ulong
        self._libX11.XStringToKeysym.argtypes = [ctypes.c_char_p]
        self._libX11.XKeysymToKeycode.restype  = ctypes.c_uint
        self._libX11.XKeysymToKeycode.argtypes = [ctypes.c_void_p, ctypes.c_ulong]

        self._libXtst.XTestFakeMotionEvent.argtypes = [
            ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_ulong]
        self._libXtst.XTestFakeButtonEvent.argtypes = [
            ctypes.c_void_p, ctypes.c_uint, ctypes.c_int, ctypes.c_ulong]
        self._libXtst.XTestFakeKeyEvent.argtypes = [
            ctypes.c_void_p, ctypes.c_uint, ctypes.c_int, ctypes.c_ulong]

        self._dpy = self._libX11.XOpenDisplay(display_str.encode())
        if not self._dpy:
            print(f"[EFEMÉRIDES] ctypes: XOpenDisplay({display_str}) falló", flush=True)
            return

        self.ok = True
        print(f"[EFEMÉRIDES] ctypes X11 OK: conectado a {display_str}", flush=True)

    def flush(self):
        if self._dpy:
            self._libX11.XFlush(self._dpy)

    def mouse_move(self, x: int, y: int):
        if not self.ok: return
        self._libXtst.XTestFakeMotionEvent(self._dpy, -1, x, y, self.CurrentTime)
        self.flush()

    def mouse_click(self, x: int, y: int, button: int = 1):
        if not self.ok: return
        self._libXtst.XTestFakeMotionEvent(self._dpy, -1, x, y, self.CurrentTime)
        self._libXtst.XTestFakeButtonEvent(self._dpy, button, 1, self.CurrentTime)
        self._libXtst.XTestFakeButtonEvent(self._dpy, button, 0, self.CurrentTime)
        self.flush()

    def mouse_scroll(self, direction: int):
        """direction: 4=up, 5=down"""
        if not self.ok: return
        self._libXtst.XTestFakeButtonEvent(self._dpy, direction, 1, self.CurrentTime)
        self._libXtst.XTestFakeButtonEvent(self._dpy, direction, 0, self.CurrentTime)
        self.flush()

    def _keysym_to_keycode(self, keysym_name: str) -> int:
        ks = self._libX11.XStringToKeysym(keysym_name.encode())
        if ks == 0:
            return 0
        return self._libX11.XKeysymToKeycode(self._dpy, ks)

    def key_press(self, keysym_name: str):
        if not self.ok: return
        kc = self._keysym_to_keycode(keysym_name)
        if kc == 0:
            print(f"[EFEMÉRIDES] key_press: keysym desconocido '{keysym_name}'", flush=True)
            return
        self._libXtst.XTestFakeKeyEvent(self._dpy, kc, 1, self.CurrentTime)
        self._libXtst.XTestFakeKeyEvent(self._dpy, kc, 0, self.CurrentTime)
        self.flush()

    def type_char(self, char: str):
        """Teclea un caracter mapeando el char a su keysym X11."""
        if not self.ok or not char: return

        # Mapa de caracteres especiales que tienen nombre en X11
        SPECIAL = {
            ' ': 'space', '\n': 'Return', '\t': 'Tab',
            '!': 'exclam', '"': 'quotedbl', '#': 'numbersign',
            '$': 'dollar', '%': 'percent', '&': 'ampersand',
            "'": 'apostrophe', '(': 'parenleft', ')': 'parenright',
            '*': 'asterisk', '+': 'plus', ',': 'comma',
            '-': 'minus', '.': 'period', '/': 'slash',
            ':': 'colon', ';': 'semicolon', '<': 'less',
            '=': 'equal', '>': 'greater', '?': 'question',
            '@': 'at', '[': 'bracketleft', '\\': 'backslash',
            ']': 'bracketright', '^': 'asciicircum', '_': 'underscore',
            '`': 'grave', '{': 'braceleft', '|': 'bar',
            '}': 'braceright', '~': 'asciitilde',
        }

        if char in SPECIAL:
            self.key_press(SPECIAL[char])
        elif char.isalpha() and char.isupper():
            # Shift + lowercase
            shift_kc = self._keysym_to_keycode("Shift_L")
            char_kc  = self._keysym_to_keycode(char.lower())
            if char_kc:
                self._libXtst.XTestFakeKeyEvent(self._dpy, shift_kc, 1, self.CurrentTime)
                self._libXtst.XTestFakeKeyEvent(self._dpy, char_kc,  1, self.CurrentTime)
                self._libXtst.XTestFakeKeyEvent(self._dpy, char_kc,  0, self.CurrentTime)
                self._libXtst.XTestFakeKeyEvent(self._dpy, shift_kc, 0, self.CurrentTime)
                self.flush()
        else:
            # Para la mayoría de chars, el nombre del keysym es el char mismo
            self.key_press(char)

    def type_text(self, text: str):
        for ch in text:
            self.type_char(ch)
            time.sleep(0.01)  # pequeño delay para que X11 procese cada char


# ── Mapeo de nombres de teclas a keysyms X11 ────────────────────────────────
KEY_MAP = {
    "enter":     "Return",
    "backspace": "BackSpace",
    "esc":       "Escape",
    "escape":    "Escape",
    "tab":       "Tab",
    "space":     "space",
    "up":        "Up",
    "down":      "Down",
    "left":      "Left",
    "right":     "Right",
    "delete":    "Delete",
    "home":      "Home",
    "end":       "End",
    "pageup":    "Page_Up",
    "pagedown":  "Page_Down",
    "f1":  "F1",  "f2":  "F2",  "f3":  "F3",  "f4":  "F4",
    "f5":  "F5",  "f6":  "F6",  "f7":  "F7",  "f8":  "F8",
    "f9":  "F9",  "f10": "F10", "f11": "F11", "f12": "F12",
}

# Instancia global del inyector (se inicializa en el hilo UDP para tener el DISPLAY correcto)
_x11 = None


def setup_shm() -> mmap.mmap:
    """Crea el archivo en RAM (/dev/shm) para Zero-Copy y dibuja un patrón de prueba."""
    os.makedirs("/dev/shm", exist_ok=True)
    fd = os.open(SHM_FILE, os.O_CREAT | os.O_TRUNC | os.O_RDWR)
    os.ftruncate(fd, SHM_SIZE)
    shm = mmap.mmap(fd, SHM_SIZE, mmap.MAP_SHARED, mmap.PROT_WRITE)
    os.close(fd)

    print("[EFEMÉRIDES] Dibujando patrón de prueba en SHM...", flush=True)
    pattern = bytearray(SHM_SIZE)
    for y in range(HEIGHT):
        for x in range(WIDTH):
            idx = (y * WIDTH + x) * 4
            pattern[idx]   = 255
            pattern[idx+1] = (x % 256)
            pattern[idx+2] = (y % 256)
            pattern[idx+3] = 255
    shm.seek(0)
    shm.write(pattern)
    print(f"[EFEMÉRIDES] SHM creado y pintado: {SHM_FILE} ({SHM_SIZE} bytes)", flush=True)
    return shm


def focus_pid_window(pid: int, app_name: str, delay: float = 2.0):
    """Hilo: espera delay segundos e intenta dar foco X11 a la ventana del PID."""
    def _focus():
        time.sleep(delay)
        # Intentar con xdotool si está disponible, si no usar wmctrl
        env = os.environ.copy()
        env["DISPLAY"] = DISPLAY
        for cmd in [
            ["xdotool", "search", "--pid", str(pid), "--sync", "windowfocus", "--sync"],
            ["wmctrl", "-ia", "0x0"],  # fallback: focus any
        ]:
            try:
                r = subprocess.run(cmd, env=env, timeout=5,
                                   stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
                if r.returncode == 0:
                    print(f"[EFEMÉRIDES] Focus dado a {app_name} (PID={pid})", flush=True)
                    return
            except Exception:
                pass
        print(f"[EFEMÉRIDES] Focus via subprocess falló para {app_name}, usando click central", flush=True)
        # Fallback: click en el centro de la pantalla para activar lo que haya
        if _x11 and _x11.ok:
            _x11.mouse_click(WIDTH // 2, HEIGHT // 2)
    threading.Thread(target=_focus, daemon=True).start()


def udp_input_listener():
    """Hilo que escucha inputs desde Z1 vía UDP y los inyecta directamente en X11."""
    global _x11

    # Inicializar el inyector X11 en este hilo (con el DISPLAY del entorno)
    _x11 = X11Injector(DISPLAY)
    if not _x11.ok:
        print("[EFEMÉRIDES] WARN: X11Injector falló. Input no disponible.", flush=True)

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind(("127.0.0.1", 12346))
    print("[EFEMÉRIDES] Escuchando Inputs UDP en 127.0.0.1:12346...", flush=True)

    while True:
        try:
            data, addr = sock.recvfrom(1024)
            msg = json.loads(data.decode("utf-8"))

            if msg.get("type") != "input":
                continue

            action   = msg.get("action", "")
            u        = float(msg.get("u", 0.0))
            v        = float(msg.get("v", 0.0))
            screen_x = int(u * WIDTH)
            screen_y = int(v * HEIGHT)

            # ── Mouse ──────────────────────────────────────────────────────────
            if action in ("click", "mouse_click"):
                _x11.mouse_click(screen_x, screen_y, button=1)
                print(f"[EFEMÉRIDES] mouse_click @ ({screen_x},{screen_y})", flush=True)

            elif action == "right_click":
                _x11.mouse_click(screen_x, screen_y, button=3)

            elif action == "mouse_move":
                _x11.mouse_move(screen_x, screen_y)

            elif action == "scroll":
                dy = int(msg.get("dy", 0))
                dx = int(msg.get("dx", 0))
                if dy > 0: _x11.mouse_scroll(5)   # scroll down
                elif dy < 0: _x11.mouse_scroll(4)  # scroll up
                if dx > 0: _x11.mouse_scroll(7)
                elif dx < 0: _x11.mouse_scroll(6)

            # ── Eventos Raw (Hardware Pass-through desde Z1) ───────────────────
            elif action == "raw_event":
                scancode = int(msg.get("scancode", 0))
                value = int(msg.get("value", 0))
                is_press = True if value > 0 else False
                
                if scancode == 272: # BTN_LEFT
                    _x11._libXtst.XTestFakeButtonEvent(_x11._dpy, 1, is_press, 0)
                elif scancode == 273: # BTN_RIGHT
                    _x11._libXtst.XTestFakeButtonEvent(_x11._dpy, 3, is_press, 0)
                elif scancode == 274: # BTN_MIDDLE
                    _x11._libXtst.XTestFakeButtonEvent(_x11._dpy, 2, is_press, 0)
                elif scancode == 508: # REL_WHEEL
                    if value == 1:
                        _x11._libXtst.XTestFakeButtonEvent(_x11._dpy, 4, True, 0)
                        _x11._libXtst.XTestFakeButtonEvent(_x11._dpy, 4, False, 0)
                    elif value == 255:
                        _x11._libXtst.XTestFakeButtonEvent(_x11._dpy, 5, True, 0)
                        _x11._libXtst.XTestFakeButtonEvent(_x11._dpy, 5, False, 0)
                else:
                    # Keyboard Events
                    keycode = scancode + 8
                    _x11._libXtst.XTestFakeKeyEvent(_x11._dpy, keycode, is_press, 0)
                _x11.flush()

            # ── Teclado (Naive fallback) ───────────────────────────────────────
            elif action in ("key_down", "keypress"):
                key_str = msg.get("key", "")
                if key_str:
                    xsym = KEY_MAP.get(key_str.lower(), key_str)
                    _x11.key_press(xsym)
                    print(f"[EFEMÉRIDES] keypress: {xsym}", flush=True)

            elif action == "type_char":
                char = msg.get("char", "")
                if char:
                    _x11.type_char(char)

            elif action == "type_text":
                text = msg.get("key", "") or msg.get("text", "")
                if text:
                    _x11.type_text(text)

            # ── Lanzar apps ────────────────────────────────────────────────────
            elif action == "launch":
                app = msg.get("app", "")
                env = os.environ.copy()
                env["DISPLAY"] = DISPLAY
                env["PATH"] = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/antigravity:/opt/lexicon/bin"
                env["HOME"] = "/root"

                app_map = {
                    "chrome":           ["google-chrome", "--kiosk", "--start-fullscreen", "--no-sandbox", "--disable-gpu-sandbox"],
                    "google-chrome":    ["google-chrome", "--kiosk", "--start-fullscreen", "--no-sandbox", "--disable-gpu-sandbox"],
                    "chromium":         ["chromium-browser", "--kiosk", "--start-fullscreen", "--no-sandbox", "--disable-gpu-sandbox", "--disable-dev-shm-usage", "--disable-software-rasterizer", "--disable-gpu"],
                    "chromium-browser": ["chromium-browser", "--kiosk", "--start-fullscreen", "--no-sandbox", "--disable-gpu-sandbox", "--disable-dev-shm-usage", "--disable-software-rasterizer", "--disable-gpu"],
                }

                cmd = app_map.get(app)
                if cmd:
                    # ── Diagnóstico: verificar si el binario existe ──
                    binary = cmd[0]
                    binary_path = shutil.which(binary, path=env["PATH"])
                    _llog(f"LAUNCH REQUEST: app='{app}' binary='{binary}' found_at='{binary_path}'")
                    _llog(f"  CMD: {' '.join(cmd)}")
                    _llog(f"  DISPLAY={env.get('DISPLAY')} HOME={env.get('HOME')}")
                    if not binary_path:
                        _llog(f"  ERROR: binary '{binary}' NOT FOUND in PATH")
                        # Try alternative names
                        for alt in ["chromium", "chromium-browser", "chromium-bsu", "google-chrome-stable"]:
                            alt_path = shutil.which(alt)
                            _llog(f"  ALT CHECK: {alt} -> {alt_path}")
                    try:
                        proc = subprocess.Popen(
                            cmd,
                            env=env,
                            stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT,
                        )
                        _llog(f"  POPEN OK: PID={proc.pid}")
                        focus_pid_window(proc.pid, app)

                        # Hilo monitor: captura stdout+stderr y exit code
                        def _watch(p, name, pid):
                            try:
                                out, _ = p.communicate(timeout=30)
                                rc = p.returncode
                                out_str = out.decode("utf-8", errors="replace") if out else ""
                                _llog(f"PROCESS EXIT: {name} PID={pid} rc={rc}")
                                for line in out_str.strip().splitlines()[-30:]:
                                    _llog(f"  STDOUT: {line}")
                            except subprocess.TimeoutExpired:
                                _llog(f"  STILL RUNNING after 30s: {name} PID={pid} (OK)")
                            except Exception as ex:
                                _llog(f"  WATCH ERROR: {ex}")
                        threading.Thread(
                            target=_watch, args=(proc, app, proc.pid), daemon=True
                        ).start()

                    except FileNotFoundError as e:
                        _llog(f"  POPEN FAILED (FileNotFoundError): {e}")
                    except PermissionError as e:
                        _llog(f"  POPEN FAILED (PermissionError): {e}")
                    except Exception as e:
                        _llog(f"  POPEN FAILED: {e}")
                        _llog(traceback.format_exc())
                else:
                    _llog(f"LAUNCH UNKNOWN APP: '{app}' (not in app_map)")

            else:
                pass  # Acción desconocida — ignorar silenciosamente

        except json.JSONDecodeError:
            pass
        except Exception as e:
            print(f"[EFEMÉRIDES] Error procesando input: {e}", flush=True)


def capture_loop(shm: mmap.mmap):
    """Loop principal de captura de pantalla → SHM a 30 FPS."""
    frame_interval = 1.0 / TARGET_FPS
    frame_count    = 0
    last_report    = time.monotonic()

    print(f"[EFEMÉRIDES] Iniciando loop de captura a {TARGET_FPS} FPS...", flush=True)

    with mss.mss(display=DISPLAY) as sct:
        # Determine actual available size to prevent grab errors
        try:
            mon_info = sct.monitors[0] if len(sct.monitors) > 0 else {"width": 1024, "height": 768}
            act_w = mon_info.get("width", 1024)
            act_h = mon_info.get("height", 768)
        except Exception:
            act_w, act_h = 1024, 768
            
        grab_w = min(WIDTH, act_w)
        grab_h = min(HEIGHT, act_h)
        monitor = {"top": 0, "left": 0, "width": grab_w, "height": grab_h}
        print(f"[EFEMÉRIDES] Screen detected: {act_w}x{act_h}. Grabbing {grab_w}x{grab_h} into {WIDTH}x{HEIGHT} SHM.", flush=True)

        while True:
            t0 = time.monotonic()
            try:
                screenshot = sct.grab(monitor)
                raw = bytes(screenshot.raw)

                if grab_w == WIDTH and grab_h == HEIGHT:
                    # Fast path (Exact match)
                    if len(raw) >= SHM_SIZE:
                        shm[:SHM_SIZE] = raw[:SHM_SIZE]
                    elif len(raw) > 0:
                        shm[:len(raw)] = raw
                else:
                    # Stride-aware line-by-line copy
                    src_stride = grab_w * 4
                    dst_stride = WIDTH * 4
                    for y in range(grab_h):
                        shm.seek(y * dst_stride)
                        src_offset = y * src_stride
                        shm.write(raw[src_offset : src_offset + src_stride])

                frame_count += 1
                now = time.monotonic()
                if now - last_report >= 5.0:
                    fps = frame_count / (now - last_report)
                    shm.seek(0)
                    px0 = shm.read(4)
                    b, g, r, a = px0[0], px0[1], px0[2], px0[3]
                    print(f"[EFEMÉRIDES] Frame {frame_count} | FPS≈{fps:.1f} | raw={len(raw)}B | px0=BGRA({b},{g},{r},{a})", flush=True)
                    frame_count = 0
                    last_report = now

            except Exception as e:
                print(f"[EFEMÉRIDES] Capture error: {e}", flush=True)
                # Draw Red Screen of Death pattern to SHM
                error_pattern = bytearray(SHM_SIZE)
                for y in range(HEIGHT):
                    for x in range(WIDTH):
                        idx = (y * WIDTH + x) * 4
                        error_pattern[idx]   = 0     # B
                        error_pattern[idx+1] = 0     # G
                        error_pattern[idx+2] = 255   # R
                        error_pattern[idx+3] = 255   # A
                shm.seek(0)
                shm.write(error_pattern)
                time.sleep(1.0) # Prevent CPU spinning on crash

            elapsed = time.monotonic() - t0
            sleep_t = frame_interval - elapsed
            if sleep_t > 0:
                time.sleep(sleep_t)


def main():
    print("[EFEMÉRIDES] Pausa de 5 segundos para mostrar patrón de prueba...", flush=True)
    shm = setup_shm()
    time.sleep(5)

    t = threading.Thread(target=udp_input_listener, daemon=True)
    t.start()

    capture_loop(shm)


if __name__ == "__main__":
    main()
