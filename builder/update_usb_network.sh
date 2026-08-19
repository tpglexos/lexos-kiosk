#!/bin/bash
set -e

echo "=== Inyectando Sistema de Red (DHCP) en la Celda P3 ==="

USB_DEV="/dev/sdc"
MNT_CELL="/mnt/kiosk_cell_update"

sudo mkdir -p "$MNT_CELL"
sudo mount "${USB_DEV}3" "$MNT_CELL"

# Necesitamos DNS temporal en el chroot para que apt-get funcione
sudo cp /etc/resolv.conf "$MNT_CELL/etc/resolv.conf"

echo "[1/3] Instalando Cliente DHCP en la Celda..."
sudo chroot "$MNT_CELL" env DEBIAN_FRONTEND=noninteractive apt-get update -qq
sudo chroot "$MNT_CELL" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends isc-dhcp-client

echo "[2/3] Inyectando comandos de red en start_efem_cell.sh..."
START_SCRIPT="$MNT_CELL/opt/lexicon/start_efem_cell.sh"

# Si ya habíamos inyectado código de red, lo borramos para no duplicar
sudo sed -i '/# --- NETWORK INITIALIZATION ---/,/# ------------------------------/d' "$START_SCRIPT"

# Inyectamos el código justo después de exportar DBUS_SESSION_BUS_ADDRESS
sudo sed -i '/export DBUS_SESSION_BUS_ADDRESS/a \
\n# --- NETWORK INITIALIZATION ---\n\
echo "[CELDA] Inicializando red física..."\n\
ip link set lo up 2>/dev/null || true\n\
ETH_IFACE=$(ls /sys/class/net | grep -E "^eth|^enp" | head -n 1)\n\
if [ -n "$ETH_IFACE" ]; then\n\
    echo "[CELDA] Placa de red detectada: $ETH_IFACE. Levantando y solicitando IP..."\n\
    ip link set "$ETH_IFACE" up 2>/dev/null || true\n\
    dhclient "$ETH_IFACE" -nw 2>/dev/null || true\n\
else\n\
    echo "[CELDA] WARN: No se detectó placa ethernet."\n\
fi\n\
# ------------------------------\n' "$START_SCRIPT"

echo "[3/3] Desmontando Celda y Sincronizando..."
sudo rm -f "$MNT_CELL/etc/resolv.conf" # Limpiar el resolv temporal
sync
sudo umount "$MNT_CELL"

echo "=== ¡LISTO! La red DHCP ha sido inyectada. ==="
