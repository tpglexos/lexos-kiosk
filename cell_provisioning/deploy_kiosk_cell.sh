#!/bin/bash
set -e

TARGET_PARTITION="${1:-/dev/nvme0n1p4}"
echo "=== Actualizando script de inicio en Partición P4 (Destino: $TARGET_PARTITION) ==="

if [ "$EUID" -ne 0 ]; then
    echo "ERROR: Este script debe ejecutarse con sudo."
    exit 1
fi

MNT_P4="/mnt/kiosk_cell_mount"
mkdir -p "$MNT_P4"

if ! mountpoint -q "$MNT_P4"; then
    mount "$TARGET_PARTITION" "$MNT_P4"
    echo "[OK] Partición montada en $MNT_P4"
else
    echo "[INFO] Ya estaba montada en $MNT_P4"
fi

# Copiar el daemon de input y log center desde el repo local
mkdir -p "$MNT_P4/opt/lexicon"
cp /home/tom/orq_GPU/lexos-kiosk/bridge/hardware_display_bridge.py "$MNT_P4/opt/lexicon/efemerides_host_daemon.py"
cp /home/tom/orq_GPU/lexos-kiosk/bridge/log_aggregator.py "$MNT_P4/opt/lexicon/lex_log_center.py"
chmod +x "$MNT_P4/opt/lexicon/efemerides_host_daemon.py"
chmod +x "$MNT_P4/opt/lexicon/lex_log_center.py"
# Configurar Openbox para forzar maximizado y sin bordes
mkdir -p "$MNT_P4/root/.config/openbox"
cat << 'RCXML' > "$MNT_P4/root/.config/openbox/rc.xml"
<?xml version="1.0" encoding="UTF-8"?>
<openbox_config xmlns="http://openbox.org/3.4/rc" xmlns:xi="http://www.w3.org/2001/XInclude">
  <applications>
    <application class="*">
      <maximized>true</maximized>
      <decor>false</decor>
    </application>
  </applications>
</openbox_config>
RCXML





# ── Dependencias base ──────────────────────────────────────────────────────
echo "[INFO] Instalando dependencias base (openbox, dbus)..."
cp /etc/resolv.conf "$MNT_P4/etc/resolv.conf" 2>/dev/null || true
chroot "$MNT_P4" apt-get update -qq || true
# Instalar llave y repositorio oficial de Google Chrome (para evitar snaps en chroot)
echo "[INFO] Configurando repositorio de Google Chrome..."
wget -qO - https://dl.google.com/linux/linux_signing_key.pub | chroot "$MNT_P4" apt-key add -
chroot "$MNT_P4" sh -c 'echo "deb [arch=amd64] http://dl.google.com/linux/chrome/deb/ stable main" > /etc/apt/sources.list.d/google-chrome.list'
chroot "$MNT_P4" apt-get update -qq

# Instalar dependencias gráficas y Google Chrome
if ! chroot "$MNT_P4" apt-get install -y -qq xvfb x11vnc python3-pip python3-xlib openbox dbus-x11 libglib2.0-bin libasound2 google-chrome-stable 2>&1; then
    echo "[WARN] Error instalando dependencias o Chrome."
fi

# ── Crear Dashboard HTML Inmersivo (One-Pager) ──────────────────────────
echo "[INFO] Generando Lex OS Dashboard en /opt/lexicon/lexos_dashboard.html..."
cat << 'DASHBOARD_HTML' > "$MNT_P4/opt/lexicon/lexos_dashboard.html"
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Lex OS Kiosk Edition</title>
    <style>
        body {
            margin: 0;
            padding: 0;
            background: linear-gradient(135deg, #0b0c10 0%, #1f2833 100%);
            color: #66fcf1;
            font-family: 'Courier New', Courier, monospace;
            display: flex;
            justify-content: center;
            align-items: center;
            height: 100vh;
            overflow: hidden;
        }
        .container {
            background: rgba(31, 40, 51, 0.85);
            border: 1px solid #45a29e;
            border-radius: 10px;
            padding: 40px;
            box-shadow: 0 0 20px rgba(102, 252, 241, 0.2);
            text-align: center;
            width: 80%;
            max-width: 800px;
        }
        h1 {
            font-size: 3em;
            margin-bottom: 0.2em;
            text-shadow: 0 0 10px rgba(102, 252, 241, 0.5);
        }
        h2 {
            color: #c5c6c7;
            font-size: 1.5em;
            margin-bottom: 1.5em;
        }
        .metrics {
            display: flex;
            justify-content: space-around;
            margin-top: 30px;
        }
        .metric-box {
            background: rgba(11, 12, 16, 0.9);
            border-left: 4px solid #66fcf1;
            padding: 20px;
            width: 30%;
        }
        .metric-title {
            font-size: 0.9em;
            color: #c5c6c7;
            text-transform: uppercase;
        }
        .metric-value {
            font-size: 1.8em;
            font-weight: bold;
            margin-top: 10px;
            color: #45a29e;
        }
        .status-ok {
            color: #66fcf1;
        }
        .ascii-art {
            font-size: 0.7em;
            line-height: 1.1em;
            text-align: left;
            margin: 0 auto 30px auto;
            width: fit-content;
            color: #45a29e;
            white-space: pre;
        }
    </style>
</head>
<body>
    <div class="container">
        <div class="ascii-art">
██╗     ███████╗██╗  ██╗    ██████╗ ███████╗
██║     ██╔════╝╚██╗██╔╝   ██╔═══██╗██╔════╝
██║     █████╗   ╚███╔╝    ██║   ██║███████╗
██║     ██╔══╝   ██╔██╗    ██║   ██║╚════██║
███████╗███████╗██╔╝ ██╗   ╚██████╔╝███████║
╚══════╝╚══════╝╚═╝  ╚═╝    ╚═════╝ ╚══════╝
        </div>
        <h1>KIOSK EDITION</h1>
        <h2>Sovereign Architecture • Zero Physical Wear</h2>
        
        <div class="metrics">
            <div class="metric-box">
                <div class="metric-title">OS State</div>
                <div class="metric-value status-ok">IMMUTABLE</div>
            </div>
            <div class="metric-box">
                <div class="metric-title">OverlayFS</div>
                <div class="metric-value status-ok">ACTIVE</div>
            </div>
            <div class="metric-box">
                <div class="metric-title">Physical Writes</div>
                <div class="metric-value status-ok">0 BYTES</div>
            </div>
        </div>
    </div>
</body>
</html>
DASHBOARD_HTML

chroot "$MNT_P4" pip3 install mss

# ── Verificación post-install de Chrome ─────────────────────────────────
echo "[INFO] Verificando binarios de browser en P4:"
for BIN in google-chrome google-chrome-stable; do
    FOUND=$(chroot "$MNT_P4" which "$BIN" 2>/dev/null || echo "NOT FOUND")
    echo "  $BIN -> $FOUND"
done

CHROMIUM_BIN="google-chrome-stable"



# ── Script de arranque de la celda ───────────────────────────────────────────
TARGET="$MNT_P4/opt/lexicon/start_efem_cell.sh"

cat > "$TARGET" << 'START_SCRIPT'
#!/bin/bash
# start_efem_cell.sh — Ejecutado por Z0 via chroot
# Hacemos 'tee' hacia el log y la consola al mismo tiempo para no perder el debug en QEMU
exec > >(tee -a /opt/lexicon/efem_cell.log) 2>&1

export DISPLAY=:99
export PYTHONUNBUFFERED=1
export HOME=/root
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

EFEM_W=1200
EFEM_H=640

echo "[CELDA] === BOOT $(date) ==="
echo "[CELDA] PATH=$PATH"
echo "[CELDA] Binarios de browser disponibles:"
for BIN in chromium-browser chromium google-chrome google-chrome-stable; do
    FOUND=$(which "$BIN" 2>/dev/null || echo "NOT FOUND")
    echo "  $BIN -> $FOUND"
done

export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/dbus/system_bus_socket

# Limpiar procesos colgados de boots anteriores o reinicios de Z1
killall -9 Xvfb python3 openbox chromium chromium-browser 2>/dev/null || true

# Limpiar locks colgados de boots anteriores (apagados forzosos)
rm -rf /tmp/.X99-lock /tmp/.X11-unix/X99

echo "[CELDA] Arrancando Xvfb :99 (${EFEM_W}x${EFEM_H}x24)..."
Xvfb :99 -screen 0 ${EFEM_W}x${EFEM_H}x24 -fbdir /dev/shm -ac \
    +extension GLX +extension RANDR +extension XTEST \
    +render -dpi 96 &
XVFB_PID=$!
sleep 1.5

if ! kill -0 $XVFB_PID 2>/dev/null; then
    echo "[CELDA] ERROR: Xvfb falló al arrancar"
    exit 1
fi
echo "[CELDA] Xvfb OK (PID=$XVFB_PID)"

# Iniciar dbus (necesario para Electron/Antigravity, y tint2)
mkdir -p /run/dbus
dbus-daemon --system --fork 2>/dev/null || true
sleep 0.5

# Lanzar servidor VNC para depuración / verificación
echo "[CELDA] Iniciando servidor x11vnc en puerto 5900..."
x11vnc -display :99 -nopw -forever -bg -quiet

# Gestor de ventanas ligero para foco correcto
openbox &
sleep 0.5

echo "[CELDA] Iniciando Chromium Kiosk (con caché en RAM)..."
# --user-data-dir y --disk-cache-dir apuntan a /tmp y /dev/shm (RAM pura).
# Esto previene escrituras en el pendrive incluso si OverlayFS no estuviera activo.
google-chrome-stable \
    --kiosk \
    --start-fullscreen \
    --incognito \
    --no-sandbox \
    --disable-dev-shm-usage \
    --disable-software-rasterizer \
    --disable-gpu \
    --user-data-dir=/tmp/chrome_session \
    --disk-cache-dir=/dev/shm/chrome_cache \
    --disk-cache-size=67108864 \
    "file:///opt/lexicon/lexos_dashboard.html" &

echo "[CELDA] Arrancando efemerides_host_daemon (SHM + logging en /opt/lexicon/efem_launch.log)..."
exec python3 /opt/lexicon/efemerides_host_daemon.py ${EFEM_W} ${EFEM_H} &
EFEM_DAEMON_PID=$!

echo "[CELDA] Iniciando Lexicon Log Center (Daemon de consolidacion de logs)..."
mkdir -p /opt/lexicon/logs
exec python3 /opt/lexicon/lex_log_center.py
START_SCRIPT

chmod +x "$TARGET"
echo "[OK] start_efem_cell.sh actualizado (con logging a /opt/lexicon/efem_cell.log)."




sync
umount "$MNT_P4"
echo "[OK] Partición P4 desmontada."
echo "=== Actualización Completada ==="
echo ""
echo "SIGUIENTE PASO:"
echo "  1. sudo bash scripts/m21/deploy_kingston.sh"
echo "  2. sudo bash update_p4_efem_cell.sh (¡este script!)"
echo "  3. Rebootear en bare-metal"
echo "  4. F2 → encender celda (Chromium Kiosk arrancará automáticamente)"
