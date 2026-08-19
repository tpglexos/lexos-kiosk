#!/bin/bash
set -e

echo "=== SOVEREIGN KIOSK OS: SAFE QEMU TEST SUITE ==="

if [ "$EUID" -ne 0 ]; then
    echo "ERROR: Por favor ejecuta este script con sudo (requerido para montar imágenes virtuales)."
    exit 1
fi

REPO_DIR="/home/tom/orq_GPU/lexos-kiosk"
KINGSTON_DEV="/dev/nvme0n1"
QEMU_DST="$REPO_DIR/kiosk_test_safemode.qcow2"
NBD_DEV="/dev/nbd0"
PART_DEV="${NBD_DEV}p4"

# 0. Limpiar montajes huérfanos de ejecuciones anteriores
echo "[0] Limpiando recursos estancados..."
killall -9 qemu-system-x86_64 2>/dev/null || true
umount -f /mnt/kiosk_cell_mount 2>/dev/null || true
qemu-nbd -d "$NBD_DEV" 2>/dev/null || true
rm -f "$QEMU_DST"

# 1. Empaquetar Initramfs Minimalista
echo "[1] Construyendo Kernel/Initramfs ligero..."
bash "$REPO_DIR/builder/kiosk_initramfs_builder.sh"

# 2. Preparar el Disco Virtual Seguro (Overlay de Kingston)
echo "[2] Creando Overlay virtual apuntando a Kingston (Lectura)..."
# Esto crea un disco virtual que redirige las lecturas al Kingston, pero TODAS
# las escrituras se guardan solo en el archivo .qcow2, protegiendo tu disco real.
qemu-img create -f qcow2 -b "$KINGSTON_DEV" -F raw "$QEMU_DST"

# 3. Montar NBD
echo "[3] Montando overlay virtual en $NBD_DEV..."
modprobe nbd max_part=8
qemu-nbd -d "$NBD_DEV" 2>/dev/null || true
qemu-nbd -c "$NBD_DEV" "$QEMU_DST"
sleep 2 # Dar tiempo al kernel a leer la tabla de particiones

# 4. Aprovisionar Celda Ubuntu
if [ ! -b "$PART_DEV" ]; then
    echo "ERROR: No se detectó la partición $PART_DEV en la imagen."
    qemu-nbd -d "$NBD_DEV"
    exit 1
fi

echo "[4] Aprovisionando Kiosk Cell en $PART_DEV..."
bash "$REPO_DIR/cell_provisioning/deploy_kiosk_cell.sh" "$PART_DEV"

# 4.5 Limpiar P5 (Simular Kiosk Limpio)
echo "[4.5] Eliminando IA y Bunker del disco persistente virtual..."
MNT_P5="/mnt/kiosk_p5_mount"
mkdir -p "$MNT_P5"
mount "${NBD_DEV}p5" "$MNT_P5" || true
rm -f "$MNT_P5/bin/lex_slm_server.elf"
rm -f "$MNT_P5/bin/bunker_daemon.elf"
umount -f "$MNT_P5" || true

# 5. Desmontar Seguro
echo "[5] Desmontando imagen..."
sync
qemu-nbd -d "$NBD_DEV"
sleep 1

# 6. Lanzar QEMU
echo "[6] Lanzando QEMU en modo Consola (Ctrl+A y luego X para salir)..."
KERNEL_PATH="/home/tom/orq_GPU/orq_system/core/m21/qemu_disk/vmlinuz"
INITRAMFS_PATH="/home/tom/orq_GPU/orq_system/core/m21/qemu_disk/lexicon_initramfs_rust.cpio.gz"

qemu-system-x86_64 \
    -machine q35 \
    -cpu qemu64 \
    -m 4096M \
    -drive file="$QEMU_DST",format=qcow2,if=none,id=nvme0 \
    -device nvme,drive=nvme0,serial=deadbeef \
    -kernel "$KERNEL_PATH" \
    -initrd "$INITRAMFS_PATH" \
    -append "root=/dev/nvme0n1p5 console=ttyS0 quiet" \
    -vga std \
    -display vnc=:1 \
    -device virtio-tablet-pci \
    -no-reboot

# 7. Extraer Logs Automáticamente
echo "[7] Extrayendo logs de diagnóstico al Host..."
qemu-nbd -d "$NBD_DEV" 2>/dev/null || true
qemu-nbd -c "$NBD_DEV" "$QEMU_DST"
sleep 2

mkdir -p /mnt/kiosk_p4_extract
mount "$PART_DEV" /mnt/kiosk_p4_extract || true

if [ -f /mnt/kiosk_p4_extract/opt/lexicon/efem_cell.log ]; then
    cp /mnt/kiosk_p4_extract/opt/lexicon/efem_cell.log "$REPO_DIR/efem_cell_latest.log"
    echo "[OK] Log extraído a: $REPO_DIR/efem_cell_latest.log"
    
    echo "--- ÚLTIMOS ERRORES ANTES DE LOS FRAMES ---"
    grep -v "Frame" "$REPO_DIR/efem_cell_latest.log" | tail -n 20
    echo "-------------------------------------------"
else
    echo "[WARN] No se encontró efem_cell.log en la imagen."
fi

umount /mnt/kiosk_p4_extract 2>/dev/null || true
qemu-nbd -d "$NBD_DEV" 2>/dev/null || true
echo "=== TEST FINALIZADO ==="

