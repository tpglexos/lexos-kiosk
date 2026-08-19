#!/bin/bash
set -e

echo "=== Inyectando Sistema de Telemetría Dinámica en P3 ==="

USB_DEV="/dev/sdc"
MNT_CELL="/mnt/kiosk_cell_update"

sudo mkdir -p "$MNT_CELL"
sudo mount "${USB_DEV}3" "$MNT_CELL"

# 1. Crear el Demonio de Telemetría
cat << 'EOF' | sudo tee "$MNT_CELL/opt/lexicon/telemetry_daemon.sh" > /dev/null
#!/bin/bash
# Demonio de Telemetría Ligero
# Extrae datos a bajo nivel y escribe un JSON en RAM (/tmp)

OUTPUT="/tmp/telemetry.json"
echo "{\"cpu\": \"0\", \"ram\": \"0\", \"uptime\": \"0:00\", \"net_rx\": \"0 KB/s\", \"net_tx\": \"0 KB/s\"}" > "$OUTPUT"

PREV_RX=0
PREV_TX=0

while true; do
    # CPU Usage (inverse of idle % from top)
    CPU_IDLE=$(top -bn1 | grep -i "^%Cpu" | sed -E 's/.*, *([0-9.]*) *id.*/\1/')
    if [ -z "$CPU_IDLE" ]; then CPU_IDLE="100"; fi
    CPU_USAGE=$(awk "BEGIN {print 100 - $CPU_IDLE}")

    # RAM (Used MB)
    RAM_USED=$(free -m | awk '/Mem:/ {print $3}')
    RAM_TOTAL=$(free -m | awk '/Mem:/ {print $2}')
    RAM_STR="${RAM_USED}M / ${RAM_TOTAL}M"

    # Uptime
    UPTIME=$(awk '{print int($1/3600) ":" sprintf("%02d", int(($1%3600)/60)) ":" sprintf("%02d", int($1%60))}' /proc/uptime)

    # Network (enp or eth or wlan or generic lo fallback)
    NET_INTERFACE=$(ip route get 8.8.8.8 2>/dev/null | awk '{print $5; exit}')
    if [ -z "$NET_INTERFACE" ]; then
        NET_INTERFACE=$(ls /sys/class/net | grep -v lo | head -n 1)
    fi

    if [ -n "$NET_INTERFACE" ]; then
        RX_BYTES=$(cat "/sys/class/net/$NET_INTERFACE/statistics/rx_bytes" 2>/dev/null || echo 0)
        TX_BYTES=$(cat "/sys/class/net/$NET_INTERFACE/statistics/tx_bytes" 2>/dev/null || echo 0)
        
        RX_DIFF=$((RX_BYTES - PREV_RX))
        TX_DIFF=$((TX_BYTES - PREV_TX))
        
        PREV_RX=$RX_BYTES
        PREV_TX=$TX_BYTES
        
        RX_KBS=$((RX_DIFF / 1024))
        TX_KBS=$((TX_DIFF / 1024))
    else
        RX_KBS=0
        TX_KBS=0
    fi

    echo "{\"cpu\": \"$CPU_USAGE\", \"ram\": \"$RAM_STR\", \"uptime\": \"$UPTIME\", \"net_rx\": \"${RX_KBS} KB/s\", \"net_tx\": \"${TX_KBS} KB/s\"}" > "$OUTPUT.tmp"
    mv "$OUTPUT.tmp" "$OUTPUT"
    
    sleep 1
done
EOF
sudo chmod +x "$MNT_CELL/opt/lexicon/telemetry_daemon.sh"

# 2. Inyectar el inicio del demonio en start_efem_cell.sh
START_SCRIPT="$MNT_CELL/opt/lexicon/start_efem_cell.sh"
if ! grep -q "telemetry_daemon.sh" "$START_SCRIPT"; then
    sudo sed -i '/^openbox &$/i echo "[CELDA] Iniciando Demonio de Telemetría..."\n/opt/lexicon/telemetry_daemon.sh &\n' "$START_SCRIPT"
    echo "[OK] Demonio inyectado en la secuencia de boot."
fi

# 3. Reescribir el Dashboard HTML
cat << 'DASHBOARD_HTML' | sudo tee "$MNT_CELL/opt/lexicon/lexos_dashboard.html" > /dev/null
<!DOCTYPE html>
<html>
<head>
    <meta charset="UTF-8">
    <title>Sovereign Kiosk OS</title>
    <style>
        body {
            background-color: #0b0c10;
            color: #66fcf1;
            font-family: 'Courier New', Courier, monospace;
            display: flex;
            flex-direction: column;
            align-items: center;
            justify-content: center;
            height: 100vh;
            margin: 0;
            overflow: hidden;
            user-select: none;
        }
        h1 { font-size: 3em; margin-bottom: 0; text-transform: uppercase; letter-spacing: 0.2em; }
        h2 { font-size: 1.2em; color: #45a29e; font-weight: normal; margin-top: 5px; margin-bottom: 40px; }
        .ascii { white-space: pre; font-size: 0.8em; color: #c5c6c7; margin-bottom: 20px; text-shadow: 0 0 5px #45a29e; }
        .grid { display: grid; grid-template-columns: repeat(4, 1fr); gap: 20px; margin-bottom: 40px; width: 100%; max-width: 900px; }
        .card { background: rgba(31, 40, 51, 0.5); border: 1px solid #45a29e; padding: 20px; text-align: center; border-radius: 4px; box-shadow: inset 0 0 10px rgba(102, 252, 241, 0.1); }
        .label { font-size: 0.75em; color: #c5c6c7; text-transform: uppercase; letter-spacing: 0.1em; }
        .value { font-size: 1.4em; font-weight: bold; color: #66fcf1; margin-top: 8px; white-space: pre-line; }
        .menu { display: flex; flex-direction: column; gap: 16px; width: 100%; max-width: 600px; }
        button { background: rgba(11, 12, 16, 0.8); border: 1px solid #66fcf1; color: #66fcf1; padding: 16px 24px; font-size: 1.2em; font-family: 'Courier New', Courier, monospace; letter-spacing: 0.1em; cursor: pointer; transition: all 0.2s ease; text-transform: uppercase; }
        button:hover { background: #45a29e; color: #0b0c10; box-shadow: 0 0 15px rgba(102, 252, 241, 0.5); }
        button:active { transform: scale(0.98); }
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
        <button onclick="window.open('https://google.com', '_self')">[F3] PROBAR CONEXIÓN Y RED</button>
        <button onclick="alert('Conectando a socket IPC de Cartucho 1... (Implementación pendiente)')">[F4] INICIAR PROGRAMA DE USUARIO</button>
        <button onclick="window.open('https://github.com/lexicon-os', '_blank')">[F2] DOCUMENTACIÓN (GPLv3)</button>
    </div>

    <script>
        function updateTelemetry() {
            fetch('file:///tmp/telemetry.json?t=' + Date.now(), {cache: "no-store"})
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

sync
sudo umount "$MNT_CELL"

echo "=== ¡LISTO! La Telemetría ha sido inyectada. ==="
