#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NRNET_SCRIPT="${SCRIPT_DIR}/nrnet.sh"

DEP_LOCK_FILE="/etc/os_deps_installed"

if [ ! -f "$DEP_LOCK_FILE" ]; then
    echo "--- First Time Setup: Updating & Installing Dependencies ---"
    apt-get update -y
    apt-get install -y curl wget sudo nano tmate python3-minimal ca-certificates openssl
    touch "$DEP_LOCK_FILE"
    echo "Dependencies installed."
else
    echo "--- System Setup: Dependencies already installed. Skipping. ---"
fi

generate_nrnet() {
    local TARGET="$1"
    cat << 'EOF' > "$TARGET"
#!/bin/bash

echo "---[ sing-box Hysteria 2 (Gaming + SNI Injection) Startup Script (PRoot) ]---"

# Read argument directly (works with or without --)
RAW_ARG="$1"
SNI="${RAW_ARG#--}"
SNI="${SNI#-}"
SNI="${SNI:-playstation.net}"

echo "✅ Active SNI: $SNI"

CONFIG_DIR="/etc/sing-box"
CONFIG_PATH="${CONFIG_DIR}/config.json"
CERT_PATH="${CONFIG_DIR}/hy2.crt"
KEY_PATH="${CONFIG_DIR}/hy2.key"
PASS_FILE="${CONFIG_DIR}/hy2.pass"
LOG_PATH="/tmp/sing-box.log"

mkdir -p "$CONFIG_DIR"

# Ensure openssl exists even if /etc/os_deps_installed was created previously
if ! command -v openssl >/dev/null 2>&1; then
    echo "Installing openssl..."
    apt-get update -y && apt-get install -y openssl
fi

echo "Installing/Updating sing-box..."
curl -fsSL https://sing-box.app/install.sh | sh

if [ -z "${SERVER_PORT:-}" ]; then
    read -rp "SERVER_PORT (Recommended 443 UDP) [443]: " SERVER_PORT
    SERVER_PORT=${SERVER_PORT:-443}
fi
while ! echo "$SERVER_PORT" | grep -qE '^[0-9]+$' \
      || [ "$SERVER_PORT" -lt 1 ] || [ "$SERVER_PORT" -gt 65535 ]; do
    echo "❌ Invalid port. Enter a number between 1 and 65535:"
    read -rp "SERVER_PORT: " SERVER_PORT
done
echo "✅ Using UDP Port: $SERVER_PORT"

SERVER_IP=$( (curl -s4 --max-time 5 ifconfig.me || curl -s4 --max-time 5 api.ipify.org || curl -s4 --max-time 5 icanhazip.com) | tr -d '[:space:]' )
if [ -z "$SERVER_IP" ]; then
    echo "❌ Failed to detect public IPv4 address."
    exit 1
fi

# Generate and persist a secure password across SNI switches (can override via HY2_PASSWORD env)
if [ -n "${HY2_PASSWORD:-}" ]; then
    echo "$HY2_PASSWORD" > "$PASS_FILE"
elif [ ! -s "$PASS_FILE" ]; then
    openssl rand -hex 12 > "$PASS_FILE"
fi
HY2_PASSWORD=$(tr -d '[:space:]' < "$PASS_FILE")
chmod 600 "$PASS_FILE"

# Generate ECDSA P-256 self-signed cert (required for Chrome QUIC mimicry; Ed25519 fails)
echo "Generating self-signed ECDSA certificate for SNI: ${SNI}..."
if ! openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout "$KEY_PATH" -out "$CERT_PATH" \
    -days 3650 -subj "/CN=${SNI}" \
    -addext "subjectAltName=DNS:${SNI}" >/dev/null 2>&1; then
    openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
        -keyout "$KEY_PATH" -out "$CERT_PATH" \
        -days 3650 -subj "/CN=${SNI}" >/dev/null 2>&1
fi
chmod 600 "$KEY_PATH"
chmod 644 "$CERT_PATH"

PIN_SHA256=$(openssl x509 -noout -fingerprint -sha256 -in "$CERT_PATH" | cut -d= -f2 | tr -d ':[:space:]')

# Note:
# - obfs is intentionally OFF so WE's DPI can read the injected SNI.
# - ignore_client_bandwidth=true forces BBR instead of Brutal to prevent bufferbloat/ping spikes in games.
#   (To use Brutal instead, remove "ignore_client_bandwidth" and add "up_mbps" / "down_mbps".)
cat > "$CONFIG_PATH" << JSON
{
  "log": {
    "disabled": true
  },
  "inbounds": [
    {
      "type": "hysteria2",
      "tag": "hy2-in",
      "listen": "0.0.0.0",
      "listen_port": ${SERVER_PORT},
      "ignore_client_bandwidth": true,
      "users": [
        {
          "name": "nour",
          "password": "${HY2_PASSWORD}"
        }
      ],
      "tls": {
        "enabled": true,
        "alpn": [
          "h3"
        ],
        "certificate_path": "${CERT_PATH}",
        "key_path": "${KEY_PATH}"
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
echo " ✅ Hysteria 2 Link (Hiddify / NekoBox / v2rayNG / v2rayN):"
echo ""
echo "hy2://${HY2_PASSWORD}@${SERVER_IP}:${SERVER_PORT}/?sni=${SNI}&insecure=1&pinSHA256=${PIN_SHA256}#Nour-Hy2-${SERVER_PORT}"
echo ""
echo " 🔒 Strict Pin-Only Link (if client rejects insecure=1):"
echo "hy2://${HY2_PASSWORD}@${SERVER_IP}:${SERVER_PORT}/?sni=${SNI}&pinSHA256=${PIN_SHA256}#Nour-Hy2-Pin-${SERVER_PORT}"
echo ""
echo " ⚠️  Make sure UDP port ${SERVER_PORT} is OPEN in your VPS firewall!"
echo "=========================================================="

echo "Stopping any existing sing-box process..."
pkill -f "sing-box run" 2>/dev/null || true
sleep 1

echo "Starting sing-box with nohup..."
nohup sing-box run -c "$CONFIG_PATH" > "$LOG_PATH" 2>&1 &
sleep 1

if pgrep -f "sing-box run" > /dev/null; then
    echo "✅ sing-box (Hysteria 2) is up and running in background on UDP/${SERVER_PORT}."
else
    echo "⚠️ Process failed to stay alive. Log output:"
    cat "$LOG_PATH" 2>/dev/null || true
fi
EOF
}

echo "Generating proxy script..."
generate_nrnet "$NRNET_SCRIPT"
chmod +x "$NRNET_SCRIPT"

echo " ╔══════════════════════════════════════════╗"
echo " ║      ✅ SETUP COMPLETE (HYSTERIA 2)      ║"
echo " ╠══════════════════════════════════════════╣"
echo "Script By Nour Elden"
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
