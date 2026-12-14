#!/bin/bash

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NRNET_SCRIPT="${SCRIPT_DIR}/nrnet.sh"

DEP_LOCK_FILE="/etc/os_deps_installed"

if [ ! -f "$DEP_LOCK_FILE" ]; then
    echo "--- First Time Setup: Updating & Installing Dependencies ---"
    apt-get update -y
    apt-get install -y curl wget sudo nano tmate python3-minimal ca-certificates unzip
    touch "$DEP_LOCK_FILE"
    echo "Dependencies installed."
else
    echo "--- System Setup: Dependencies already installed. Skipping. ---"
fi

generate_nrnet() {
    local TARGET="$1"
    cat << 'EOF' > "$TARGET"
#!/bin/bash

REALITY_ONLY=0
ENABLE_REALITY=0
REALITY_COUNT=""
SHARED_SNI=""
ARG_PORTS=()
ARG_SNIS=()

clean_sni() {
    echo "$1" | tr -d '[:space:]' | sed -E 's#^[Hh][Tt][Tt][Pp][Ss]?://##; s#/.*$##; s#:[0-9]+$##'
}

is_pos_int() {
    echo "$1" | grep -qE '^[0-9]+$' && [ "$1" -ge 1 ]
}

is_valid_port() {
    local p
    p=$(echo "$1" | tr -d '[:space:]')
    echo "$p" | grep -qE '^[0-9]+$' && [ "$p" -ge 1 ] && [ "$p" -le 65535 ]
}

is_valid_sni() {
    [ -n "$1" ] && echo "$1" | grep -qE '^[a-zA-Z0-9-]+\.[a-zA-Z0-9.-]+$'
}

print_usage() {
    echo "Usage: bash $0                                                   (HTTP only)"
    echo "       bash $0 [count] [port1 sni1 port2 sni2 ...]               (HTTP + Reality XHTTP)"
    echo "       bash $0 [count] [shared_sni] [port1 port2 ...]            (HTTP + Reality XHTTP)"
    echo "       bash $0 [shared_sni]                                      (HTTP + Reality XHTTP)"
    echo "       bash $0 -rl [shared_sni]                                  (Reality XHTTP only on SERVER_PORT)"
    echo "       bash $0 -rl [count] [port1 sni1 port2 sni2 ...]           (Reality XHTTP only: SERVER_PORT + count)"
    echo "       bash $0 -rl [count] [shared_sni] [port1 port2 ...]        (Reality XHTTP only: SERVER_PORT + count)"
    echo "       bash $0 -rl [shared_sni] [count]                          (Reality XHTTP only: SERVER_PORT + count)"
    echo "Examples:"
    echo "  bash $0"
    echo "  bash $0 3"
    echo "  bash $0 3 playstation.net"
    echo "  bash $0 3 25563 playstation.net 8443 www.microsoft.com 2053 www.cloudflare.com"
    echo "  bash $0 3 playstation.net 25563 8443 2053"
    echo "  bash $0 -rl"
    echo "  bash $0 -rl 1"
    echo "  bash $0 -rl 2 25563 playstation.net 8443 www.microsoft.com"
    echo "  bash $0 -rl 2 playstation.net 25563 8443"
}

install_xray() {
    local arch xray_arch tmp_dir zip_path download_url
    arch="$(uname -m)"
    case "$arch" in
        i386|i686) xray_arch="32" ;;
        x86_64|amd64) xray_arch="64" ;;
        armv6l) xray_arch="arm32-v6" ;;
        armv7l|armv7|armv8l) xray_arch="arm32-v7a" ;;
        aarch64|arm64) xray_arch="arm64-v8a" ;;
        riscv64) xray_arch="riscv64" ;;
        s390x) xray_arch="s390x" ;;
        *)
            echo "❌ Unsupported architecture for Xray-core: $arch"
            exit 1
            ;;
    esac

    if ! command -v unzip >/dev/null 2>&1 && ! python3 -c "import zipfile" >/dev/null 2>&1; then
        echo "Installing unzip..."
        apt-get update -y && apt-get install -y unzip
    fi

    tmp_dir="$(mktemp -d)"
    zip_path="${tmp_dir}/xray.zip"
    download_url="https://github.com/XTLS/Xray-core/releases/latest/download/Xray-linux-${xray_arch}.zip"

    echo "Installing/Updating Xray-core (latest stable for ${xray_arch})..."
    if ! curl -fsSL -o "$zip_path" "$download_url"; then
        echo "❌ Failed to download Xray-core from $download_url"
        rm -rf "$tmp_dir"
        exit 1
    fi

    if command -v unzip >/dev/null 2>&1; then
        unzip -qo "$zip_path" -d "$tmp_dir"
    else
        python3 -c "import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "$zip_path" "$tmp_dir"
    fi

    if [ ! -f "${tmp_dir}/xray" ]; then
        echo "❌ Xray binary not found in archive."
        rm -rf "$tmp_dir"
        exit 1
    fi

    install -m 755 "${tmp_dir}/xray" /usr/local/bin/xray
    mkdir -p /usr/local/share/xray
    [ -f "${tmp_dir}/geoip.dat" ] && install -m 644 "${tmp_dir}/geoip.dat" /usr/local/share/xray/geoip.dat
    [ -f "${tmp_dir}/geosite.dat" ] && install -m 644 "${tmp_dir}/geosite.dat" /usr/local/share/xray/geosite.dat
    rm -rf "$tmp_dir"

    /usr/local/bin/xray version | head -n 1 || true
}

POS_ARGS=()
for arg in "$@"; do
    if [ "$arg" = "-rl" ]; then
        REALITY_ONLY=1
    else
        POS_ARGS+=("$arg")
    fi
done
if [ "${#POS_ARGS[@]}" -gt 0 ]; then
    set -- "${POS_ARGS[@]}"
else
    set --
fi

if [ "$REALITY_ONLY" -eq 1 ] || [ "$#" -ge 1 ]; then
    ENABLE_REALITY=1
fi

if [ "$#" -eq 1 ]; then
    if is_pos_int "$1"; then
        REALITY_COUNT="$1"
    else
        CLEAN_ARG=$(clean_sni "$1")
        if is_valid_sni "$CLEAN_ARG"; then
            SHARED_SNI="$CLEAN_ARG"
        else
            echo "❌ Invalid argument: $1"
            print_usage
            exit 1
        fi
    fi
elif [ "$#" -ge 2 ]; then
    if [ "$#" -eq 2 ] && ! is_pos_int "$1" && is_pos_int "$2"; then
        CLEAN_ARG=$(clean_sni "$1")
        if is_valid_sni "$CLEAN_ARG"; then
            SHARED_SNI="$CLEAN_ARG"
            REALITY_COUNT="$2"
        else
            echo "❌ Invalid argument: $1"
            print_usage
            exit 1
        fi
    else
        if ! is_pos_int "$1"; then
            echo "❌ Invalid Reality count: $1 (must be 1 or more)"
            print_usage
            exit 1
        fi
        REALITY_COUNT="$1"
        shift

        CLEAN_NEXT=$(clean_sni "$1")
        if ! is_valid_port "$1" && is_valid_sni "$CLEAN_NEXT"; then
            SHARED_SNI="$CLEAN_NEXT"
            shift
            if [ "$#" -gt "$REALITY_COUNT" ]; then
                echo "❌ Too many ports ($#) for Reality count ($REALITY_COUNT)."
                print_usage
                exit 1
            fi
            idx=1
            while [ "$#" -gt 0 ]; do
                P_CLEAN=$(echo "$1" | tr -d '[:space:]')
                if ! is_valid_port "$P_CLEAN"; then
                    echo "❌ Invalid port argument: $1 (expected port 1-65535)"
                    print_usage
                    exit 1
                fi
                ARG_PORTS[$idx]="$P_CLEAN"
                idx=$((idx + 1))
                shift
            done
        else
            idx=1
            while [ "$#" -gt 0 ]; do
                if [ "$idx" -gt "$REALITY_COUNT" ]; then
                    echo "❌ Too many port/SNI arguments for Reality count ($REALITY_COUNT)."
                    print_usage
                    exit 1
                fi
                P_CLEAN=$(echo "$1" | tr -d '[:space:]')
                if ! is_valid_port "$P_CLEAN"; then
                    echo "❌ Invalid port argument for Reality #$idx: $1 (expected port 1-65535)"
                    print_usage
                    exit 1
                fi
                ARG_PORTS[$idx]="$P_CLEAN"
                shift

                if [ "$#" -gt 0 ]; then
                    CLEAN_MAYBE_SNI=$(clean_sni "$1")
                    if ! is_valid_port "$1" && is_valid_sni "$CLEAN_MAYBE_SNI"; then
                        ARG_SNIS[$idx]="$CLEAN_MAYBE_SNI"
                        shift
                    fi
                fi
                idx=$((idx + 1))
            done
        fi
    fi
fi

DEFAULT_SNI="playstation.net"
CLIENT_UUID="34452b02-3c1f-50ed-8bf0-1d840deafd4e"

# Static Reality X25519 keypair (same for all inbounds & runs)
REALITY_PRIV_KEY="WFa3zcWPgdE9t8GvtHg1gKgRdksCs4s9CBjLSfrgEEs"
REALITY_PUB_KEY="BKquXLXaybmPYfJjwdcAZU8dEIl95jLQ2NbdcKlBH1A"

if [ "$REALITY_ONLY" -eq 1 ]; then
    echo "---[ Xray VLESS Reality (XHTTP) Only Startup Script (PRoot) ]---"
    echo "✅ Server Mode: VLESS Reality (XHTTP) Only (No HTTP)"
    echo "✅ Static Reality Public Key (pbk): $REALITY_PUB_KEY"
elif [ "$ENABLE_REALITY" -eq 1 ]; then
    echo "---[ sing-box HTTP & Xray VLESS Reality (XHTTP) Startup Script (PRoot) ]---"
    echo "✅ Server Mode: VLESS + TCP HTTP/1.1 (Accepts ANY Host) + VLESS Reality (XHTTP)"
    echo "✅ Static Reality Public Key (pbk): $REALITY_PUB_KEY"
else
    echo "---[ sing-box VLESS + TCP HTTP Startup Script (PRoot) ]---"
    echo "✅ Server Mode: VLESS + TCP HTTP/1.1 (Accepts ANY Host)"
fi
echo "✅ Default Link SNI/Host: $DEFAULT_SNI"
echo "✅ Static UUID: $CLIENT_UUID"

CONFIG_DIR="/etc/sing-box"
CONFIG_PATH="${CONFIG_DIR}/config.json"
XRAY_BIN="/usr/local/bin/xray"
XRAY_CONFIG_DIR="/etc/xray"
XRAY_CONFIG_PATH="${XRAY_CONFIG_DIR}/config.json"

if [ "$REALITY_ONLY" -eq 0 ]; then
    mkdir -p "$CONFIG_DIR"
    echo "Installing/Updating sing-box (latest stable)..."
    curl -fsSL https://sing-box.app/install.sh | sh
    sing-box version | head -n 1 || true
fi

if [ "$ENABLE_REALITY" -eq 1 ]; then
    mkdir -p "$XRAY_CONFIG_DIR"
    install_xray
fi

if [ -z "${SERVER_PORT:-}" ]; then
    if [ "$REALITY_ONLY" -eq 1 ]; then
        read -rp "SERVER_PORT (Recommended 443) [443]: " SERVER_PORT
        SERVER_PORT=${SERVER_PORT:-443}
    else
        read -rp "SERVER_PORT (Recommended 80) [80]: " SERVER_PORT
        SERVER_PORT=${SERVER_PORT:-80}
    fi
fi
while ! is_valid_port "$SERVER_PORT"; do
    echo "❌ Invalid port. Enter a number between 1 and 65535:"
    read -rp "SERVER_PORT: " SERVER_PORT
done
SERVER_PORT=$(echo "$SERVER_PORT" | tr -d '[:space:]')
echo "✅ Using Port: $SERVER_PORT"

REALITY_PORTS=()
REALITY_SNIS=()

if [ "$REALITY_ONLY" -eq 1 ]; then
    SERVER_R_SNI="${SHARED_SNI:-$DEFAULT_SNI}"
    REALITY_PORTS+=("$SERVER_PORT")
    REALITY_SNIS+=("$SERVER_R_SNI")
    echo "✅ Reality XHTTP (SERVER_PORT) -> Port: $SERVER_PORT | SNI: $SERVER_R_SNI | pbk: $REALITY_PUB_KEY"
fi

if [ "$ENABLE_REALITY" -eq 1 ]; then
    if [ -z "$REALITY_COUNT" ]; then
        if [ "$REALITY_ONLY" -eq 1 ]; then
            REALITY_COUNT=0
        else
            echo ""
            read -rp "How many Reality inbounds to create (1 or more)? [1]: " REALITY_COUNT
            REALITY_COUNT=${REALITY_COUNT:-1}
            while ! is_pos_int "$REALITY_COUNT"; do
                echo "❌ Invalid number. Enter a positive integer (1 or more):"
                read -rp "How many Reality inbounds to create (1 or more)? [1]: " REALITY_COUNT
                REALITY_COUNT=${REALITY_COUNT:-1}
            done
        fi
    else
        if [ "$REALITY_ONLY" -eq 1 ]; then
            echo "✅ Creating $REALITY_COUNT additional Reality XHTTP inbound(s) (Total: $((REALITY_COUNT + 1)))"
        else
            echo "✅ Creating $REALITY_COUNT Reality XHTTP inbound(s)"
        fi
    fi

    if [ -n "$SHARED_SNI" ] && [ "$REALITY_COUNT" -ge 1 ]; then
        echo "✅ Using shared Reality SNI: $SHARED_SNI"
    fi

    USED_PORTS=("$SERVER_PORT")

    for (( i=1; i<=REALITY_COUNT; i++ )); do
        echo ""
        echo "--- Reality XHTTP Inbound #$i ---"
        DEFAULT_R_PORT=""
        if [ "$i" -eq 1 ] && [ "$SERVER_PORT" != "443" ]; then
            DEFAULT_R_PORT="443"
        fi

        PRESET_PORT="${ARG_PORTS[$i]:-}"
        while true; do
            if [ -n "$PRESET_PORT" ]; then
                R_PORT="$PRESET_PORT"
                PRESET_PORT=""
            else
                if [ -n "$DEFAULT_R_PORT" ]; then
                    read -rp "Reality #$i Port [$DEFAULT_R_PORT]: " R_PORT
                    R_PORT=${R_PORT:-$DEFAULT_R_PORT}
                else
                    read -rp "Reality #$i Port: " R_PORT
                fi
                R_PORT=$(echo "$R_PORT" | tr -d '[:space:]')
            fi

            if ! is_valid_port "$R_PORT"; then
                echo "❌ Invalid port. Enter a number between 1 and 65535."
                continue
            fi

            PORT_CONFLICT=0
            for used in "${USED_PORTS[@]}"; do
                if [ "$R_PORT" = "$used" ]; then
                    PORT_CONFLICT=1
                    break
                fi
            done
            if [ "$PORT_CONFLICT" -eq 1 ]; then
                echo "❌ Port $R_PORT is already in use by another inbound. Choose a different port."
                DEFAULT_R_PORT=""
                continue
            fi
            break
        done
        USED_PORTS+=("$R_PORT")

        if [ -n "${ARG_SNIS[$i]:-}" ]; then
            R_SNI="${ARG_SNIS[$i]}"
        elif [ -n "$SHARED_SNI" ]; then
            R_SNI="$SHARED_SNI"
        else
            while true; do
                read -rp "Reality #$i SNI (e.g. playstation.net) [playstation.net]: " R_SNI
                R_SNI=${R_SNI:-playstation.net}
                R_SNI=$(clean_sni "$R_SNI")
                if ! is_valid_sni "$R_SNI"; then
                    echo "❌ Invalid SNI domain. Enter a valid hostname (e.g. playstation.net)."
                    continue
                fi
                break
            done
        fi

        REALITY_PORTS+=("$R_PORT")
        REALITY_SNIS+=("$R_SNI")

        echo "✅ Reality XHTTP #$i -> Port: $R_PORT | SNI: $R_SNI | pbk: $REALITY_PUB_KEY"
    done
fi

SERVER_IP=$(curl -fs4 ifconfig.me || curl -fs4 api.ipify.org)

if [ "$REALITY_ONLY" -eq 0 ]; then
    cat << JSON > "$CONFIG_PATH"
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

    echo "Validating sing-box configuration..."
    if ! sing-box check -c "$CONFIG_PATH"; then
        echo "❌ sing-box config validation failed, aborting."
        exit 1
    fi
fi

if [ "$ENABLE_REALITY" -eq 1 ]; then
    {
        cat << JSON
{
  "log": {
    "loglevel": "none"
  },
  "inbounds": [
JSON

        FIRST_XRAY_INBOUND=1
        for (( idx=0; idx<${#REALITY_PORTS[@]}; idx++ )); do
            R_NUM=$((idx + 1))
            R_PORT="${REALITY_PORTS[$idx]}"
            R_SNI="${REALITY_SNIS[$idx]}"
            COMMA=","
            if [ "$FIRST_XRAY_INBOUND" -eq 1 ]; then
                COMMA=""
                FIRST_XRAY_INBOUND=0
            fi
            cat << JSON
    ${COMMA}{
      "tag": "vless-reality-${R_NUM}",
      "listen": "0.0.0.0",
      "port": ${R_PORT},
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "${CLIENT_UUID}",
            "flow": ""
          }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "xhttp",
        "xhttpSettings": {
          "path": "/",
          "mode": "auto"
        },
        "security": "reality",
        "realitySettings": {
          "show": false,
          "target": "dl.google.com:443",
          "xver": 0,
          "serverNames": [
            "${R_SNI}"
          ],
          "privateKey": "${REALITY_PRIV_KEY}",
          "shortIds": [
            ""
          ]
        }
      }
    }
JSON
        done

        cat << JSON
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "tag": "direct"
    }
  ]
}
JSON
    } > "$XRAY_CONFIG_PATH"

    export XRAY_LOCATION_ASSET=/usr/local/share/xray
    echo "Validating Xray configuration..."
    if ! "$XRAY_BIN" run -test -c "$XRAY_CONFIG_PATH"; then
        echo "❌ Xray config validation failed, aborting."
        exit 1
    fi
fi

echo "Stopping any existing sing-box / xray processes..."
pkill -f "sing-box run" 2>/dev/null || true
pkill -f "xray run" 2>/dev/null || true
sleep 1

if [ "$REALITY_ONLY" -eq 0 ]; then
    echo "Starting sing-box with nohup..."
    nohup sing-box run -c "$CONFIG_PATH" > /dev/null 2>&1 &
    sleep 1

    if pgrep -f "sing-box run" > /dev/null; then
        echo "sing-box is up and running in background."
    else
        echo "⚠️ sing-box failed to stay alive. Test manually with: sing-box run -c $CONFIG_PATH"
    fi
fi

if [ "$ENABLE_REALITY" -eq 1 ]; then
    echo "Starting xray with nohup..."
    export XRAY_LOCATION_ASSET=/usr/local/share/xray
    nohup "$XRAY_BIN" run -c "$XRAY_CONFIG_PATH" > /dev/null 2>&1 &
    sleep 1

    if pgrep -f "xray run" > /dev/null; then
        echo "xray is up and running in background."
    else
        echo "⚠️ xray failed to stay alive. Test manually with: $XRAY_BIN run -c $XRAY_CONFIG_PATH"
    fi
fi

echo ""
echo "=========================================================="
if [ "$REALITY_ONLY" -eq 0 ]; then
    echo ""
    echo "vless://${CLIENT_UUID}@${SERVER_IP}:${SERVER_PORT}?encryption=none&security=none&type=http&host=${DEFAULT_SNI}&sni=${DEFAULT_SNI}&path=%2F#Nr-${SERVER_PORT}"
fi
if [ "$ENABLE_REALITY" -eq 1 ]; then
    for (( idx=0; idx<${#REALITY_PORTS[@]}; idx++ )); do
        R_PORT="${REALITY_PORTS[$idx]}"
        R_SNI="${REALITY_SNIS[$idx]}"
        echo ""
        echo "vless://${CLIENT_UUID}@${SERVER_IP}:${R_PORT}?encryption=none&security=reality&sni=${R_SNI}&fp=chrome&pbk=${REALITY_PUB_KEY}&type=xhttp&path=%2F&mode=auto#Nr-${R_SNI}-${R_PORT}"
    done
fi
echo ""
echo "=========================================================="
EOF
}

echo "Generating proxy script..."
generate_nrnet "$NRNET_SCRIPT"
chmod +x "$NRNET_SCRIPT"

echo " ╔══════════════════════════════════════════╗"
echo " ║            ✅ SETUP COMPLETE             ║"
echo " ╠══════════════════════════════════════════╣"
echo "Script By nour dalal"
echo "Done (s)! Run with:"
echo "bash $NRNET_SCRIPT"
echo " ╚══════════════════════════════════════════╝"
