#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NRNET_SCRIPT="${SCRIPT_DIR}/nrnet.sh"

DEP_LOCK_FILE="/etc/os_deps_installed"

if [ ! -f "$DEP_LOCK_FILE" ]; then
    echo "--- First Time Setup: Updating & Installing Dependencies ---"
    apt-get update -y
    apt-get install -y curl wget sudo nano tmate python3-minimal ca-certificates
    touch "$DEP_LOCK_FILE"
    echo "Dependencies installed."
else
    echo "--- System Setup: Dependencies already installed. Skipping. ---"
fi

generate_nrnet() {
    local TARGET="$1"
    cat << 'EOF' > "$TARGET"
#!/bin/bash

echo "---[ sing-box VLESS + TCP HTTP Startup Script (PRoot) ]---"

DEFAULT_SNI="playstation.net"

echo "✅ Server Mode: VLESS + TCP HTTP/1.1 (Accepts ANY Host)"
echo "✅ Default Link SNI/Host: $DEFAULT_SNI"

CONFIG_DIR="/etc/sing-box"
CONFIG_PATH="${CONFIG_DIR}/config.json"

mkdir -p "$CONFIG_DIR"

echo "Installing/Updating sing-box (latest stable)..."
curl -fsSL https://sing-box.app/install.sh | sh
sing-box version | head -n 1 || true

if [ -z "${SERVER_PORT:-}" ]; then
    read -rp "SERVER_PORT (Recommended 80) [80]: " SERVER_PORT
    SERVER_PORT=${SERVER_PORT:-80}
fi
while ! echo "$SERVER_PORT" | grep -qE '^[0-9]+$' \
      || [ "$SERVER_PORT" -lt 1 ] || [ "$SERVER_PORT" -gt 65535 ]; do
    echo "❌ Invalid port. Enter a number between 1 and 65535:"
    read -rp "SERVER_PORT: " SERVER_PORT
done
echo "✅ Using Port: $SERVER_PORT"

SERVER_IP=$(curl -fs4 ifconfig.me || curl -fs4 api.ipify.org)

# VLESS UUIDv5 equivalent of "Nour" (nil namespace: 00000000-0000-0000-0000-000000000000)
CLIENT_UUID="34452b02-3c1f-50ed-8bf0-1d840deafd4e"

cat > "$CONFIG_PATH" << JSON
{
  "log": {
    "disabled": true
  },
  "inbounds": [
    {
      "type": "vless",
      "tag": "vless-in",
      "listen": "0.0.0.0",
      "listen_port": ${SERVER_PORT},
      "users": [
        {
          "uuid": "${CLIENT_UUID}"
        }
      ],
      "transport": {
        "type": "http",
        "host": []
      }
    }
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ]
}
JSON

echo "Validating configuration..."
if ! sing-box check -c "$CONFIG_PATH"; then
    echo "❌ Config validation failed, aborting."
    exit 1
fi

echo "=========================================================="
echo " ✅ VLESS + TCP HTTP Link (UUID = Nour):"
echo ""
echo "vless://${CLIENT_UUID}@${SERVER_IP}:${SERVER_PORT}?encryption=none&security=none&type=http&host=${DEFAULT_SNI}&sni=${DEFAULT_SNI}&path=%2F#Nr-${SERVER_PORT}"
echo ""
echo "=========================================================="

echo "Stopping any existing sing-box process..."
pkill -f "sing-box run" 2>/dev/null || true
sleep 1

echo "Starting sing-box with nohup..."
nohup sing-box run -c "$CONFIG_PATH" > /dev/null 2>&1 &
sleep 1

if pgrep -f "sing-box run" > /dev/null; then
    echo "sing-box is up and running in background."
else
    echo "⚠️ Process failed to stay alive. Test manually with: sing-box run -c $CONFIG_PATH"
fi
EOF
}

echo "Generating proxy script..."
generate_nrnet "$NRNET_SCRIPT"
chmod +x "$NRNET_SCRIPT"

echo " ╔══════════════════════════════════════════╗"
echo " ║            ✅ SETUP COMPLETE             ║"
echo " ╠══════════════════════════════════════════╣"
echo "Script By Nour Elden"
echo "Done (s)! Run with:"
echo "bash $NRNET_SCRIPT"
echo " ╚══════════════════════════════════════════╝"
