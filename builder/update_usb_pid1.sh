#!/bin/bash
set -e

echo "=== Actualizando PID1 (Hardware Polling) en el Pendrive ==="

KIOSK_DIR="/home/tom/orq_GPU/lexos-kiosk"
MNT_EFI="/mnt/efi"
USB_DEV="/dev/sdc1"

# 1. Compilar PID1
echo "[1/4] Compilando kiosk_pid1 en Rust..."
cd "$KIOSK_DIR/pid1"
export CC_x86_64_unknown_linux_musl=musl-gcc
export CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER=musl-gcc
sudo -u tom env PATH="/home/tom/.cargo/bin:$PATH" /home/tom/.cargo/bin/cargo build --release --target x86_64-unknown-linux-musl
KIOSK_PID1_BIN="$KIOSK_DIR/pid1/target/x86_64-unknown-linux-musl/release/kiosk_pid1"

# 2. Montar pendrive
echo "[2/4] Montando EFI de Kingston..."
sudo mkdir -p "$MNT_EFI"
sudo mount "$USB_DEV" "$MNT_EFI" || { echo "Error montando $USB_DEV"; exit 1; }

# 3. Desempaquetar, inyectar y volver a empaquetar
echo "[3/4] Inyectando PID1 en el initramfs del pendrive..."
WORK_DIR="/tmp/kiosk_initramfs_update"
rm -rf "$WORK_DIR"
mkdir -p "$WORK_DIR"
cd "$WORK_DIR"

# Extraer initramfs actual
zcat "$MNT_EFI/initramfs-kiosk.img" | cpio -idm --quiet 2>/dev/null || true

# Reemplazar el init
cp "$KIOSK_PID1_BIN" ./init
chmod +x ./init

# Volver a comprimir y pisar el del pendrive
find . -print0 | cpio --null -H newc -o --quiet | gzip -9 > "$MNT_EFI/initramfs-kiosk.img"

# 4. Desmontar
echo "[4/4] Limpiando y desmontando..."
sync
sudo umount "$MNT_EFI"
rm -rf "$WORK_DIR"

echo "=== ¡LISTO! Saca el pendrive y probá en la ASUS ==="
