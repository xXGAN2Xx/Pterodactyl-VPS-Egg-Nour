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

echo "---[ sing-box VLESS + REALITY + Vision Startup Script (PRoot) ]---"

# Read argument directly (works with or without --)
RAW_ARG="$1"
SNI="${RAW_ARG#--}"
SNI="${SNI#-}"
SNI="${SNI:-playstation.net}"

echo "✅ Active SNI: $SNI"

CONFIG_DIR="/etc/sing-box"
CONFIG_PATH="${CONFIG_DIR}/config.json"

mkdir -p "$CONFIG_DIR"

echo "Installing/Updating sing-box..."
curl -fsSL https://sing-box.app/install.sh | sh

if [ -z "${SERVER_PORT:-}" ]; then
    read -rp "SERVER_PORT (Recommended 443) [443]: " SERVER_PORT
    SERVER_PORT=${SERVER_PORT:-443}
fi
while ! echo "$SERVER_PORT" | grep -qE '^[0-9]+$' \
      || [ "$SERVER_PORT" -lt 1 ] || [ "$SERVER_PORT" -gt 65535 ]; do
    echo "❌ Invalid port. Enter a number between 1 and 65535:"
    read -rp "SERVER_PORT: " SERVER_PORT
done
echo "✅ Using Port: $SERVER_PORT"

SERVER_IP=$(curl -s4 ifconfig.me || curl -s4 api.ipify.org)

CLIENT_UUID="00000000-0000-0000-0000-000000000000"
PRIVATE_KEY="mIR3on3XwYQUqljzpQUbH1E3IDU0xVkUBplnGNljY2A"
PUBLIC_KEY="QUe0db2J_a4YZLnTpIqCG3MxjdmVcxkDYiJFs3dyRxo"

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
          "uuid": "${CLIENT_UUID}",
          "flow": "xtls-rprx-vision"
        }
      ],
      "tls": {
        "enabled": true,
        "server_name": "${SNI}",
        "reality": {
          "enabled": true,
          "handshake": {
            "server": "www.google.com",
            "server_port": 443
          },
          "private_key": "${PRIVATE_KEY}",
          "short_id": [
            ""
          ]
        }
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
echo " ✅ VLESS + REALITY + Vision Link:"
echo ""
echo "vless://${CLIENT_UUID}@${SERVER_IP}:${SERVER_PORT}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${SNI}&fp=chrome&pbk=${PUBLIC_KEY}&type=tcp&headerType=none#Nour-${SERVER_PORT}"
echo ""
echo "=========================================================="

echo "Stopping any existing sing-box process..."
pkill -f "sing-box run" 2>/dev/null || true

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
echo "Done (s)! For help, type help"
echo "Usage Examples:"
echo "  1) Default (playstation.net):"
echo "bash $NRNET_SCRIPT"
echo ""
echo "  2) EKB:"
echo "bash $NRNET_SCRIPT ekb.eg"
echo ""
echo "  3) Snapchat:"
echo "bash $NRNET_SCRIPT www.snapchat.com"
echo ""
echo "  4) x:"
echo "bash $NRNET_SCRIPT x.com"
echo "  5) whatsapp:"
echo "bash $NRNET_SCRIPT c.whatsapp.net"
echo " ╚══════════════════════════════════════════╝"
