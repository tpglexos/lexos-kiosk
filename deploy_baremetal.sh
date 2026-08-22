#!/bin/bash
# deploy_baremetal.sh
# 
# Utilidad para desplegar rápidamente los artefactos recién compilados
# a las particiones físicas de NVMe para pruebas baremetal.

set -e

if [ "$EUID" -ne 0 ]; then
  echo "Por favor, corré este script como root (sudo)."
  exit 1
fi

echo "==========================================="
echo "   LEXOS BAREMETAL DEPLOYMENT SCRIPT"
echo "==========================================="

# Montar Partición de Arranque (p2 o p1 según donde viva tu initramfs)
# Ajustá este device si es distinto.
BOOT_PART="/dev/nvme0n1p2"
echo "[1/4] Montando partición de BOOT ($BOOT_PART)..."
mkdir -p /mnt/lexos_boot
mountpoint -q /mnt/lexos_boot || mount $BOOT_PART /mnt/lexos_boot

echo "[2/4] Copiando kernel e initramfs..."
cp build/kiosk_initramfs.cpio.gz /mnt/lexos_boot/initramfs-kiosk.img
cp build/vmlinuz-kiosk /mnt/lexos_boot/
sync
umount /mnt/lexos_boot
echo "  -> Boot actualizado."

# Montar Partición de Cartuchos (p7)
CART_PART="/dev/nvme0n1p7"
echo "[3/4] Montando partición de CARTUCHOS ($CART_PART)..."
mkdir -p /mnt/lexos_carts
mountpoint -q /mnt/lexos_carts || mount $CART_PART /mnt/lexos_carts

echo "[4/4] Copiando cartuchos .sqfs (incluyendo wasm_desktop)..."
cp build/*.sqfs /mnt/lexos_carts/
sync
umount /mnt/lexos_carts
echo "  -> Cartuchos actualizados."

echo "==========================================="
echo "  DEPLOYMENT COMPLETADO. LISTO PARA REBOOT."
echo "==========================================="
