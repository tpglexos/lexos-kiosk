#!/bin/bash
set -e

echo "=== Inyectando Fix de Udev (Mouse/Teclado) en P3 ==="

USB_DEV="/dev/sdc"
MNT_CELL="/mnt/kiosk_cell_update"

sudo mkdir -p "$MNT_CELL"
sudo mount "${USB_DEV}3" "$MNT_CELL"

SCRIPT_PATH="$MNT_CELL/opt/lexicon/start_efem_cell.sh"

if grep -q "systemd-udevd" "$SCRIPT_PATH"; then
    echo "[OK] udevd ya estaba inyectado en start_efem_cell.sh."
else
    # Inyectar el arranque de udevd justo antes de arrancar Xorg
    sudo sed -i '/echo "\[CELDA\] Arrancando servidor X..."/i \
echo "[CELDA] Arrancando udevd para soporte de Mouse y Teclado (libinput)..."\
/lib/systemd/systemd-udevd --daemon || echo "[WARN] udevd no pudo arrancar"\
udevadm trigger --type=subsystems --action=add\
udevadm trigger --type=devices --action=add\
udevadm settle --timeout=3 || true\
' "$SCRIPT_PATH"
    echo "[OK] udevd inyectado correctamente en start_efem_cell.sh."
fi

sync
sudo umount "$MNT_CELL"

echo "=== ¡LISTO! Reiniciá y probá el mouse. ==="
