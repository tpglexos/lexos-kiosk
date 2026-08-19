#!/bin/bash
set -e

echo "=== Actualizando Dashboard HTML en P3 ==="

USB_DEV="/dev/sdc"
MNT_CELL="/mnt/kiosk_cell_update"

sudo mkdir -p "$MNT_CELL"
sudo mount "${USB_DEV}3" "$MNT_CELL"

DASHBOARD_PATH="$MNT_CELL/opt/lexicon/lexos_dashboard.html"

# Sobrescribimos el archivo con el nuevo diseño
sudo bash -c "cat > '$DASHBOARD_PATH'" <<'DASHBOARD_HTML'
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
        }
        h1 { font-size: 3em; margin-bottom: 0; text-transform: uppercase; letter-spacing: 0.2em; }
        h2 { font-size: 1.2em; color: #45a29e; font-weight: normal; margin-top: 5px; margin-bottom: 40px; }
        .ascii {
            white-space: pre;
            font-size: 0.8em;
            color: #c5c6c7;
            margin-bottom: 20px;
        }
        .grid {
            display: grid;
            grid-template-columns: repeat(3, 1fr);
            gap: 20px;
            margin-bottom: 40px;
            width: 100%;
            max-width: 800px;
        }
        .card {
            background: rgba(31, 40, 51, 0.5);
            border: 1px solid #45a29e;
            padding: 20px;
            text-align: center;
            border-radius: 4px;
        }
        .label { font-size: 0.75em; color: #c5c6c7; text-transform: uppercase; letter-spacing: 0.1em; }
        .value { font-size: 1.6em; font-weight: bold; color: #66fcf1; margin-top: 8px; }
        .menu {
            display: flex;
            flex-direction: column;
            gap: 16px;
            width: 100%;
            max-width: 600px;
        }
        button {
            background: rgba(11, 12, 16, 0.8);
            border: 1px solid #66fcf1;
            color: #66fcf1;
            padding: 16px 24px;
            font-size: 1.2em;
            font-family: 'Courier New', Courier, monospace;
            letter-spacing: 0.1em;
            cursor: pointer;
            transition: all 0.2s ease;
            text-transform: uppercase;
        }
        button:hover {
            background: #45a29e;
            color: #0b0c10;
        }
        button:active {
            transform: scale(0.98);
        }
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
    <h2>Sovereign Architecture &bull; Zero Physical Wear</h2>
    <div class="grid">
        <div class="card"><div class="label">OS State</div><div class="value">IMMUTABLE</div></div>
        <div class="card"><div class="label">OverlayFS</div><div class="value">ACTIVE</div></div>
        <div class="card"><div class="label">Writes</div><div class="value">0 BYTES</div></div>
    </div>
    <div class="menu">
        <button onclick="window.open('https://google.com', '_self')">[ PROBAR CONEXIÓN Y RED (Google) ]</button>
        <button onclick="alert('Conectando a socket IPC de Cartucho 1... (Implementación pendiente)')">[ INICIAR PROGRAMA DE USUARIO (Socket IPC) ]</button>
        <button onclick="window.open('https://github.com/lexicon-os', '_blank')">[ DOCUMENTACIÓN Y LICENCIA (GPLv3) ]</button>
    </div>
</body>
</html>
DASHBOARD_HTML

sync
sudo umount "$MNT_CELL"

echo "=== ¡LISTO! El Dashboard fue actualizado en el pendrive. ==="
