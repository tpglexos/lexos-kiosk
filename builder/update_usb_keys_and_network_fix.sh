#!/bin/bash
set -e

echo "=== Aplicando Fixes: Red, F-Keys y Dashboard ==="

USB_DEV="/dev/sdc"
MNT_CELL="/mnt/kiosk_cell_update"

sudo mkdir -p "$MNT_CELL"
sudo mount "${USB_DEV}3" "$MNT_CELL"

# 1. Crear el Script de Reboot Real (Hard Reset Kernel)
cat << 'REBOOT_SH' | sudo tee "$MNT_CELL/opt/lexicon/reboot.sh" > /dev/null
#!/bin/bash
echo "[CELDA] Iniciando Hard Reboot..." > /tmp/reboot.log
sync
echo 1 > /proc/sys/kernel/sysrq
echo b > /proc/sysrq-trigger
REBOOT_SH
sudo chmod +x "$MNT_CELL/opt/lexicon/reboot.sh"


# 2. Actualizar el Archivo HTML de Ayuda
cat << 'HELP_HTML' | sudo tee "$MNT_CELL/opt/lexicon/help.html" > /dev/null
<!DOCTYPE html>
<html>
<head>
    <meta charset="UTF-8">
    <title>LEX OS - Help</title>
    <style>
        body { background-color: #0b0c10; color: #66fcf1; font-family: 'Courier New', Courier, monospace; display: flex; justify-content: center; align-items: center; height: 100vh; margin: 0; overflow: hidden; user-select: none; }
        .container { width: 80%; max-width: 900px; background: rgba(31, 40, 51, 0.7); border: 2px solid #45a29e; padding: 40px; box-shadow: 0 0 20px rgba(102, 252, 241, 0.1); border-radius: 8px; }
        h1 { font-size: 2.5em; text-align: center; letter-spacing: 0.1em; margin-bottom: 30px; text-transform: uppercase; }
        h2 { font-size: 1.2em; color: #45a29e; margin-top: 30px; border-bottom: 1px solid #45a29e; padding-bottom: 5px; }
        .control-grid { display: grid; grid-template-columns: auto 1fr; gap: 15px 30px; margin-top: 20px; font-size: 1.1em; }
        .key { font-weight: bold; color: #fff; background: #1f2833; padding: 5px 15px; border-radius: 4px; border: 1px solid #66fcf1; text-align: center; }
        .desc { align-self: center; color: #c5c6c7; }
        .brand { text-align: center; margin-top: 40px; font-size: 0.9em; color: #45a29e; }
    </style>
</head>
<body>
    <div class="container">
        <h1>LEX OS &bull; Operational Manual</h1>
        <p style="text-align: center; color: #c5c6c7; font-size: 1.1em;">
            Welcome to the Sovereign Kiosk Environment. This system operates on an Immutable Bare-Metal architecture (OverlayFS) designed for maximum resilience, zero physical disk wear, and specifically tailored for Artificial Intelligence edge execution (Cartridges).
        </p>
        
        <h2>Physical Control Panel</h2>
        <div class="control-grid">
            <div class="key">F1 / ESC</div>
            <div class="desc">Return to the main <b>Dashboard / Telemetry</b> screen.</div>
            
            <div class="key">F2</div>
            <div class="desc"><b>Network Test</b>: Opens Google to validate DHCP and physical connectivity.</div>
            
            <div class="key">F3</div>
            <div class="desc"><b>Active Cartridge</b>: Launches the viewer or main interface for the Kiosk payload.</div>

            <div class="key">F4</div>
            <div class="desc"><b>Help</b>: Displays this informational screen.</div>
            
            <div class="key">F12</div>
            <div class="desc"><b>Hard Reboot</b>: Restarts the machine via Kernel SysRq.</div>
        </div>

        <div class="brand">
            Licensed under GPLv3 &bull; Designed by LEX OS &bull; Created by Tomás &bull; 2026
        </div>
    </div>
</body>
</html>
HELP_HTML


# 3. Actualizar el Dashboard HTML en Inglés
cat << 'DASHBOARD_HTML' | sudo tee "$MNT_CELL/opt/lexicon/lexos_dashboard.html" > /dev/null
<!DOCTYPE html>
<html>
<head>
    <meta charset="UTF-8">
    <title>Sovereign Kiosk OS</title>
    <style>
        body { background-color: #0b0c10; color: #66fcf1; font-family: 'Courier New', Courier, monospace; display: flex; flex-direction: column; align-items: center; justify-content: center; height: 100vh; margin: 0; overflow: hidden; user-select: none; }
        h1 { font-size: 3em; margin-bottom: 0; text-transform: uppercase; letter-spacing: 0.2em; }
        h2 { font-size: 1.2em; color: #45a29e; font-weight: normal; margin-top: 5px; margin-bottom: 40px; }
        .ascii { white-space: pre; font-size: 0.8em; color: #c5c6c7; margin-bottom: 20px; text-shadow: 0 0 5px #45a29e; }
        .grid { display: grid; grid-template-columns: repeat(4, 1fr); gap: 20px; margin-bottom: 40px; width: 100%; max-width: 900px; }
        .card { background: rgba(31, 40, 51, 0.5); border: 1px solid #45a29e; padding: 20px; text-align: center; border-radius: 4px; box-shadow: inset 0 0 10px rgba(102, 252, 241, 0.1); }
        .label { font-size: 0.75em; color: #c5c6c7; text-transform: uppercase; letter-spacing: 0.1em; }
        .value { font-size: 1.4em; font-weight: bold; color: #66fcf1; margin-top: 8px; white-space: pre-line; }
        .menu { display: flex; flex-direction: column; gap: 16px; width: 100%; max-width: 600px; }
        .row { display: flex; gap: 16px; width: 100%; }
        button { flex: 1; background: rgba(11, 12, 16, 0.8); border: 1px solid #66fcf1; color: #66fcf1; padding: 16px; font-size: 1.1em; font-family: 'Courier New', Courier, monospace; cursor: pointer; transition: all 0.2s ease; text-transform: uppercase; }
        button.danger { border-color: #ff4c4c; color: #ff4c4c; }
        button.danger:hover { background: #ff4c4c; color: #0b0c10; box-shadow: 0 0 15px rgba(255, 76, 76, 0.5); }
        button:hover:not(.danger) { background: #45a29e; color: #0b0c10; box-shadow: 0 0 15px rgba(102, 252, 241, 0.5); }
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
        <button onclick="window.open('file:///opt/lexicon/help.html', '_self')">[F4] OPERATIONAL MANUAL</button>
        <div class="row">
            <button onclick="window.open('https://google.com', '_self')">[F2] NET TEST</button>
            <button onclick="alert('Cartridge Implementation Pending')" >[F3] APP CARTRIDGE</button>
            <button class="danger" onclick="alert('Please press F12 on your physical keyboard to safely reboot the hardware.');">[F12] REBOOT</button>
        </div>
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


# 4. Actualizar rc.xml con las nuevas teclas (F1, F2, F3, F4, F12)
RCXML_PATH="$MNT_CELL/root/.config/openbox/rc.xml"
sudo sed -i '/<keyboard>/,/<\/keyboard>/c\
  <keyboard>\n\
    <!-- ESCAPE & F1 = Home / Dashboard -->\n\
    <keybind key="Escape">\n\
      <action name="Execute">\n\
        <command>/opt/lexicon/nav.sh "file:///opt/lexicon/lexos_dashboard.html"</command>\n\
      </action>\n\
    </keybind>\n\
    <keybind key="F1">\n\
      <action name="Execute">\n\
        <command>/opt/lexicon/nav.sh "file:///opt/lexicon/lexos_dashboard.html"</command>\n\
      </action>\n\
    </keybind>\n\
    <!-- F2 = Red -->\n\
    <keybind key="F2">\n\
      <action name="Execute">\n\
        <command>/opt/lexicon/nav.sh "https://google.com"</command>\n\
      </action>\n\
    </keybind>\n\
    <!-- F3 = Cartucho -->\n\
    <keybind key="F3">\n\
      <action name="Execute">\n\
        <command>/opt/lexicon/nav.sh "http://localhost:8080"</command>\n\
      </action>\n\
    </keybind>\n\
    <!-- F4 = Help Page -->\n\
    <keybind key="F4">\n\
      <action name="Execute">\n\
        <command>/opt/lexicon/nav.sh "file:///opt/lexicon/help.html"</command>\n\
      </action>\n\
    </keybind>\n\
    <!-- F12 = Reboot -->\n\
    <keybind key="F12">\n\
      <action name="Execute">\n\
        <command>/opt/lexicon/reboot.sh</command>\n\
      </action>\n\
    </keybind>\n\
  </keyboard>\
' "$RCXML_PATH"


# 5. Fix de Red (Logs y Directorios faltantes para dhclient)
START_SCRIPT="$MNT_CELL/opt/lexicon/start_efem_cell.sh"

# Reemplazamos el bloque viejo de red
sudo sed -i '/# --- NETWORK INITIALIZATION ---/,/# ------------------------------/d' "$START_SCRIPT"

# Inyectamos el nuevo bloque
sudo sed -i '/export DBUS_SESSION_BUS_ADDRESS/a \
\n# --- NETWORK INITIALIZATION ---\n\
echo "[CELDA] Inicializando red física..." > /tmp/dhclient.log\n\
mkdir -p /run/dhcp\n\
ip link set lo up 2>>/tmp/dhclient.log || true\n\
ETH_IFACE=$(ls /sys/class/net | grep -E "^eth|^enp" | head -n 1)\n\
if [ -n "$ETH_IFACE" ]; then\n\
    echo "[CELDA] Placa detectada: $ETH_IFACE. Levantando..." >> /tmp/dhclient.log\n\
    ip link set "$ETH_IFACE" up 2>>/tmp/dhclient.log || true\n\
    sleep 1\n\
    echo "[CELDA] Solicitando IP por DHCP..." >> /tmp/dhclient.log\n\
    dhclient "$ETH_IFACE" -nw -v >> /tmp/dhclient.log 2>&1 || true\n\
    echo "[CELDA] DHCP ejecutado en background." >> /tmp/dhclient.log\n\
else\n\
    echo "[CELDA] WARN: No se detectó placa ethernet." >> /tmp/dhclient.log\n\
fi\n\
# ------------------------------\n' "$START_SCRIPT"

sync
sudo umount "$MNT_CELL"

echo "=== ¡LISTO! Modificaciones inyectadas. ==="
