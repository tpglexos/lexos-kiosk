#!/bin/bash
set -e

echo "=== Inyectando Navegación por F-Keys en P3 ==="

USB_DEV="/dev/sdc"
MNT_CELL="/mnt/kiosk_cell_update"

sudo mkdir -p "$MNT_CELL"
sudo mount "${USB_DEV}3" "$MNT_CELL"

# 1. Crear el script de navegación rápida
cat << 'EOF' | sudo tee "$MNT_CELL/opt/lexicon/nav.sh" > /dev/null
#!/bin/bash
URL="$1"
killall -9 chrome google-chrome 2>/dev/null || true
# Limpiar preferencias para evitar el popup de "Restore session" al matar el proceso abruptamente
rm -rf /root/.config/google-chrome/Default/Preferences 2>/dev/null || true
google-chrome-stable --kiosk --no-sandbox --disable-dev-shm-usage \
    --disable-gpu --disable-software-rasterizer \
    "$URL" 2>/dev/null &
EOF
sudo chmod +x "$MNT_CELL/opt/lexicon/nav.sh"

# 2. Inyectar las reglas de teclado en rc.xml de Openbox
RCXML_PATH="$MNT_CELL/root/.config/openbox/rc.xml"

# Si ya tiene la sección <keyboard>, no la duplicamos
if ! grep -q "<keyboard>" "$RCXML_PATH"; then
    sudo sed -i 's|</openbox_config>|  <keyboard>\n    <keybind key="F1">\n      <action name="Execute">\n        <command>/opt/lexicon/nav.sh "file:///opt/lexicon/lexos_dashboard.html"</command>\n      </action>\n    </keybind>\n    <keybind key="F2">\n      <action name="Execute">\n        <command>/opt/lexicon/nav.sh "https://github.com/lexicon-os"</command>\n      </action>\n    </keybind>\n    <keybind key="F3">\n      <action name="Execute">\n        <command>/opt/lexicon/nav.sh "https://google.com"</command>\n      </action>\n    </keybind>\n    <keybind key="F4">\n      <action name="Execute">\n        <command>/opt/lexicon/nav.sh "http://localhost:8080"</command>\n      </action>\n    </keybind>\n  </keyboard>\n</openbox_config>|' "$RCXML_PATH"
    echo "[OK] Keybinds inyectados en Openbox rc.xml"
else
    echo "[OK] Keybinds ya estaban inyectados."
fi

sync
sudo umount "$MNT_CELL"

echo "=== ¡LISTO! Las teclas F1-F4 ahora controlan el Kiosk. ==="
