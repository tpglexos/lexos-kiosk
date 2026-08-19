#!/bin/bash
set -e

echo "=== Actualizando Initramfs (Input Fix) en el Pendrive ==="

KIOSK_DIR="/home/tom/orq_GPU/lexos-kiosk"
USB_DEV="/dev/sdc"
MNT_ESP="/mnt/efi"
MNT_CELL="/mnt/kiosk_cell_update"

# 1. Compilar PID1 (con el Two-Pass Probe)
echo "[1/4] Compilando kiosk_pid1 en Rust (Two-Pass Probe)..."
cd "$KIOSK_DIR/pid1"
export CC_x86_64_unknown_linux_musl=musl-gcc
export CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER=musl-gcc
sudo -u tom env PATH="/home/tom/.cargo/bin:$PATH" /home/tom/.cargo/bin/cargo build --release --target x86_64-unknown-linux-musl
KIOSK_PID1_BIN="$KIOSK_DIR/pid1/target/x86_64-unknown-linux-musl/release/kiosk_pid1"

# 2. Reconstruir el Initramfs
echo "[2/4] Reconstruyendo Initramfs esquelético con mdev, i2c y pinctrl..."
INITRAMFS_WORK=$(mktemp -d /tmp/kiosk_initramfs_update_XXXXXX)
INITRAMFS_OUT="/tmp/initramfs-kiosk.img"
KERNEL_VER=$(uname -r)

# Crear directorios base del sistema
mkdir -p "$INITRAMFS_WORK"/{proc,sys,dev,run,tmp,mnt,bin,sbin,usr/bin,usr/sbin,lib,etc}
mkdir -p "$INITRAMFS_WORK/mnt/sovereign"
mkdir -p "$INITRAMFS_WORK/mnt/kiosk_lower"
mkdir -p "$INITRAMFS_WORK/mnt/kiosk_ram"
mkdir -p "$INITRAMFS_WORK/mnt/kiosk_cell"

# Traer BusyBox (para mdev)
cp /usr/bin/busybox "$INITRAMFS_WORK/bin/busybox"
for cmd in sh cat echo mount umount ls sleep mdev modprobe insmod depmod chmod grep cpio gzip zcat killall; do
    ln -s /bin/busybox "$INITRAMFS_WORK/bin/$cmd"
done
ln -s /bin/busybox "$INITRAMFS_WORK/sbin/mdev"
ln -s /bin/busybox "$INITRAMFS_WORK/sbin/modprobe"
ln -s /bin/busybox "$INITRAMFS_WORK/sbin/insmod"

# Inyectar el PID1 en el root del initramfs como "init"
cp "$KIOSK_PID1_BIN" "$INITRAMFS_WORK/init"
chmod +x "$INITRAMFS_WORK/init"

# Copiar bibliotecas de C
mkdir -p "$INITRAMFS_WORK/lib/x86_64-linux-gnu"
cp /lib/x86_64-linux-gnu/libc.so.6 "$INITRAMFS_WORK/lib/x86_64-linux-gnu/"
cp /lib/x86_64-linux-gnu/libm.so.6 "$INITRAMFS_WORK/lib/x86_64-linux-gnu/"
mkdir -p "$INITRAMFS_WORK/lib64"
cp /lib64/ld-linux-x86-64.so.2 "$INITRAMFS_WORK/lib64/"

# Módulos del kernel (incluyendo la corrección: i2c pinctrl mfd)
for drv in nvme input hid usb video virtio block net fs/overlay i2c pinctrl mfd; do
    if [ -d "/lib/modules/$KERNEL_VER/kernel/drivers/$drv" ]; then
        mkdir -p "$INITRAMFS_WORK/lib/modules/$KERNEL_VER/kernel/drivers/$drv"
        cp -r "/lib/modules/$KERNEL_VER/kernel/drivers/$drv/." \
              "$INITRAMFS_WORK/lib/modules/$KERNEL_VER/kernel/drivers/$drv/"
    fi
done

OVERLAY_KO=$(find "/lib/modules/$KERNEL_VER" -name "overlay.ko*" 2>/dev/null | head -1)
if [ -n "$OVERLAY_KO" ]; then
    OVERLAY_DEST="$INITRAMFS_WORK/lib/modules/$KERNEL_VER/kernel/fs/overlay"
    mkdir -p "$OVERLAY_DEST"
    cp "$OVERLAY_KO" "$OVERLAY_DEST/"
fi

# Descomprimir módulos ZSTD
find "$INITRAMFS_WORK/lib/modules/$KERNEL_VER" -name "*.ko.zst" -exec zstd -d --rm {} \; 2>/dev/null || true

# Regenerar modules.dep para mdev/modprobe
depmod -a -b "$INITRAMFS_WORK" "$KERNEL_VER" 2>/dev/null || true

# Configurar mdev
mkdir -p "$INITRAMFS_WORK/etc"
cat > "$INITRAMFS_WORK/etc/mdev.conf" <<'EOF'
$MODALIAS=.* 0:0 660 @/sbin/modprobe "$MODALIAS"
EOF

# Empaquetar
cd "$INITRAMFS_WORK"
find . -print0 | cpio --null -H newc -o --quiet | gzip -9 > "$INITRAMFS_OUT"
cd - > /dev/null

# 3. Montar e inyectar
echo "[3/4] Inyectando Initramfs en P1 y arreglando Cursor en P3..."

# Inyectar Initramfs en P1
sudo mkdir -p "$MNT_ESP"
sudo mount "${USB_DEV}1" "$MNT_ESP"
sudo cp "$INITRAMFS_OUT" "$MNT_ESP/initramfs-kiosk.img"
sync
sudo umount "$MNT_ESP"

# Remover -nocursor en P3
sudo mkdir -p "$MNT_CELL"
sudo mount "${USB_DEV}3" "$MNT_CELL"
# Hacemos un sed para remover "-nocursor" del script de arranque de Xorg
sudo sed -i 's/-nocursor //g' "$MNT_CELL/opt/lexicon/start_efem_cell.sh"
sync
sudo umount "$MNT_CELL"

# 4. Limpieza
echo "[4/4] Limpiando temporales..."
rm -rf "$INITRAMFS_WORK" "$INITRAMFS_OUT"

echo "=== ¡LISTO! Initramfs y Cursor arreglados. Reiniciá en el pendrive para probar. ==="
