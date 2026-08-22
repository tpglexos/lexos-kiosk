#!/bin/bash
# builder/test_kiosk_image.sh
# Prueba la imagen kiosk_os_installer.img en QEMU.
# Usa una capa qcow2 sobre la imagen base — la imagen original NUNCA se modifica.
# Los logs quedan en el overlay, que se extrae automáticamente al cierre.

set -euo pipefail

KIOSK_DIR="$(cd "$(dirname "$0")/.." && pwd)"
IMG="$KIOSK_DIR/build/lexos_kiosk_edition.img"
OVERLAY="$KIOSK_DIR/build/kiosk_test_overlay.qcow2"
LOG_EXTRACT_DIR="$KIOSK_DIR/build/last_test_logs"
LOG_MNT="/mnt/kiosk_test_log_mnt"

if [ ! -f "$IMG" ]; then
    echo "ERROR: Imagen no encontrada: $IMG"
    echo "Primero ejecuta: sudo bash $KIOSK_DIR/builder/build_usb_image.sh"
    exit 1
fi

echo "=== TEST QEMU: Sovereign Kiosk OS ==="
echo "Imagen base  : $IMG ($(du -h "$IMG" | cut -f1))"
echo "Overlay      : $OVERLAY"
echo ""

# Crear overlay limpio — el QEMU escribe aqui, la imagen base queda intacta
rm -f "$OVERLAY"
qemu-img create -f qcow2 -b "$IMG" -F raw "$OVERLAY"

echo "[QEMU] Configuración:"
echo "  RAM   : 3072 MB (Chrome necesita ~1GB mínimo)"
echo "  CPUs  : 2"
echo "  KVM   : activo"
echo "  Red   : SLIRP (NAT user-mode)"
echo ""
echo "[QEMU] CONTROLES:"
echo "  Ctrl+A, X  → Salir de QEMU"
echo "  Ctrl+A, C  → Monitor QEMU (para debug)"
echo ""
# Detectar si KVM está disponible
if [ -w /dev/kvm ] 2>/dev/null || [ -r /dev/kvm ] 2>/dev/null; then
    KVM_FLAGS="-enable-kvm -machine type=q35,accel=kvm -cpu host"
    echo "[QEMU] KVM: ACTIVO (aceleración hardware)"
else
    KVM_FLAGS="-machine type=q35 -cpu qemu64"
    echo "[QEMU] KVM: NO DISPONIBLE — usando TCG (emulación software, más lento)"
fi
echo ""

# Lanzar QEMU
# -serial mon:stdio  → La consola serie aparece en tu terminal y acepta Ctrl+A
# -no-reboot         → Al apagarse la VM, el proceso QEMU termina (no reinicia)
OVMF_PATH="/usr/share/ovmf/OVMF.fd"
if [ ! -f "$OVMF_PATH" ]; then
    OVMF_PATH="/usr/share/qemu/OVMF.fd"
fi
echo "[QEMU] UEFI firmware: $OVMF_PATH"
echo "[QEMU] Arrancando..."
echo "==========================================="

# Lanzar QEMU con firmware UEFI (necesario para systemd-boot)
# -bios $OVMF_PATH  → Sustituye SeaBIOS por OVMF (UEFI)
qemu-system-x86_64 \
    -m 3072 \
    -smp 2 \
    $KVM_FLAGS \
    -bios "$OVMF_PATH" \
    -drive file="$OVERLAY",format=qcow2,if=virtio,index=0 \
    -vga std -display vnc=:1 \
    -serial mon:stdio \
    -netdev user,id=n0,hostfwd=tcp::18080-:80,hostfwd=tcp::5910-:5900 \
    -device virtio-net-pci,netdev=n0 \
    -device virtio-tablet-pci \
    -no-reboot \
    2>&1 || true

echo ""
echo "==========================================="
echo "=== QEMU TERMINADO ==="
echo ""

# ── Extraer logs del overlay (qcow2 → nbd → mount) ────────────────────────
# NOTA: El efem_cell.log se escribe en el OverlayFS (RAM dentro de la VM),
# que el QEMU escribe en el overlay qcow2. Por eso lo extraemos del overlay,
# no de la imagen base.
if [ "$EUID" -ne 0 ]; then
    echo "[INFO] Para extraer logs automáticamente, ejecutar con sudo."
    echo "       sudo bash $KIOSK_DIR/builder/test_kiosk_image.sh"
    exit 0
fi

echo "Extrayendo logs del overlay qcow2..."

# Verificar que nbd esté disponible
if ! lsmod | grep -q "nbd"; then
    modprobe nbd max_part=8 2>/dev/null || true
fi

NBD_DEV="/dev/nbd1"
mkdir -p "$LOG_MNT" "$LOG_EXTRACT_DIR"

# Conectar overlay qcow2 via NBD
qemu-nbd -c "$NBD_DEV" "$OVERLAY" 2>/dev/null
sleep 1

# El OverlayFS en la VM vive en la capa upper de tmpfs — se pierde al apagar.
# Lo que SÍ persiste en el overlay qcow2 son los cambios a P3 físico que
# el OverlayFS escribió al apagarse (si el kiosk hace sync/umount al salir).
# En modo kiosk sin apagado limpio, P3 base tiene el log vacío.
# P2 (Sovereign Root) puede tener boot logs del PID1.

# Intentar montar P2 (logs de kiosk_pid1)
if mount "${NBD_DEV}p2" "$LOG_MNT" -o ro 2>/dev/null; then
    echo ""
    echo "=== LOGS SOVEREIGN ROOT (P2 — kiosk_pid1) ==="
    cat "$LOG_MNT/kiosk_boot.log" 2>/dev/null || echo "(kiosk_boot.log no encontrado en P2)"
    cp "$LOG_MNT/kiosk_boot.log" "$LOG_EXTRACT_DIR/kiosk_boot.log" 2>/dev/null || true
    umount "$LOG_MNT"
fi

# Intentar montar P3 (logs de efem_cell — solo si hubo apagado limpio)
if mount "${NBD_DEV}p3" "$LOG_MNT" -o ro 2>/dev/null; then
    echo ""
    echo "=== LOGS KIOSK CELL (P3) ==="
    cat "$LOG_MNT/opt/lexicon/efem_cell.log" 2>/dev/null || echo "(efem_cell.log no encontrado — el OverlayFS vivía en RAM)"
    cp "$LOG_MNT/opt/lexicon/efem_cell.log" "$LOG_EXTRACT_DIR/efem_cell.log" 2>/dev/null || true
    umount "$LOG_MNT"
fi

qemu-nbd -d "$NBD_DEV" 2>/dev/null || true
echo ""
echo "Logs guardados en: $LOG_EXTRACT_DIR/"
