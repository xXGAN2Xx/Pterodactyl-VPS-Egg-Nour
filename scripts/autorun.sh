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
    if ! command -v openssl >/dev/null 2>&1; then
        echo "Installing missing openssl..."
        apt-get update -y
        apt-get install -y openssl
    fi
fi

generate_nrnet() {
    local TARGET="$1"
    cat << 'EOF' > "$TARGET"
#!/bin/bash

echo "---[ sing-box Hysteria2 Startup Script (PRoot / WE Egypt) ]---"

SNI=""
USE_OBFS="${USE_OBFS:-}"

for ARG in "$@"; do
    case "$ARG" in
        --obfs|-o)
            USE_OBFS="1"
            ;;
        --no-obfs)
            USE_OBFS="0"
            ;;
        *)
            CLEAN_ARG="${ARG#--}"
            CLEAN_ARG="${CLEAN_ARG#-}"
            if [ -n "$CLEAN_ARG" ]; then
                SNI="$CLEAN_ARG"
            fi
            ;;
    esac
done

SNI="${SNI:-playstation.net}"
echo "✅ Active SNI: $SNI"

if ! command -v openssl >/dev/null 2>&1; then
    echo "Installing openssl..."
    apt-get update -y && apt-get install -y openssl
fi

CONFIG_DIR="/etc/sing-box"
CONFIG_PATH="${CONFIG_DIR}/config.json"
CERT_PATH="${CONFIG_DIR}/hy2-cert.pem"
KEY_PATH="${CONFIG_DIR}/hy2-key.pem"

mkdir -p "$CONFIG_DIR"

echo "Installing/Updating sing-box..."
curl -fsSL https://sing-box.app/install.sh | sh

if ! command -v sing-box >/dev/null 2>&1; then
    echo "❌ sing-box installation failed, aborting."
    exit 1
fi

if [ -z "${SERVER_PORT:-}" ]; then
    read -rp "SERVER_PORT UDP (Recommended 443) [443]: " SERVER_PORT
    SERVER_PORT=${SERVER_PORT:-443}
fi
while ! echo "$SERVER_PORT" | grep -qE '^[0-9]+$' \
      || [ "$SERVER_PORT" -lt 1 ] || [ "$SERVER_PORT" -gt 65535 ]; do
    echo "❌ Invalid port. Enter a number between 1 and 65535:"
    read -rp "SERVER_PORT: " SERVER_PORT
done
echo "✅ Using UDP Port: $SERVER_PORT"

if [ -z "${USE_OBFS:-}" ]; then
    read -rp "Enable Salamander obfs? (n=keep SNI visible for WE Egypt, y=hide QUIC) [y/N]: " OBFS_ANS
    case "$OBFS_ANS" in
        [Yy]*) USE_OBFS="1" ;;
        *) USE_OBFS="0" ;;
    esac
fi

SERVER_IP=$(curl -fsS4 --max-time 5 ifconfig.me 2>/dev/null || curl -fsS4 --max-time 5 api.ipify.org 2>/dev/null || curl -fsS4 --max-time 5 icanhazip.com 2>/dev/null)
SERVER_IP=$(echo "$SERVER_IP" | tr -d '[:space:]')
if ! echo "$SERVER_IP" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'; then
    read -rp "Could not auto-detect public IPv4. Enter SERVER_IP: " SERVER_IP
fi

echo "Generating ECDSA TLS certificate for SNI: ${SNI}..."
openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
    -keyout "$KEY_PATH" -out "$CERT_PATH" -days 3650 \
    -subj "/CN=${SNI}" \
    -addext "subjectAltName=DNS:${SNI}" >/dev/null 2>&1 || {
    openssl ecparam -genkey -name prime256v1 -out "$KEY_PATH" >/dev/null 2>&1
    openssl req -new -x509 -days 3650 -key "$KEY_PATH" -out "$CERT_PATH" \
        -subj "/CN=${SNI}" >/dev/null 2>&1
}
chmod 600 "$KEY_PATH"
chmod 644 "$CERT_PATH"

HY2_PASSWORD="${HY2_PASSWORD:-$(openssl rand -hex 12)}"

OBFS_JSON=""
OBFS_QUERY=""
if [ "$USE_OBFS" = "1" ]; then
    OBFS_PASSWORD="${OBFS_PASSWORD:-$(openssl rand -hex 12)}"
    OBFS_JSON=$(printf '      "obfs": {\n        "type": "salamander",\n        "password": "%s"\n      },' "$OBFS_PASSWORD")
    OBFS_QUERY="&obfs=salamander&obfs-password=${OBFS_PASSWORD}"
    echo "✅ Salamander obfs: ENABLED (SNI is hidden inside scrambled UDP)"
else
    echo "✅ Salamander obfs: DISABLED (QUIC HTTP/3 with visible SNI: $SNI)"
fi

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
      "users": [
        {
          "name": "nour",
          "password": "${HY2_PASSWORD}"
        }
      ],
      "ignore_client_bandwidth": true,
${OBFS_JSON}
      "masquerade": "https://${SNI}",
      "tls": {
        "enabled": true,
        "server_name": "${SNI}",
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

HY2_LINK="hysteria2://${HY2_PASSWORD}@${SERVER_IP}:${SERVER_PORT}/?sni=${SNI}&alpn=h3&insecure=1${OBFS_QUERY}#Nour-Hy2-${SERVER_PORT}"

echo "=========================================================="
echo " ✅ Hysteria2 Link:"
echo ""
echo "${HY2_LINK}"
echo ""
echo "=========================================================="

echo "Stopping any existing sing-box process..."
systemctl stop sing-box 2>/dev/null || true
pkill -f "sing-box run" 2>/dev/null || true

echo "Starting sing-box with nohup..."
nohup sing-box run -c "$CONFIG_PATH" > /dev/null 2>&1 &
sleep 1

if pgrep -f "sing-box run" > /dev/null; then
    echo "sing-box (Hysteria2) is up and running in background on UDP/${SERVER_PORT}."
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
echo "Script By Nour Elden (Hysteria2 Edition)"
echo "Done (s)! Usage Examples:"
echo "  1) Default (playstation.net):"
echo "bash $NRNET_SCRIPT"
echo ""
echo "  2) EKB:"
echo "bash $NRNET_SCRIPT ekb.eg"
echo ""
echo "  3) Snapchat:"
echo "bash $NRNET_SCRIPT www.snapchat.com"
echo ""
echo "  4) X:"
echo "bash $NRNET_SCRIPT x.com"
echo ""
echo "  5) WhatsApp:"
echo "bash $NRNET_SCRIPT c.whatsapp.net"
echo ""
echo "  6) With Salamander obfuscation (hides QUIC):"
echo "bash $NRNET_SCRIPT playstation.net --obfs"
echo " ╚══════════════════════════════════════════╝"
