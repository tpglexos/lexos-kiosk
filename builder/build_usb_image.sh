#!/bin/bash
# builder/build_usb_image.sh
# Crea una imagen USB booteable standalone para Sovereign Kiosk OS.
# ¡NO MODIFICA NINGÚN ARCHIVO DE lexicon_core NI DEL OS PERSONAL (Kingston)!
#
# Arquitectura de la imagen:
#   P1 (ESP, FAT32, 512MB):   systemd-boot + Kernel + Initramfs kiosk
#   P2 (ext4, 256MB):         Sovereign Root (binarios Z1/Z2 del Kiosk)
#   P3 (ext4, ~resto):        Kiosk Cell — Ubuntu mínimo (debootstrap) + Chromium
#                              Esta partición NUNCA se escribe en producción.
#                              El PID1 la monta como read-only y aplica OverlayFS.

set -euo pipefail

# ─────────────────────────────────────────────
#  LIMPIEZA AUTOMÁTICA EN CASO DE ERROR
# ─────────────────────────────────────────────
LOOP_DEV=""
cleanup() {
    echo ""
    echo "[CLEANUP] Desmontando particiones y liberando loop device..."
    umount "$MNT_ESP"  2>/dev/null || true
    umount "$MNT_SOV"  2>/dev/null || true
    umount "$MNT_CELL" 2>/dev/null || true
    [ -n "$LOOP_DEV" ] && losetup -d "$LOOP_DEV" 2>/dev/null || true
}
trap cleanup EXIT

if [ "$EUID" -ne 0 ]; then
    echo "ERROR: Debe ejecutarse como root (sudo)."
    exit 1
fi

# ─────────────────────────────────────────────
#  RUTAS
# ─────────────────────────────────────────────
KIOSK_DIR="$(cd "$(dirname "$0")/.." && pwd)"   # sovereign-kiosk-os/
CORE_DIR="/home/tom/orq_GPU/lexicon_core"       # Para tomar Z1/Z2 compilados
OUTPUT_DIR="$KIOSK_DIR/build"
IMG_NAME="$OUTPUT_DIR/lexos_kiosk_edition.img"
IMG_SIZE_MB=4096

MNT_ESP="/mnt/kiosk_build_esp"
MNT_SOV="/mnt/kiosk_build_sov"
MNT_CELL="/mnt/kiosk_build_cell"

KERNEL_VER=$(uname -r)
KERNEL_PATH="/boot/vmlinuz-$KERNEL_VER"
echo "=== SOVEREIGN KIOSK OS — USB IMAGE BUILDER ==="

BUILD_BASE=true
BUILD_DRIVERS=true
BUILD_PID1=true
BUILD_IMAGE=true
IS_RELEASE=false

while [[ $# -gt 0 ]]; do
  case $1 in
    --release)
      IS_RELEASE=true
      shift
      ;;
    --core-only)
      BUILD_DRIVERS=false
      BUILD_PID1=false
      BUILD_IMAGE=false
      shift
      ;;
    --drivers-only)
      BUILD_BASE=false
      BUILD_PID1=false
      BUILD_IMAGE=false
      shift
      ;;
    --pid1-only)
      BUILD_BASE=false
      BUILD_DRIVERS=false
      BUILD_IMAGE=false
      shift
      ;;
    *)
      echo "Argumento desconocido: $1"
      exit 1
      ;;
  esac
done

echo "Kiosk dir  : $KIOSK_DIR"
echo "Output dir : $OUTPUT_DIR"
mkdir -p "$OUTPUT_DIR"

# ─────────────────────────────────────────────
#  STEP 1: Compilar Kiosk PID1 (PROPIO, no toca lexicon_core)
if [ "$BUILD_PID1" = true ]; then
# ─────────────────────────────────────────────
echo ""
echo "[1/8] Compilando Kiosk PID1 (OverlayFS integrado)..."
export PATH=$PATH:/home/tom/.cargo/bin:/root/.cargo/bin
export CARGO_HOME=/home/tom/.cargo
export RUSTUP_HOME=/home/tom/.rustup
export CC_x86_64_unknown_linux_musl=musl-gcc
export CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER=musl-gcc

cd "$KIOSK_DIR/pid1"
cargo build --release --target x86_64-unknown-linux-musl
KIOSK_PID1_BIN="$KIOSK_DIR/pid1/target/x86_64-unknown-linux-musl/release/kiosk_pid1"

if [ ! -f "$KIOSK_PID1_BIN" ]; then
    echo "ERROR: Kiosk PID1 binary no encontrado en $KIOSK_PID1_BIN"
    exit 1
fi
echo "[OK] kiosk_pid1 compilado: $KIOSK_PID1_BIN"

# ─────────────────────────────────────────────
#  STEP 2: Compilar Z1 / Z2 (tomados de lexicon_core, read-only — solo binarios)
# ─────────────────────────────────────────────
echo ""
echo "[2/8] Compilando Z1/Z2 desde lexicon_core..."
cd "$CORE_DIR/rust/lex_z1_server"
cargo build --release --target x86_64-unknown-linux-musl
cd "$CORE_DIR/rust/lex_z2_server"
cargo build --release --target x86_64-unknown-linux-musl

Z1_BIN="$CORE_DIR/rust/lex_z1_server/target/x86_64-unknown-linux-musl/release/lex_z1_server"
Z2_BIN="$CORE_DIR/rust/lex_z2_server/target/x86_64-unknown-linux-musl/release/lex_z2_server"
echo "[OK] Z1: $Z1_BIN"
echo "[OK] Z2: $Z2_BIN"

# ─────────────────────────────────────────────
#  STEP 3: Construir Initramfs para el Kiosk
# ─────────────────────────────────────────────
echo ""
echo "[3/8] Construyendo Kiosk Initramfs..."
INITRAMFS_WORK="/tmp/kiosk_initramfs_work"
    INITRAMFS_OUT="$OUTPUT_DIR/kiosk_initramfs.cpio.gz"

rm -rf "$INITRAMFS_WORK"
mkdir -p "$INITRAMFS_WORK"/{proc,sys,dev,run,tmp,mnt,bin,sbin,usr/bin,usr/sbin,lib,etc}
mkdir -p "$INITRAMFS_WORK/lib/modules/$KERNEL_VER/kernel/drivers"
mkdir -p "$INITRAMFS_WORK/mnt/sovereign"
mkdir -p "$INITRAMFS_WORK/mnt/kiosk_lower"
mkdir -p "$INITRAMFS_WORK/mnt/kiosk_ram"
mkdir -p "$INITRAMFS_WORK/mnt/kiosk_cell"

# PID1 del kiosk como /init
cp "$KIOSK_PID1_BIN" "$INITRAMFS_WORK/init"
chmod +x "$INITRAMFS_WORK/init"

# Busybox para herramientas de shell (modprobe, sh, etc.)
if [ -f "/bin/busybox" ]; then
    cp /bin/busybox "$INITRAMFS_WORK/bin/busybox"
    chmod +x "$INITRAMFS_WORK/bin/busybox"
    for applet in $(/bin/busybox --list); do
        if [ "$applet" = "busybox" ]; then continue; fi
        ln -sf /bin/busybox "$INITRAMFS_WORK/bin/$applet"   2>/dev/null || true
        ln -sf /bin/busybox "$INITRAMFS_WORK/sbin/$applet"  2>/dev/null || true
    done
fi

# Módulos del kernel — incluir 'overlay' es CRÍTICO para OverlayFS
for drv in nvme input hid usb video virtio block net fs/overlay fs/squashfs i2c pinctrl mfd; do
    if [ -d "/lib/modules/$KERNEL_VER/kernel/drivers/$drv" ]; then
        mkdir -p "$INITRAMFS_WORK/lib/modules/$KERNEL_VER/kernel/drivers/$drv"
        cp -r "/lib/modules/$KERNEL_VER/kernel/drivers/$drv/." \
              "$INITRAMFS_WORK/lib/modules/$KERNEL_VER/kernel/drivers/$drv/"
    fi
done

# Módulo overlay (puede estar en fs/, no en drivers/)
OVERLAY_KO=$(find "/lib/modules/$KERNEL_VER" -name "overlay.ko*" 2>/dev/null | head -1)
if [ -n "$OVERLAY_KO" ]; then
    OVERLAY_DEST="$INITRAMFS_WORK/lib/modules/$KERNEL_VER/kernel/fs/overlay"
    mkdir -p "$OVERLAY_DEST"
    cp "$OVERLAY_KO" "$OVERLAY_DEST/"
    echo "[OK] overlay.ko inyectado en initramfs"
else
    echo "[WARN] overlay.ko no encontrado — OverlayFS puede fallar en QEMU."
fi

# Descomprimir módulos ZSTD si es necesario
find "$INITRAMFS_WORK/lib/modules/$KERNEL_VER" -name "*.ko.zst" \
     -exec zstd -d --rm {} \; 2>/dev/null || true

# Regenerar modules.dep para modprobe
depmod -a -b "$INITRAMFS_WORK" "$KERNEL_VER" 2>/dev/null || true

# mdev.conf para auto-carga de módulos
cat > "$INITRAMFS_WORK/etc/mdev.conf" <<'EOF'
$MODALIAS=.* 0:0 660 @/sbin/modprobe "$MODALIAS"
EOF

# Firmware de red y GPU
mkdir -p "$INITRAMFS_WORK/lib/firmware"
for fwdir in rtl_nic intel amdgpu i915 nvidia nouveau; do
    [ -d "/lib/firmware/$fwdir" ] && cp -r "/lib/firmware/$fwdir" "$INITRAMFS_WORK/lib/firmware/"
done

# Empaquetar en CPIO
echo "[3/8] Empaquetando initramfs..."
cd "$INITRAMFS_WORK"
find . -print0 | cpio --null -ov --format=newc | gzip -9 > "$INITRAMFS_OUT"
cd -
echo "[OK] Initramfs: $INITRAMFS_OUT"

# Expose generic names for direct copying to NVMe without image creation
cp "$KERNEL_PATH" "$OUTPUT_DIR/vmlinuz-kiosk"
cp "$INITRAMFS_OUT" "$OUTPUT_DIR/initramfs-kiosk.img"

# ─────────────────────────────────────────────
fi

#  STEP 4: Crear imagen de disco
if [ "$BUILD_IMAGE" = true ]; then
# ─────────────────────────────────────────────
echo ""
echo "[4/8] Creando imagen de disco ($IMG_SIZE_MB MB)..."
dd if=/dev/zero of="$IMG_NAME" bs=1M count=$IMG_SIZE_MB status=progress

parted -s "$IMG_NAME" mklabel gpt
# P1: ESP (systemd-boot + kernel + initramfs)
parted -s "$IMG_NAME" mkpart ESP    fat32  1MiB  513MiB
parted -s "$IMG_NAME" set 1 esp on
# P2: Sovereign Root (Z1/Z2 binaries + identity file)
parted -s "$IMG_NAME" mkpart SOVEREIGN ext4 513MiB 769MiB
# P3: Kiosk Cell Ubuntu (read-only en producción, OverlayFS desde P1)
parted -s "$IMG_NAME" mkpart KIOSK_CELL ext4 769MiB 100%

LOOP_DEV=$(losetup -P --show -f "$IMG_NAME")
echo "[OK] Loop device: $LOOP_DEV"

# ─────────────────────────────────────────────
#  STEP 5: Formatear particiones
# ─────────────────────────────────────────────
echo ""
echo "[5/8] Formateando particiones..."
mkfs.vfat -F32 -n "KIOSK_ESP"  "${LOOP_DEV}p1"
mkfs.ext4 -F   -L "KIOSK_SOV"  "${LOOP_DEV}p2"

sync
# Disable metadata_csum on P3: not needed for read-only OverlayFS lower layer,
# and avoids group descriptor checksum failures from large debootstrap writes.
mkfs.ext4 -F   -L "KIOSK_CELL" -O ^metadata_csum,^64bit "${LOOP_DEV}p3"
sync

# ─────────────────────────────────────────────
#  STEP 6: Instalar systemd-boot y Kernel en P1 (ESP)
# ─────────────────────────────────────────────
echo ""
echo "[6/8] Instalando systemd-boot en P1..."
mkdir -p "$MNT_ESP"
mount "${LOOP_DEV}p1" "$MNT_ESP"

# Verificar si bootctl está disponible; si no, instalar paquete
if ! command -v bootctl &>/dev/null; then
    echo "[6/8] bootctl no encontrado. Instalando systemd-boot y systemd-boot-efi..."
    apt-get install -y systemd-boot systemd-boot-efi 2>&1 | tail -3
fi

if command -v bootctl &>/dev/null; then
    bootctl --path="$MNT_ESP" install
else
    # Fallback manual: copiar el EFI stub directamente desde el paquete
    echo "[6/8] Fallback: instalando EFI stub manualmente..."
    EFI_STUB=$(find /usr/lib/systemd/boot/efi/ -name "systemd-bootx64.efi" 2>/dev/null | head -1)
    if [ -z "$EFI_STUB" ]; then
        # Extraer temporalmente del paquete sin instalarlo
        TMPDIR_PKG=$(mktemp -d /tmp/sdboot_XXXXXX)
        apt-get download systemd-boot-efi 2>/dev/null
        dpkg-deb -x systemd-boot-efi_*.deb "$TMPDIR_PKG" 2>/dev/null || true
        mv systemd-boot-efi_*.deb "$TMPDIR_PKG/" 2>/dev/null || true
        EFI_STUB=$(find "$TMPDIR_PKG" -name "systemd-bootx64.efi" 2>/dev/null | head -1)
    fi
    if [ -n "$EFI_STUB" ]; then
        mkdir -p "$MNT_ESP/EFI/BOOT"
        mkdir -p "$MNT_ESP/EFI/systemd"
        cp "$EFI_STUB" "$MNT_ESP/EFI/BOOT/BOOTx64.EFI"
        cp "$EFI_STUB" "$MNT_ESP/EFI/systemd/systemd-bootx64.efi"
        echo "[OK] EFI stub instalado manualmente."
    else
        echo "ERROR: No se pudo obtener el EFI stub de systemd-boot."
        umount "$MNT_ESP"
        losetup -d "$LOOP_DEV"
        exit 1
    fi
fi

mkdir -p "$MNT_ESP/loader/entries"
cat > "$MNT_ESP/loader/loader.conf" <<EOF
default kiosk.conf
timeout 2
editor no
EOF

cp "$KERNEL_PATH" "$MNT_ESP/vmlinuz-kiosk"
cp "$INITRAMFS_OUT" "$MNT_ESP/initramfs-kiosk.img"

# Copiarlos también a la carpeta de build para poder usarlos en el "Escudo NVMe"
cp "$KERNEL_PATH" "$OUTPUT_DIR/vmlinuz-kiosk"
cp "$INITRAMFS_OUT" "$OUTPUT_DIR/initramfs-kiosk.img"

PART3_UUID=$(blkid -s PARTUUID -o value "${LOOP_DEV}p3")
cat > "$MNT_ESP/loader/entries/kiosk.conf" <<EOF
title   Sovereign Kiosk OS
linux   /vmlinuz-kiosk
initrd  /initramfs-kiosk.img
options console=tty1 console=ttyS0,115200 loglevel=7 ima=off
EOF

sync
umount "$MNT_ESP"
echo "[OK] P1 (ESP) listo con systemd-boot."

# ─────────────────────────────────────────────
#  STEP 7: Poblar P2 — Sovereign Root
# ─────────────────────────────────────────────
echo ""
echo "[7/8] Poblando P2 — Sovereign Root (binarios Z1/Z2)..."
mkdir -p "$MNT_SOV"
mount "${LOOP_DEV}p2" "$MNT_SOV"

mkdir -p "$MNT_SOV/bin"
cp "$Z1_BIN" "$MNT_SOV/bin/z1_server.elf"
cp "$Z2_BIN" "$MNT_SOV/bin/z2_server.elf"

# Archivo centinela — PID1 busca este archivo para verificar que montó la partición correcta
touch "$MNT_SOV/.kiosk_sovereign_root"

sync
umount "$MNT_SOV"
echo "[OK] P2 (Sovereign Root) listo."

# ─────────────────────────────────────────────
fi

#  STEP 8: Empaquetar efemerides.sqfs y copiar a P3 (Cartridge Storage)
if [ "$BUILD_BASE" = true ]; then
# ─────────────────────────────────────────────
echo ""
echo "[8/8] Construyendo efemerides.sqfs vía debootstrap (puede tardar ~5-10 min)..."
CART_BUILD="/tmp/cartridge_build"
rm -rf "$CART_BUILD"
mkdir -p "$CART_BUILD"

if ! command -v debootstrap &>/dev/null; then
    echo "Instalando debootstrap..."
    apt-get install -y debootstrap
fi
if ! command -v mksquashfs &>/dev/null; then
    echo "Instalando squashfs-tools..."
    apt-get install -y squashfs-tools
fi

# Desactivar set -e temporalmente para que los errores de apt no aborte el script
set +e

# Ubuntu Jammy mínimo. Incluimos ca-certificates en el include inicial
# para que HTTPS funcione desde el primer apt-get update dentro del chroot.
echo "[8/8] Ejecutando debootstrap..."
debootstrap \
    --variant=minbase \
    --arch=amd64 \
    --include=ca-certificates,wget,gnupg \
    jammy "$CART_BUILD" http://archive.ubuntu.com/ubuntu/
DBOOT_RC=$?
set -e

if [ $DBOOT_RC -ne 0 ]; then
    echo "ERROR: debootstrap falló (rc=$DBOOT_RC). Abortando."
    exit 1
fi

# Sentinel file (PID1 just mounts sqfs, but we leave this inside the sqfs for manual checks)
touch "$CART_BUILD/.kiosk_efem_cell"

echo "[8/8] Provisionando Cartucho (Chromium + Xvfb + Efemerides)..."

# ── Copiar archivos del host ───────────────────────────────────────────────
cp /etc/resolv.conf "$CART_BUILD/etc/resolv.conf"
mkdir -p "$CART_BUILD/opt/lexicon"
cp "$KIOSK_DIR/bridge/hardware_display_bridge.py" \
   "$CART_BUILD/opt/lexicon/efemerides_host_daemon.py"
# log_aggregator es opcional — no abortamos si no existe
[ -f "$KIOSK_DIR/bridge/log_aggregator.py" ] && \
    cp "$KIOSK_DIR/bridge/log_aggregator.py" "$CART_BUILD/opt/lexicon/lex_log_center.py"
# Chmod seguro — solo para archivos .py que existan
find "$CART_BUILD/opt/lexicon/" -name "*.py" -exec chmod +x {} \;

# ── Openbox config ────────────────────────────────────────────────────────
mkdir -p "$CART_BUILD/root/.config/openbox"
cat > "$CART_BUILD/root/.config/openbox/rc.xml" <<'RCXML'
<?xml version="1.0" encoding="UTF-8"?>
<openbox_config xmlns="http://openbox.org/3.4/rc">
  <applications>
    <application class="*">
      <maximized>true</maximized>
      <decor>false</decor>
    </application>
  </applications>
  <keyboard>
    <keybind key="Escape">
      <action name="Execute">
        <command>/opt/lexicon/nav.sh "file:///opt/lexicon/lexos_dashboard.html"</command>
      </action>
    </keybind>
    <keybind key="F1">
      <action name="Execute">
        <command>/opt/lexicon/nav.sh "file:///opt/lexicon/lexos_dashboard.html"</command>
      </action>
    </keybind>
    <keybind key="F2">
      <action name="Execute">
        <command>/opt/lexicon/nav.sh "https://google.com"</command>
      </action>
    </keybind>
    <keybind key="F3">
      <action name="Execute">
        <command>/opt/lexicon/nav.sh "file:///opt/lexicon/wasm_desktop/index.html"</command>
      </action>
    </keybind>
    <keybind key="F4">
      <action name="Execute">
        <command>/opt/lexicon/nav.sh "file:///opt/lexicon/help.html"</command>
      </action>
    </keybind>
    <keybind key="F9">
      <action name="Execute">
        <command>/opt/lexicon/nav.sh "file:///opt/lexicon/lexos_telemetry.html"</command>
      </action>
    </keybind>
    <keybind key="End">
      <action name="Execute">
        <command>/opt/lexicon/reboot.sh</command>
      </action>
    </keybind>
    <keybind key="F7">
      <action name="Execute">
        <command>xterm -bg '#0b0c10' -fg '#66fcf1' -geometry 200x25+0+0 -b 10 -title "ORQSH Console" -e "bash --rcfile /opt/lexicon/orqsh_profile"</command>
      </action>
    </keybind>
    <keybind key="masculine">
      <action name="Execute">
        <command>xterm -bg '#0b0c10' -fg '#66fcf1' -geometry 200x25+0+0 -b 10 -title "ORQSH Console" -e "bash --rcfile /opt/lexicon/orqsh_profile"</command>
      </action>
    </keybind>
    <keybind key="grave">
      <action name="Execute">
        <command>xterm -bg '#0b0c10' -fg '#66fcf1' -geometry 200x25+0+0 -b 10 -title "ORQSH Console" -e "bash --rcfile /opt/lexicon/orqsh_profile"</command>
      </action>
    </keybind>
  </keyboard>
</openbox_config>
RCXML

# ── Script de Navegación Rápida (F-Keys) ──────────────────────────────────
mkdir -p "$CART_BUILD/opt/lexicon"
cat > "$CART_BUILD/opt/lexicon/nav.sh" <<'EOF'
#!/bin/bash
URL="$1"
killall -9 chrome google-chrome 2>/dev/null || true
rm -rf /root/.config/google-chrome/Default/Preferences 2>/dev/null || true
google-chrome-stable --kiosk --no-sandbox --disable-dev-shm-usage \
    --disable-gpu --disable-software-rasterizer --allow-file-access-from-files \
    "$URL" 2>/dev/null &
EOF
chmod +x "$CART_BUILD/opt/lexicon/nav.sh"

# ── Demonio de Telemetría ─────────────────────────────────────────────────
mkdir -p "$CART_BUILD/opt/lexicon"
cat > "$CART_BUILD/opt/lexicon/telemetry_daemon.py" <<'EOF'
import os
import time
import json
import subprocess

OUTPUT = "/tmp/telemetry.json"
TMP_OUT = "/tmp/telemetry.json.tmp"

def get_cpu_and_iowait():
    try:
        with open("/proc/stat", "r") as f:
            lines = f.readlines()
        for line in lines:
            if line.startswith("cpu "):
                parts = line.split()
                user = int(parts[1])
                nice = int(parts[2])
                system = int(parts[3])
                idle = int(parts[4])
                iowait = int(parts[5])
                irq = int(parts[6])
                softirq = int(parts[7])
                
                total = user + nice + system + idle + iowait + irq + softirq
                idle_total = idle + iowait
                return total, idle_total, iowait, total
    except:
        pass
    return 0, 0, 0, 1

def get_mem_info():
    try:
        mem = {}
        with open("/proc/meminfo", "r") as f:
            for line in f:
                parts = line.split()
                mem[parts[0].replace(":", "")] = int(parts[1])
        total = mem.get("MemTotal", 1) // 1024
        available = mem.get("MemAvailable", 0) // 1024
        used = total - available
        cached = mem.get("Cached", 0) // 1024
        return f"{used}M / {total}M", f"Act: {used}M | Cac: {cached}M"
    except:
        return "0M / 0M", "0M / 0M"

def get_overlay_usage():
    try:
        st = os.statvfs('/')
        total = (st.f_blocks * st.f_frsize) / (1024*1024)
        free = (st.f_bavail * st.f_frsize) / (1024*1024)
        used = total - free
        percent = (used / total) * 100 if total > 0 else 0
        return f"{used:.1f}M / {total:.1f}M", f"{percent:.1f}%"
    except:
        return "0M / 0M", "0%"

def get_net_io(prev_rx, prev_tx):
    try:
        rx, tx = 0, 0
        with open("/proc/net/dev", "r") as f:
            for line in f:
                if ":" in line and "lo:" not in line:
                    parts = line.split(":")[1].split()
                    rx += int(parts[0])
                    tx += int(parts[8])
        diff_rx = max(0, rx - prev_rx)
        diff_tx = max(0, tx - prev_tx)
        return f"{diff_rx // 1024} KB/s", f"{diff_tx // 1024} KB/s", rx, tx
    except:
        return "0 KB/s", "0 KB/s", prev_rx, prev_tx

def get_top_procs():
    try:
        out = subprocess.check_output(["ps", "ax", "-o", "pid,user,%cpu,%mem,comm", "--sort=-%cpu"], text=True)
        lines = out.strip().split("\n")[1:11] # Top 10
        procs = []
        for line in lines:
            parts = line.split(None, 4)
            if len(parts) == 5:
                procs.append({"pid": parts[0], "user": parts[1], "cpu": parts[2], "mem": parts[3], "cmd": parts[4]})
        return procs
    except:
        return []

def get_uptime():
    try:
        with open("/proc/uptime", "r") as f:
            uptime = float(f.read().split()[0])
            h = int(uptime // 3600)
            m = int((uptime % 3600) // 60)
            s = int(uptime % 60)
            return f"{h}:{m:02d}:{s:02d}"
    except:
        return "0:00:00"

prev_cpu_total, prev_cpu_idle = 0, 0
prev_rx, prev_tx = 0, 0

while True:
    total, idle, iowait, io_total = get_cpu_and_iowait()
    diff_total = total - prev_cpu_total
    diff_idle = idle - prev_cpu_idle
    cpu_usage = 100.0 * (1.0 - (diff_idle / diff_total)) if diff_total > 0 else 0.0
    prev_cpu_total, prev_cpu_idle = total, idle
    
    iowait_pct = (iowait / io_total) * 100.0 if io_total > 0 else 0.0
    
    ram_str, ram_detail = get_mem_info()
    fs_str, fs_pct = get_overlay_usage()
    net_rx, net_tx, prev_rx, prev_tx = get_net_io(prev_rx, prev_tx)
    procs = get_top_procs()
    uptime = get_uptime()
    
    data = {
        "cpu": f"{cpu_usage:.1f}",
        "iowait": f"{iowait_pct:.1f}",
        "ram": ram_str,
        "ram_detail": ram_detail,
        "fs": fs_str,
        "fs_pct": fs_pct,
        "net_rx": net_rx,
        "net_tx": net_tx,
        "uptime": uptime,
        "procs": procs
    }
    
    with open(TMP_OUT, "w") as f:
        json.dump(data, f)
    os.rename(TMP_OUT, OUTPUT)
    
    time.sleep(1)
EOF
chmod +x "$CART_BUILD/opt/lexicon/telemetry_daemon.py"
# ── Console Cartridge (ORQSH) ─────────────────────────────────────────────
cat > "$CART_BUILD/opt/lexicon/orqsh_profile" <<'EOF'
# Source standard bashrc if exists
[ -f /etc/bash.bashrc ] && . /etc/bash.bashrc
# Custom LexOS ORQSH Prompt
export PS1='\[\e[36;1m\]orqsh\[\e[0m\]@\[\e[32;1m\]lexos-kiosk\[\e[0m\] \w > '
alias ll='ls -la'
alias htop='top'
clear
echo -e "\e[36;1m========================================\e[0m"
echo -e "\e[36;1m    ORQSH CONSOLE (RING 3 ISOLATED)     \e[0m"
echo -e "\e[36;1m========================================\e[0m"
echo "Type 'exit' or press F1 to close."
EOF
chmod +x "$CART_BUILD/opt/lexicon/orqsh_profile"
# ── Dashboard HTML ────────────────────────────────────────────────────────
cat > "$CART_BUILD/opt/lexicon/lexos_dashboard.html" <<'DASHBOARD_HTML'
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Lex OS Kiosk Edition</title>
    <style>
        * { margin: 0; padding: 0; box-sizing: border-box; }
        body {
            background: #0b0c10;
            color: #66fcf1;
            font-family: 'Courier New', Courier, monospace;
            display: flex;
            flex-direction: column;
            justify-content: center;
            align-items: center;
            height: 100vh;
            overflow: hidden;
            user-select: none;
        }
        .ascii { white-space: pre; font-size: 0.8em; color: #c5c6c7; margin-bottom: 20px; text-shadow: 0 0 5px #45a29e; }
        .grid { display: grid; grid-template-columns: repeat(4, 1fr); gap: 20px; margin-bottom: 40px; width: 100%; max-width: 900px; }
        .card { background: rgba(31, 40, 51, 0.5); border: 1px solid #45a29e; padding: 20px; text-align: center; border-radius: 4px; box-shadow: inset 0 0 10px rgba(102, 252, 241, 0.1); }
        .label { font-size: 0.75em; color: #c5c6c7; text-transform: uppercase; letter-spacing: 0.1em; }
        .value { font-size: 1.4em; font-weight: bold; color: #66fcf1; margin-top: 8px; white-space: pre-line; }
        .menu { display: flex; flex-direction: column; gap: 16px; width: 100%; max-width: 600px; }
        .row { display: flex; gap: 16px; width: 100%; }
        button { flex: 1; background: rgba(11, 12, 16, 0.8); border: 1px solid #66fcf1; color: #66fcf1; padding: 16px; font-size: 1.1em; font-family: 'Courier New', Courier, monospace; cursor: pointer; transition: all 0.2s ease; text-transform: uppercase; }
        button.danger { border-color: #ff4c4c; color: #ff4c4c; }
        button.danger:hover { background: #ff4c4c; color: #0b0c10; box-shadow: 0 0 15px rgba(255, 76, 76, 0.5); }
        button:hover:not(.danger) { background: #45a29e; color: #0b0c10; box-shadow: 0 0 15px rgba(102, 252, 241, 0.5); }
        button:active { transform: scale(0.98); }
        .label { font-size: 0.75em; color: #c5c6c7; text-transform: uppercase; letter-spacing: 0.1em; }
        .value { font-size: 1.6em; font-weight: bold; color: #66fcf1; margin-top: 8px; }
        .menu {
            display: flex;
            flex-direction: column;
            gap: 16px;
            width: 100%;
            max-width: 600px;
        }
        button {
            background: rgba(11, 12, 16, 0.8);
            border: 1px solid #66fcf1;
            color: #66fcf1;
            padding: 16px 24px;
            font-size: 1.2em;
            font-family: 'Courier New', Courier, monospace;
            letter-spacing: 0.1em;
            cursor: pointer;
            transition: all 0.2s ease;
            text-transform: uppercase;
        }
        button:hover {
            background: #45a29e;
            color: #0b0c10;
        }
        button:active {
            transform: scale(0.98);
        }
    </style>
</head>
<body>
    <div class="ascii">
██╗     ███████╗██╗  ██╗     ██████╗ ███████╗
██║     ██╔════╝╚██╗██╔╝    ██╔═══██╗██╔════╝
██║     █████╗   ╚███╔╝     ██║   ██║███████╗
██║     ██╔══╝   ██╔██╗     ██║   ██║╚════██║
███████╗███████╗██╔╝ ██╗    ╚██████╔╝███████║
╚══════╝╚══════╝╚═╝  ╚═╝     ╚═════╝ ╚══════╝</div>
    <h1>KIOSK EDITION</h1>
    <h2>Hardware Telemetry &bull; OverlayFS Active</h2>
    <div class="grid">
        <div class="card"><div class="label">CPU Usage</div><div class="value" id="val-cpu">0%</div></div>
        <div class="card"><div class="label">RAM (Mem)</div><div class="value" id="val-ram">0M / 0M</div></div>
        <div class="card"><div class="label">Network I/O</div><div class="value" id="val-net">0 KB/s &#8595;<br>0 KB/s &#8593;</div></div>
        <div class="card"><div class="label">Uptime</div><div class="value" id="val-uptime">0:00:00</div></div>
    </div>
    <div class="menu">
        <button onclick="window.open('file:///opt/lexicon/help.html', '_self')">[F4] OPERATIONAL MANUAL</button>
        <div class="row">
            <button onclick="window.open('file:///opt/lexicon/lexos_telemetry.html', '_self')" style="border-color: #f2a900; color: #f2a900;">[F9] SYSTEM TELEMETRY</button>
            <button onclick="window.open('https://google.com', '_self')">[F2] NET TEST</button>
            <button onclick="window.open('file:///opt/lexicon/wasm_desktop/index.html', '_self')" >[F3] APP CARTRIDGE</button>
            <button class="danger" onclick="alert('Please press END on your physical keyboard to safely reboot the hardware.');">[END] REBOOT</button>
        </div>
    </div>

    <script>
        function updateTelemetry() {
            fetch('file:///tmp/telemetry.json', {cache: "no-store"})
                .then(res => res.json())
                .then(data => {
                    document.getElementById('val-cpu').innerText = data.cpu + '%';
                    document.getElementById('val-ram').innerText = data.ram;
                    document.getElementById('val-uptime').innerText = data.uptime;
                    document.getElementById('val-net').innerHTML = data.net_rx + ' &#8595;<br>' + data.net_tx + ' &#8593;';
                })
                .catch(err => console.log("Telemetry waiting..."));
        }
        setInterval(updateTelemetry, 1000);
    </script>
</body>
</html>
DASHBOARD_HTML

# ── Telemetry Cartridge HTML ──────────────────────────────────────────────
cat > "$CART_BUILD/opt/lexicon/lexos_telemetry.html" <<'TELEMETRY_HTML'
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>LexOS Telemetry Cartridge</title>
    <style>
        * { margin: 0; padding: 0; box-sizing: border-box; }
        body { background: #0b0c10; color: #66fcf1; font-family: 'Courier New', Courier, monospace; height: 100vh; overflow: hidden; display: flex; flex-direction: column; padding: 20px; }
        .header { display: flex; justify-content: space-between; border-bottom: 2px solid #45a29e; padding-bottom: 10px; margin-bottom: 20px; }
        .header h1 { font-size: 1.5em; letter-spacing: 2px; text-transform: uppercase; }
        .grid { display: grid; grid-template-columns: repeat(5, 1fr); gap: 15px; margin-bottom: 20px; }
        .card { background: rgba(31, 40, 51, 0.7); border: 1px solid #45a29e; padding: 15px; text-align: center; border-radius: 4px; box-shadow: inset 0 0 10px rgba(102, 252, 241, 0.05); }
        .card .label { font-size: 0.7em; color: #c5c6c7; text-transform: uppercase; margin-bottom: 10px; display: block; }
        .card .value { font-size: 1.2em; font-weight: bold; }
        .card .sub { font-size: 0.7em; color: #45a29e; margin-top: 5px; }
        .table-container { flex-grow: 1; background: rgba(31, 40, 51, 0.5); border: 1px solid #1f2833; overflow-y: auto; }
        table { width: 100%; border-collapse: collapse; font-size: 0.85em; }
        th, td { text-align: left; padding: 8px 12px; border-bottom: 1px solid #1f2833; }
        th { background: #1f2833; color: #c5c6c7; text-transform: uppercase; letter-spacing: 1px; position: sticky; top: 0; }
        tr:nth-child(even) { background: rgba(0, 0, 0, 0.2); }
        .footer { margin-top: 15px; text-align: right; font-size: 0.8em; color: #c5c6c7; }
        .warn { color: #f2a900; }
        .crit { color: #d9534f; }
    </style>
</head>
<body>
    <div class="header">
        <h1>[SYS.TELEMETRY] // LEXICON_OS</h1>
        <div id="uptime">UPTIME: 0:00:00</div>
    </div>
    
    <div class="grid">
        <div class="card"><span class="label">CPU USAGE</span><span class="value" id="val-cpu">0.0%</span><div class="sub" id="val-iowait">I/O Wait: 0.0%</div></div>
        <div class="card"><span class="label">RAM (Mem)</span><span class="value" id="val-ram">0M / 0M</span><div class="sub" id="val-ram-det">-</div></div>
        <div class="card"><span class="label">OverlayFS (RAM Disk)</span><span class="value" id="val-fs">0M / 0M</span><div class="sub" id="val-fs-pct">0.0%</div></div>
        <div class="card"><span class="label">NET RX (Down)</span><span class="value" id="val-rx">0 KB/s</span><div class="sub">Local IF</div></div>
        <div class="card"><span class="label">NET TX (Up)</span><span class="value" id="val-tx">0 KB/s</span><div class="sub">Local IF</div></div>
    </div>

    <div class="table-container">
        <table>
            <thead>
                <tr>
                    <th>PID</th>
                    <th>USER</th>
                    <th>CPU%</th>
                    <th>MEM%</th>
                    <th>COMMAND</th>
                </tr>
            </thead>
            <tbody id="proc-body">
            </tbody>
        </table>
    </div>

    <div class="footer">
        PRESS [F1] OR [ESC] TO RETURN TO DASHBOARD
    </div>

    <script>
        function updateTelemetry() {
            fetch('file:///tmp/telemetry.json', {cache: "no-store"})
                .then(res => res.json())
                .then(data => {
                    document.getElementById('val-cpu').innerText = data.cpu + '%';
                    let io_wait = parseFloat(data.iowait);
                    let io_el = document.getElementById('val-iowait');
                    io_el.innerText = 'I/O Wait: ' + data.iowait + '%';
                    if (io_wait > 5.0) io_el.className = 'sub warn';
                    if (io_wait > 15.0) io_el.className = 'sub crit';
                    else io_el.className = 'sub';

                    document.getElementById('val-ram').innerText = data.ram;
                    document.getElementById('val-ram-det').innerText = data.ram_detail;
                    
                    document.getElementById('val-fs').innerText = data.fs;
                    let fs_pct = parseFloat(data.fs_pct);
                    let fs_el = document.getElementById('val-fs-pct');
                    fs_el.innerText = data.fs_pct;
                    if (fs_pct > 80.0) fs_el.className = 'sub warn';
                    if (fs_pct > 95.0) fs_el.className = 'sub crit';
                    else fs_el.className = 'sub';

                    document.getElementById('val-rx').innerText = data.net_rx;
                    document.getElementById('val-tx').innerText = data.net_tx;
                    document.getElementById('uptime').innerText = 'UPTIME: ' + data.uptime;

                    let tbody = document.getElementById('proc-body');
                    tbody.innerHTML = '';
                    if (data.procs) {
                        data.procs.forEach(p => {
                            let tr = document.createElement('tr');
                            tr.innerHTML = `<td>${p.pid}</td><td>${p.user}</td><td>${p.cpu}</td><td>${p.mem}</td><td>${p.cmd}</td>`;
                            tbody.appendChild(tr);
                        });
                    }
                })
                .catch(err => console.log("Telemetry waiting..."));
        }
        setInterval(updateTelemetry, 1000);
        updateTelemetry();
    </script>
</body>
</html>
TELEMETRY_HTML
cat > "$CART_BUILD/opt/lexicon/help.html" <<'HELP_HTML'
<!DOCTYPE html>
<html>
<head>
    <meta charset="UTF-8">
    <title>LEX OS - Help</title>
    <style>
        body { background-color: #0b0c10; color: #66fcf1; font-family: 'Courier New', Courier, monospace; display: flex; justify-content: center; align-items: center; height: 100vh; margin: 0; overflow: hidden; user-select: none; }
        .container { width: 80%; max-width: 900px; background: rgba(31, 40, 51, 0.7); border: 2px solid #45a29e; padding: 40px; box-shadow: 0 0 20px rgba(102, 252, 241, 0.1); border-radius: 8px; }
        h1 { font-size: 2.5em; text-align: center; letter-spacing: 0.1em; margin-bottom: 30px; text-transform: uppercase; }
        h2 { font-size: 1.2em; color: #45a29e; margin-top: 30px; border-bottom: 1px solid #45a29e; padding-bottom: 5px; }
        .control-grid { display: grid; grid-template-columns: auto 1fr; gap: 15px 30px; margin-top: 20px; font-size: 1.1em; }
        .key { font-weight: bold; color: #fff; background: #1f2833; padding: 5px 15px; border-radius: 4px; border: 1px solid #66fcf1; text-align: center; }
        .desc { align-self: center; color: #c5c6c7; }
        .brand { text-align: center; margin-top: 40px; font-size: 0.9em; color: #45a29e; }
    </style>
</head>
<body>
    <div class="container">
        <h1>LEX OS &bull; Operational Manual</h1>
        <p style="text-align: center; color: #c5c6c7; font-size: 1.1em;">
            Welcome to the Sovereign Kiosk Environment. This system operates on an Immutable Bare-Metal architecture (OverlayFS) designed for maximum resilience, zero physical disk wear, and specifically tailored for Artificial Intelligence edge execution (Cartridges).
        </p>
        <h2>Physical Control Panel</h2>
        <div class="control-grid">
            <div class="key">~ (Tilde)</div><div class="desc"><b>ORQSH Console</b>: Drops down the Ring 3 terminal for sysadmin access.</div>
            <div class="key">F1 / ESC</div><div class="desc">Return to the main <b>Dashboard</b> screen.</div>
            <div class="key">F2</div><div class="desc"><b>Network Test</b>: Opens an external browser to validate DHCP injection and connectivity.</div>
            <div class="key">F3</div><div class="desc"><b>Active Cartridge</b>: Launches the viewer or main interface for the Kiosk payload.</div>
            <div class="key">F4</div><div class="desc"><b>Help</b>: Displays this informational screen.</div>
            <div class="key">F9</div><div class="desc"><b>System Telemetry</b>: Displays the advanced diagnostic panel and top processes.</div>
            <div class="key">END</div><div class="desc"><b>Hard Reboot</b>: Restarts the machine via Kernel SysRq.</div>
        </div>
        <div class="brand">Licensed under GPLv3 &bull; Designed by LEX OS &bull; Created by Tomás &bull; 2026</div>
    </div>
</body>
</html>
HELP_HTML

echo "[OK] Archivos HTML generados en P3."

# ── Configurar fuentes del sistema en chroot ──────────────────────────────
# Ubuntu jammy sources.list completo
chroot "$CART_BUILD" sh -c 'cat > /etc/apt/sources.list << EOF
deb http://archive.ubuntu.com/ubuntu/ jammy main restricted universe multiverse
deb http://archive.ubuntu.com/ubuntu/ jammy-updates main restricted universe multiverse
deb http://security.ubuntu.com/ubuntu/ jammy-security main restricted universe multiverse
EOF'

# ── Repositorio Google Chrome (método moderno: gpg --dearmor) ─────────────
echo "[8/8] Configurando repositorio Google Chrome..."
wget -qO /tmp/chrome_signing_key.pub https://dl.google.com/linux/linux_signing_key.pub
# Convertir a formato binario y copiar al keyring del chroot
gpg --dearmor < /tmp/chrome_signing_key.pub > "$CART_BUILD/usr/share/keyrings/google-chrome.gpg"
chroot "$CART_BUILD" sh -c 'echo "deb [arch=amd64 signed-by=/usr/share/keyrings/google-chrome.gpg] http://dl.google.com/linux/chrome/deb/ stable main" \
    > /etc/apt/sources.list.d/google-chrome.list'

# ── Instalar paquetes ─────────────────────────────────────────────────────
echo "[8/8] Actualizando índice apt en chroot..."
chroot "$CART_BUILD" apt-get update -qq

echo "[8/8] Instalando Xvfb, Openbox, Google Chrome..."
set +e
chroot "$CART_BUILD" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    xvfb x11vnc xterm \
    xorg xserver-xorg-video-fbdev xserver-xorg-input-libinput \
    python3-pip python3-xlib procps \
    openbox dbus-x11 \
    libglib2.0-bin libasound2 \
    libxtst6 libxi6 \
    isc-dhcp-client iwd \
    google-chrome-stable \
    2>&1 | grep -v "^Ign\|^Get\|^Fetched\|^Reading\|^Building\|^Hit" | tail -20
APT_RC=$?
set -e

if [ $APT_RC -ne 0 ]; then
    echo "[WARN] Algunos paquetes fallaron al instalar (rc=$APT_RC). Continuando..."
fi

# pip mss — opcional
chroot "$CART_BUILD" pip3 install --quiet mss 2>/dev/null || \
    echo "[WARN] pip3 install mss falló. El daemon capturará pero puede degradar."

# ── Scripts Principales de Kiosk ──────────────────────────────────────────

mkdir -p "$CART_BUILD/opt/lexicon"
cat > "$CART_BUILD/opt/lexicon/reboot.sh" <<'REBOOT_SH'
#!/bin/bash
echo "[CELDA] Iniciando Hard Reboot..." > /tmp/reboot.log
sync
echo 1 > /proc/sys/kernel/sysrq
echo b > /proc/sysrq-trigger
REBOOT_SH
chmod +x "$CART_BUILD/opt/lexicon/reboot.sh"

cat > "$CART_BUILD/opt/lexicon/start_efem_cell.sh" <<'CELL_SCRIPT'
#!/bin/bash
# Use a named pipe (FIFO) to log to both ttyS0 (console) AND efem_cell.log.
# We avoid process substitution exec > >(tee...) because /dev/fd is not
# available in the chroot devtmpfs environment.
mkdir -p /opt/lexicon
LOGFILE=/opt/lexicon/efem_cell.log
PIPE=/tmp/lex_logpipe
rm -f "$PIPE"
mkfifo "$PIPE"
# tee reads from the pipe and writes to both its own stdout (ttyS0) and the log
tee -a "$LOGFILE" < "$PIPE" &
# Redirect all script output into the pipe
exec > "$PIPE" 2>&1

export DISPLAY=:99
export PYTHONUNBUFFERED=1
export HOME=/root
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

EFEM_W=1200
EFEM_H=640

echo "[CELDA] === BOOT $(date) ==="
echo "[CELDA] Kiosk Cell iniciando bajo OverlayFS — Pendrive es INMUTABLE."
echo "[CELDA] PATH=$PATH"

export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/dbus/system_bus_socket

# --- HARDWARE EXPANSION INJECTION ---
echo "[CELDA] Escaneando e inyectando drivers de la Capa de Expansión..." > /tmp/hw_expansion.log
for m in $(cat /sys/bus/*/devices/*/modalias 2>/dev/null); do 
    /sbin/modprobe "$m" 2>>/tmp/hw_expansion.log || true
done
echo "[CELDA] Inyección de hardware finalizada." >> /tmp/hw_expansion.log
# ------------------------------------

# --- NETWORK INITIALIZATION ---
echo "[CELDA] Inicializando red física..." > /tmp/dhclient.log
rm -f /etc/resolv.conf # Eliminar symlink de systemd-resolved muerto
echo "nameserver 8.8.8.8" > /etc/resolv.conf # Fallback
mkdir -p /run/dhcp
ip link set lo up 2>>/tmp/dhclient.log || true

# Encontramos la placa Ethernet (eth0 o enp*s*)
ETH_IFACE=$(ls /sys/class/net | grep -E "^eth|^enp" | head -n 1)
if [ -n "$ETH_IFACE" ]; then
    echo "[CELDA] Placa Ethernet detectada: $ETH_IFACE. Levantando..." >> /tmp/dhclient.log
    ip link set "$ETH_IFACE" up 2>>/tmp/dhclient.log || true
    sleep 3 # Darle tiempo al firmware para cargar y al link a levantar
    echo "[CELDA] Solicitando IP por DHCP (Ethernet)..." >> /tmp/dhclient.log
    dhclient "$ETH_IFACE" -nw -v >> /tmp/dhclient.log 2>&1 || true
    echo "[CELDA] DHCP Ethernet ejecutado en background." >> /tmp/dhclient.log
else
    echo "[CELDA] WARN: No se detectó placa Ethernet." >> /tmp/dhclient.log
fi

# Soporte para Wi-Fi usando iwd (ligero, sin NetworkManager)
WLAN_IFACE=$(ls /sys/class/net | grep -E "^wl" | head -n 1)
if [ -n "$WLAN_IFACE" ]; then
    echo "[CELDA] Placa Wi-Fi detectada: $WLAN_IFACE. Lanzando iwd..." >> /tmp/dhclient.log
    mkdir -p /var/lib/iwd
    # Lanzar el demonio iwd en background
    /usr/libexec/iwd &
    sleep 2
    ip link set "$WLAN_IFACE" up 2>>/tmp/dhclient.log || true
    echo "[CELDA] Solicitando IP por DHCP (Wi-Fi)..." >> /tmp/dhclient.log
    dhclient "$WLAN_IFACE" -nw -v >> /tmp/dhclient.log 2>&1 || true
    echo "[CELDA] DHCP Wi-Fi ejecutado en background." >> /tmp/dhclient.log
else
    echo "[CELDA] WARN: No se detectó placa Wi-Fi." >> /tmp/dhclient.log
fi
# ------------------------------

# Generar machine-id válido si no existe (evita errores de Chrome)
if [ ! -s /etc/machine-id ]; then
    cat /proc/sys/kernel/random/uuid | tr -d '-' > /etc/machine-id
    echo "[CELDA] machine-id generado: $(cat /etc/machine-id)"
fi

# Crear /dev/fd → /proc/self/fd para que el wrapper de google-chrome-stable
# pueda usar process substitution en sus líneas 26-27. Sin esto, Chrome
# arranca en estado degenerado y renderiza pantalla blanca.
if [ ! -e /dev/fd ]; then
    ln -sf /proc/self/fd /dev/fd
    echo "[CELDA] /dev/fd symlink creado → /proc/self/fd"
fi

# Limpiar procesos y locks de boots anteriores
killall -9 Xvfb python3 openbox google-chrome 2>/dev/null || true
rm -rf /tmp/.X99-lock /tmp/.X11-unix/X99

echo "[CELDA] Arrancando udevd para soporte de Mouse y Teclado (libinput)..."
/lib/systemd/systemd-udevd --daemon || echo "[WARN] udevd no pudo arrancar"
udevadm trigger --type=subsystems --action=add
udevadm trigger --type=devices --action=add
udevadm settle --timeout=3 || true

echo "[CELDA] Arrancando servidor X..."
# Auto-detectar: hardware real (/dev/fb0) vs QEMU (solo Xvfb)
if [ -e /dev/fb0 ] || [ -e /dev/dri/card0 ]; then
    echo "[CELDA] GPU/framebuffer detectado — usando Xorg real (display físico)"
    # Xorg en VT7
    Xorg :99 vt7 -nolisten tcp 2>/dev/null &
else
    echo "[CELDA] Sin GPU — usando Xvfb (modo QEMU/VM)"
    Xvfb :99 -screen 0 ${EFEM_W}x${EFEM_H}x24 -fbdir /dev/shm -ac \
        +extension GLX +extension RANDR +extension XTEST \
        +render -dpi 96 &
fi
X_PID=$!
sleep 1.5

if ! kill -0 $X_PID 2>/dev/null; then
    echo "[CELDA] ERROR: Servidor X falló al arrancar."
    exit 1
fi
echo "[CELDA] Servidor X OK (PID=$X_PID)"

# Servidor VNC sin contraseña en puerto 5900 para debug
# El test_kiosk_image.sh ya hace hostfwd tcp::5900-:5900
x11vnc -display :99 -nopw -forever -bg -quiet -o /tmp/x11vnc.log
sleep 1  # Esperar que x11vnc esté listo para aceptar conexiones RFB
echo "[CELDA] x11vnc listo — conectate con: vncviewer localhost:5900"

mkdir -p /run/dbus
dbus-daemon --system --fork 2>/dev/null || true
sleep 0.5

echo "[CELDA] Iniciando Demonio de Telemetría..."
python3 /opt/lexicon/telemetry_daemon.py &

openbox &
sleep 0.5

# Verificar que el HTML existe antes de lanzar Chrome
if [ -f /opt/lexicon/lexos_dashboard.html ]; then
    echo "[CELDA] Dashboard HTML encontrado OK ($(wc -c < /opt/lexicon/lexos_dashboard.html) bytes)"
else
    echo "[CELDA] ERROR: /opt/lexicon/lexos_dashboard.html NO ENCONTRADO"
fi

# Doble protección:
#   1. OverlayFS (a nivel kernel): P3 físico es read-only
#   2. Flags de RAM (a nivel proceso): Chrome no puede escribir al disco
# NOTA: --incognito removido — bloquea file:// URLs en Chrome moderno en kiosk mode
echo "[CELDA] Iniciando Chromium Kiosk (caché en RAM — pendrive PROTEGIDO)..."
google-chrome-stable \
    --kiosk \
    --start-fullscreen \
    --no-sandbox \
    --no-first-run \
    --disable-setuid-sandbox \
    --disable-dev-shm-usage \
    --disable-gpu \
    --disable-software-rasterizer \
    --password-store=basic \
    --allow-file-access-from-files \
    --user-data-dir=/tmp/chrome_session \
    --disk-cache-dir=/dev/shm/chrome_cache \
    --disk-cache-size=67108864 \
    "file:///opt/lexicon/lexos_dashboard.html" &

# ─────────────────────────────────────────────────────────────────────────────
# [DEPLOYMENT CONFIGURATION]
# To deploy LexOS pointing directly to your cloud infrastructure, change the 
# URL in the --app flag above from "file:///opt/lexicon/lexos_dashboard.html" 
# to your web app. Example: --app="https://my-orchestrator.com/dashboard"
# ─────────────────────────────────────────────────────────────────────────────
CHROME_PID=$!
echo "[CELDA] Chrome PID=$CHROME_PID"
# Verificar que Chrome sigue vivo después de 10 segundos
( sleep 10 && if kill -0 $CHROME_PID 2>/dev/null; then echo "[CELDA] Chrome OK (vivo)"; else echo "[CELDA] WARN: Chrome murió"; fi ) &

echo "[CELDA] Arrancando Efemerides Host Daemon..."
exec python3 /opt/lexicon/efemerides_host_daemon.py ${EFEM_W} ${EFEM_H}
CELL_SCRIPT
chmod +x "$CART_BUILD/opt/lexicon/start_efem_cell.sh"

echo "[OK] start_efem_cell.sh instalado en la celda."

# ── Limpieza final ────────────────────────────────────────────────────────
# Limpiar caches de apt para reducir tamaño de imagen
chroot "$CART_BUILD" apt-get clean 2>/dev/null || true
rm -f "$CART_BUILD/etc/resolv.conf"  # No queremos DNS del host en la imagen final

fi

if [ "$BUILD_BASE" = true ]; then
echo "[8/8] Empaquetando efemerides.sqfs (compresión XZ)..."
rm -f "$OUTPUT_DIR/efemerides.sqfs"
mksquashfs "$CART_BUILD" "$OUTPUT_DIR/efemerides.sqfs" -comp xz -b 1M -noappend

fi

if [ "$BUILD_DRIVERS" = true ]; then
echo "[8/8] Generando Cartucho de Expansión de Hardware (expansion-drivers.sqfs)..."
rm -f "$OUTPUT_DIR/expansion-drivers.sqfs"
DRV_BUILD="$OUTPUT_DIR/kiosk_drivers_build"
rm -rf "$DRV_BUILD"
# OverlayFS will replace a symlink with a directory if the upper layer has a directory.
# Since efemerides.sqfs (Ubuntu) uses usrmerge (/lib -> /usr/lib), we MUST place these in usr/lib
# Otherwise, /lib becomes a real directory and we lose access to ALL libraries (libc, etc) in /usr/lib!
mkdir -p "$DRV_BUILD/usr/lib/modules/$KERNEL_VER"
mkdir -p "$DRV_BUILD/usr/lib/firmware"
echo "  -> Copiando TODOS los módulos del kernel ($KERNEL_VER)..."
cp -a "/lib/modules/$KERNEL_VER/." "$DRV_BUILD/usr/lib/modules/$KERNEL_VER/"
echo "  -> Copiando TODOS los firmwares..."
cp -a "/lib/firmware/." "$DRV_BUILD/usr/lib/firmware/"
echo "  -> Empaquetando expansion-drivers.sqfs (puede tardar unos minutos)..."
mksquashfs "$DRV_BUILD" "$OUTPUT_DIR/expansion-drivers.sqfs" -comp xz -b 1M -noappend
rm -rf "$DRV_BUILD"
echo "[OK] Cartucho de expansión de hardware generado."
fi

if [ -d "$KIOSK_DIR/builder/wasm_desktop_cartridge" ]; then
    echo "[8/8] Empaquetando Cartucho WASM Desktop (wasm_desktop.sqfs)..."
    rm -f "$OUTPUT_DIR/wasm_desktop.sqfs"
    mksquashfs "$KIOSK_DIR/builder/wasm_desktop_cartridge" "$OUTPUT_DIR/wasm_desktop.sqfs" -comp zstd -noappend
fi

if [ "$BUILD_IMAGE" = true ]; then
echo "[8/8] Copiando Cartuchos a Cartridge Storage (P3)..."
mkdir -p "$MNT_CELL"
mount "${LOOP_DEV}p3" "$MNT_CELL"

if [ ! -f "$OUTPUT_DIR/efemerides.sqfs" ] || [ ! -s "$OUTPUT_DIR/efemerides.sqfs" ]; then
    echo "[ERROR] efemerides.sqfs no existe o está vacío en $OUTPUT_DIR. Abortando copia."
    exit 1
fi

cp "$OUTPUT_DIR/efemerides.sqfs" "$MNT_CELL/efemerides.sqfs"
if [ -f "$OUTPUT_DIR/expansion-drivers.sqfs" ]; then
    cp "$OUTPUT_DIR/expansion-drivers.sqfs" "$MNT_CELL/expansion-drivers.sqfs"
fi
if [ -f "$OUTPUT_DIR/wasm_desktop.sqfs" ]; then
    if [ "$IS_RELEASE" = true ]; then
        echo "  -> Saltando wasm_desktop.sqfs (--release activado)"
    else
        cp "$OUTPUT_DIR/wasm_desktop.sqfs" "$MNT_CELL/wasm_desktop.sqfs"
    fi
fi


# Unmount everything before checking filesystems
sync
umount "$MNT_ESP" 2>/dev/null || true
umount "$MNT_SOV" 2>/dev/null || true
umount "$MNT_CELL" 2>/dev/null || true

# Validate filesystems integrity before releasing the image
echo "[8/8] Validando integridad del filesystem P2 (Sovereign Root)..."
if e2fsck -fn "${LOOP_DEV}p2" 2>&1 | tail -5; then
    echo "[OK] P2 filesystem OK."
else
    echo "[ERROR] P2 tiene errores de filesystem — la imagen está corrupta."
    losetup -d "${LOOP_DEV}"
    exit 1
fi

echo "[8/8] Validando integridad del filesystem P3 (Cartridge Storage)..."
if e2fsck -fn "${LOOP_DEV}p3" 2>&1 | tail -5; then
    echo "[OK] P3 filesystem OK."
else
    echo "[ERROR] P3 tiene errores de filesystem — el boot va a fallar."
    echo "        Intenta reconstruir. Si persiste, verificá espacio en disco y RAM."
    losetup -d "${LOOP_DEV}"
    exit 1
fi
# Marcar LOOP_DEV como vacío para que el trap no intente liberarlo dos veces
_LD="$LOOP_DEV"
LOOP_DEV=""
losetup -d "$_LD"

echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "║       SOVEREIGN KIOSK OS — IMAGEN CREADA CON ÉXITO ✓        ║"
echo "╚══════════════════════════════════════════════════════════════╝"
echo ""
echo "  Archivo : $IMG_NAME"
echo ""
echo "  Flashear en pendrive:"
echo "    sudo dd if=$IMG_NAME of=/dev/sdX bs=4M status=progress && sync"
echo ""
echo "  Probar en QEMU:"
echo "    sudo bash $KIOSK_DIR/builder/test_kiosk_image.sh"
echo ""

fi
