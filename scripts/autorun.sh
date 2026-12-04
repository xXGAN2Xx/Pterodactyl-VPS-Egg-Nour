#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NRNET_SCRIPT="${SCRIPT_DIR}/nrnet.sh"

DEP_LOCK_FILE="/etc/os_deps_installed"

if [ ! -f "$DEP_LOCK_FILE" ]; then
    echo "--- First Time Setup: Updating & Installing Dependencies ---"
    apt-get update -y
    apt-get install -y curl wget sudo nano tmate python3-minimal tar ca-certificates procps openssl unzip
    touch "$DEP_LOCK_FILE"
    echo "Dependencies installed."
else
    echo "--- System Setup: Dependencies already installed. Skipping. ---"
    for pkg in unzip openssl; do
        if ! command -v "$pkg" >/dev/null 2>&1; then
            apt-get update -y && apt-get install -y "$pkg"
        fi
    done
fi

generate_nrnet() {
    local TARGET="$1"
    cat << 'EOF' > "$TARGET"
#!/bin/bash

echo "---[ Xray Hysteria2 (QUIC/TLS) Egypt Startup Script (PRoot) ]---"

CONFIG_DIR="/etc/xray"
CERT_DIR="${CONFIG_DIR}/certs"
CONFIG_PATH="${CONFIG_DIR}/config.json"
XRAY_BIN="/usr/local/bin/xray"
XRAY_LOG="${CONFIG_DIR}/xray.log"
AUTH_FILE="${CONFIG_DIR}/hy2_auth"
OBFS_FILE="${CONFIG_DIR}/hy2_obfs"
CERT_FILE="${CERT_DIR}/hy2.crt"
KEY_FILE="${CERT_DIR}/hy2.key"

mkdir -p "$CONFIG_DIR" "$CERT_DIR"

# --- Official Installation & Auto-Update (Without Geodata) ---
install_or_update_xray() {
    echo "🔍 Installing/Updating Xray-core using official script (without geodata)..."

    # Run official Xray install script without geoip.dat and geosite.dat
    # '|| true' prevents exit in PRoot environments where systemd is not running
    bash -c "$(curl -fsSL https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install --without-geodata || true

    # Remove any leftover geodata files just in case
    rm -f /usr/local/share/xray/geoip.dat /usr/local/share/xray/geosite.dat \
          /usr/local/bin/geoip.dat /usr/local/bin/geosite.dat 2>/dev/null || true

    if [ -x "$XRAY_BIN" ]; then
        NEW_VER="v$("$XRAY_BIN" version 2>/dev/null | head -n 1 | awk '{print $2}')"
        echo "✅ Xray successfully installed/updated ($NEW_VER)."
    else
        echo "❌ Failed to install Xray."
        exit 1
    fi
}

install_or_update_xray

# --- SNI Selection (Egypt Presets) ---
if [ -z "${SNI:-}" ]; then
    echo ""
    echo "Select SNI (Egypt presets):"
    echo "  1) playstation.net (Default)"
    echo "  2) ekb.eg"
    echo "  3) www.snapchat.com"
    echo "  4) x.com"
    echo "  5) c.whatsapp.net"
    read -rp "Choose 1-5 or enter custom domain [1]: " SNI_CHOICE
    case "${SNI_CHOICE:-1}" in
        1) SNI="playstation.net" ;;
        2) SNI="ekb.eg" ;;
        3) SNI="www.snapchat.com" ;;
        4) SNI="x.com" ;;
        5) SNI="c.whatsapp.net" ;;
        *) SNI="${SNI_CHOICE}" ;;
    esac
fi
SNI=$(echo "$SNI" | tr -d '[:space:]')
echo "✅ Active SNI: $SNI"

# --- Port Selection (UDP) ---
if [ -z "${SERVER_PORT:-}" ]; then
    read -rp "SERVER_PORT (UDP - Recommended 443 for Egypt) [443]: " SERVER_PORT
    SERVER_PORT=${SERVER_PORT:-443}
fi
while ! echo "$SERVER_PORT" | grep -qE '^[0-9]+$' \
      || [ "$SERVER_PORT" -lt 1 ] || [ "$SERVER_PORT" -gt 65535 ]; do
    echo "❌ Invalid port. Enter a number between 1 and 65535:"
    read -rp "SERVER_PORT: " SERVER_PORT
done
echo "✅ Using UDP Port: $SERVER_PORT"

# --- Optional Salamander Obfuscation ---
if [ -z "${USE_OBFS:-}" ]; then
    echo ""
    echo "ℹ️  Salamander hides QUIC/SNI (good if ISP blocks QUIC, bad if relying on SNI bypass or if ISP drops unknown UDP)."
    read -rp "Enable Salamander obfuscation? (y/N) [N]: " USE_OBFS
    USE_OBFS=${USE_OBFS:-N}
fi

ENABLE_OBFS=0
case "$USE_OBFS" in
    y|Y|yes|YES|1|true|TRUE) ENABLE_OBFS=1 ;;
esac

# --- Public IP Detection ---
SERVER_IP=$(curl -fsSL4 --max-time 5 api.ipify.org || curl -fsSL4 --max-time 5 ifconfig.me || curl -fsSL4 --max-time 5 icanhazip.com || true)
if [ -z "$SERVER_IP" ]; then
    read -rp "Could not auto-detect public IPv4. Enter SERVER_IP: " SERVER_IP
fi
SERVER_IP=$(echo "$SERVER_IP" | tr -d '[:space:]')

if echo "$SERVER_IP" | grep -q ':'; then
    URI_HOST="[${SERVER_IP}]"
else
    URI_HOST="${SERVER_IP}"
fi

# --- Persistent Auth & Obfs Passwords ---
if [ -z "${AUTH_PASSWORD:-}" ]; then
    if [ -s "$AUTH_FILE" ]; then
        AUTH_PASSWORD=$(cat "$AUTH_FILE")
    else
        AUTH_PASSWORD=$(openssl rand -hex 16)
        echo "$AUTH_PASSWORD" > "$AUTH_FILE"
        chmod 600 "$AUTH_FILE"
    fi
fi

OBFS_PASSWORD=""
FINALMASK_JSON=""
if [ "$ENABLE_OBFS" -eq 1 ]; then
    if [ -s "$OBFS_FILE" ]; then
        OBFS_PASSWORD=$(cat "$OBFS_FILE")
    else
        OBFS_PASSWORD=$(openssl rand -hex 12)
        echo "$OBFS_PASSWORD" > "$OBFS_FILE"
        chmod 600 "$OBFS_FILE"
    fi
    FINALMASK_JSON=$(cat << MASK
,
          "finalmask": {
            "udp": [
              {
                "type": "salamander",
                "settings": {
                  "password": "${OBFS_PASSWORD}"
                }
              }
            ]
          }
MASK
)
    echo "✅ Salamander obfuscation: ENABLED"
else
    echo "✅ Salamander obfuscation: DISABLED (Standard HTTP/3 QUIC)"
fi

# --- Generate Leaf TLS Certificate (CA:FALSE for Xray v26+ pinSHA256) ---
NEED_CERT=0
if [ ! -f "$CERT_FILE" ] || [ ! -f "$KEY_FILE" ]; then
    NEED_CERT=1
else
    CERT_TEXT=$(openssl x509 -in "$CERT_FILE" -noout -text 2>/dev/null || true)
    if ! echo "$CERT_TEXT" | grep -qF "CA:FALSE"; then
        NEED_CERT=1
    elif ! echo "$CERT_TEXT" | grep -qF "DNS:${SNI}"; then
        NEED_CERT=1
    elif [ -n "$SERVER_IP" ] && ! echo "$CERT_TEXT" | grep -qF "IP Address:${SERVER_IP}"; then
        NEED_CERT=1
    fi
fi

if [ "$NEED_CERT" -eq 1 ]; then
    echo "🔐 Generating ECDSA P-256 leaf TLS certificate..."
    OPENSSL_CNF=$(mktemp)
    cat > "$OPENSSL_CNF" << CONF
[req]
distinguished_name = req_distinguished_name
x509_extensions = v3_req
prompt = no

[req_distinguished_name]
CN = ${SNI}

[v3_req]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = @alt_names

[alt_names]
CONF

    SAN_CANDIDATES=("$SNI" "playstation.net" "ekb.eg" "www.snapchat.com" "x.com" "c.whatsapp.net")
    ADDED_DOMAINS=""
    DNS_IDX=1
    for domain in "${SAN_CANDIDATES[@]}"; do
        case ",${ADDED_DOMAINS}," in
            *",${domain},"*) continue ;;
        esac
        echo "DNS.${DNS_IDX} = ${domain}" >> "$OPENSSL_CNF"
        ADDED_DOMAINS="${ADDED_DOMAINS},${domain}"
        DNS_IDX=$((DNS_IDX + 1))
    done

    if echo "$SERVER_IP" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' || echo "$SERVER_IP" | grep -q ':'; then
        echo "IP.1 = ${SERVER_IP}" >> "$OPENSSL_CNF"
    fi

    openssl ecparam -name prime256v1 -genkey -noout -out "$KEY_FILE"
    openssl req -new -x509 -sha256 -days 3650 -key "$KEY_FILE" -out "$CERT_FILE" -config "$OPENSSL_CNF" -extensions v3_req
    rm -f "$OPENSSL_CNF"
    chmod 600 "$KEY_FILE"
    chmod 644 "$CERT_FILE"
fi

CERT_SHA256=$(openssl x509 -noout -fingerprint -sha256 -in "$CERT_FILE" | awk -F= '{print $2}' | tr -d ':[:space:]' | tr '[:upper:]' '[:lower:]')

# Try tuning UDP buffers (silently ignored in unprivileged PRoot)
sysctl -w net.core.rmem_max=16777216 net.core.wmem_max=16777216 >/dev/null 2>&1 || true

# --- Write Xray Hysteria2 Config ---
cat > "$CONFIG_PATH" << JSON
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "tag": "hy2-in",
      "listen": "0.0.0.0",
      "port": ${SERVER_PORT},
      "protocol": "hysteria",
      "settings": {
        "version": 2,
        "users": [
          {
            "auth": "${AUTH_PASSWORD}",
            "level": 0,
            "email": "nour"
          }
        ]
      },
      "sniffing": {
        "enabled": true,
        "destOverride": [
          "http",
          "tls",
          "quic"
        ]
      },
      "streamSettings": {
        "network": "hysteria",
        "security": "tls",
        "tlsSettings": {
          "alpn": [
            "h3"
          ],
          "certificates": [
            {
              "certificateFile": "${CERT_FILE}",
              "keyFile": "${KEY_FILE}"
            }
          ]
        },
        "hysteriaSettings": {
          "version": 2,
          "udpIdleTimeout": 60
        }${FINALMASK_JSON}
      }
    }
  ],
  "outbounds": [
    {
      "tag": "direct",
      "protocol": "freedom",
      "streamSettings": {
        "sockopt": {
          "domainStrategy": "UseIPv4v6",
          "tcpNoDelay": true,
          "tcpKeepAliveInterval": 30
        }
      }
    }
  ]
}
JSON

echo "Validating configuration..."
if ! "$XRAY_BIN" run -test -c "$CONFIG_PATH" > /dev/null 2>&1; then
    echo "❌ Config validation failed, aborting."
    "$XRAY_BIN" run -test -c "$CONFIG_PATH"
    exit 1
fi

OBFS_QUERY=""
if [ "$ENABLE_OBFS" -eq 1 ]; then
    OBFS_QUERY="&obfs=salamander&obfs-password=${OBFS_PASSWORD}"
fi

echo "=========================================================="
echo " ✅ Hysteria2 Link (v2rayNG / v2rayN / Happ / Official Hy2):"
echo ""
echo "hysteria2://${AUTH_PASSWORD}@${URI_HOST}:${SERVER_PORT}/?sni=${SNI}&alpn=h3&pinSHA256=${CERT_SHA256}${OBFS_QUERY}#Nour-Hy2-${SERVER_PORT}"
echo ""
echo " ✅ Hysteria2 Link (OneXray / libXray pcs pinning):"
echo ""
echo "hysteria2://${AUTH_PASSWORD}@${URI_HOST}:${SERVER_PORT}/?sni=${SNI}&alpn=h3&pcs=${CERT_SHA256}${OBFS_QUERY}#Nour-Hy2-Xray-${SERVER_PORT}"
echo ""
echo " ✅ Hysteria2 Link (sing-box / Hiddify / Shadowrocket / V2Box):"
echo ""
echo "hy2://${AUTH_PASSWORD}@${URI_HOST}:${SERVER_PORT}/?sni=${SNI}&alpn=h3&insecure=1${OBFS_QUERY}#Nour-Hy2-Compat-${SERVER_PORT}"
echo ""
echo " 📋 Cert SHA-256 (pinSHA256): ${CERT_SHA256}"
echo "=========================================================="

echo "Stopping any existing Xray process..."
pkill -f "$XRAY_BIN run" 2>/dev/null || true
sleep 1

echo "Starting Xray with nohup..."
nohup "$XRAY_BIN" run -c "$CONFIG_PATH" > "$XRAY_LOG" 2>&1 &
sleep 1

if pgrep -f "$XRAY_BIN run" > /dev/null; then
    echo "✅ Xray Hysteria2 is up and running in background on UDP/${SERVER_PORT}."
else
    echo "⚠️ Process failed to stay alive. Log output:"
    cat "$XRAY_LOG" 2>/dev/null || true
    echo "Test manually with: $XRAY_BIN run -c $CONFIG_PATH"
fi
EOF
}

echo "Generating proxy script..."
generate_nrnet "$NRNET_SCRIPT"
chmod +x "$NRNET_SCRIPT"

echo " ╔══════════════════════════════════════════╗"
echo " ║            ✅ SETUP COMPLETE             ║"
echo " ╠══════════════════════════════════════════╣"
echo "Script By Nour Elden (Xray Hysteria2 Edition)"
echo "Done (s)! For help, type help"
echo "Usage:"
echo "bash $NRNET_SCRIPT"
echo " ╚══════════════════════════════════════════╝"
