#!/bin/bash
set -e
echo "=== Forzando Inputs en Xorg (Bypass de udev) ==="
sudo mkdir -p /mnt/kiosk_cell_update
sudo mount /dev/sdc3 /mnt/kiosk_cell_update

# Le decimos a Xorg que agarre todo lo que parezca un evento de input
sudo mkdir -p /mnt/kiosk_cell_update/usr/share/X11/xorg.conf.d
sudo bash -c 'cat > /mnt/kiosk_cell_update/usr/share/X11/xorg.conf.d/99-force-input.conf' << 'XORGCONF'
Section "InputClass"
    Identifier "Forzar Inputs Kiosk"
    MatchDevicePath "/dev/input/event*"
    Driver "libinput"
EndSection
XORGCONF

sync
sudo umount /mnt/kiosk_cell_update
echo "=== ¡LISTO! Reiniciá y probá el Mouse y los F-Keys. ==="
