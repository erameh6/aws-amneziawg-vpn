#!/usr/bin/env bash
# add-client.sh — run on the EC2 instance as root.
# Provisions a device for AmneziaWG: keypair, live registration, obfuscated
# client config + QR code. Import into the AmneziaWG app (not WireGuard).
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Run with sudo."; exit 1; }
[[ $# -eq 1 ]] || { echo "Usage: sudo $0 <client-name>   e.g. sudo $0 phone"; exit 1; }

NAME="$1"
AWG_DIR=/etc/amnezia/amneziawg
AWG_CONF=$AWG_DIR/awg0.conf
CLIENTS_DIR=$AWG_DIR/clients
DNS=1.1.1.1

[[ -f $AWG_DIR/server_public.key ]] || { echo "Server not set up. Run setup-server.sh first."; exit 1; }
[[ -f $AWG_DIR/obfuscation.env ]]   || { echo "Missing obfuscation profile. Re-run setup-server.sh."; exit 1; }
[[ ! -f $CLIENTS_DIR/$NAME.conf ]]  || { echo "Client '$NAME' already exists. Remove it first or pick another name."; exit 1; }

mkdir -p "$CLIENTS_DIR"; umask 077
# shellcheck disable=SC1090
source "$AWG_DIR/obfuscation.env"

SERVER_IP=$(curl -s --max-time 5 http://checkip.amazonaws.com || true)
[[ -n "$SERVER_IP" ]] || read -rp "Could not auto-detect public IP. Enter Elastic IP: " SERVER_IP
SERVER_PUB=$(cat $AWG_DIR/server_public.key)
WG_PORT=$(grep -oP '^ListenPort = \K[0-9]+' "$AWG_CONF")

# Next free tunnel IP 10.66.66.2-250
LAST=$(grep -oP 'AllowedIPs = 10\.66\.66\.\K[0-9]+(?=/32)' "$AWG_CONF" | sort -n | tail -1 || true)
if [[ -z "${LAST:-}" ]]; then NEXT=2; else NEXT=$((LAST + 1)); fi
[[ $NEXT -le 250 ]] || { echo "Address pool exhausted."; exit 1; }
CLIENT_IP="10.66.66.$NEXT"

awg genkey | tee "$CLIENTS_DIR/$NAME.key" | awg pubkey > "$CLIENTS_DIR/$NAME.pub"
CLIENT_PRIV=$(cat "$CLIENTS_DIR/$NAME.key")
CLIENT_PUB=$(cat "$CLIENTS_DIR/$NAME.pub")

# Persist + register live (no restart)
cat >> "$AWG_CONF" <<EOF

[Peer]
# client: $NAME
PublicKey = $CLIENT_PUB
AllowedIPs = $CLIENT_IP/32
EOF
awg set awg0 peer "$CLIENT_PUB" allowed-ips "$CLIENT_IP/32"

# Client config must carry the SAME obfuscation params as the server
CLIENT_CONF="$CLIENTS_DIR/$NAME.conf"
cat > "$CLIENT_CONF" <<EOF
[Interface]
Address = $CLIENT_IP/32
PrivateKey = $CLIENT_PRIV
DNS = $DNS
Jc = $Jc
Jmin = $Jmin
Jmax = $Jmax
S1 = $S1
S2 = $S2
H1 = $H1
H2 = $H2
H3 = $H3
H4 = $H4

[Peer]
PublicKey = $SERVER_PUB
Endpoint = $SERVER_IP:$WG_PORT
AllowedIPs = 0.0.0.0/0
PersistentKeepalive = 25
EOF

echo "============================================================"
echo " Client '$NAME' created ($CLIENT_IP)."
echo " Import this into the AmneziaWG app (NOT the WireGuard app):"
echo "------------------------------------------------------------"
cat "$CLIENT_CONF"
echo "------------------------------------------------------------"
qrencode -t ansiutf8 < "$CLIENT_CONF"
echo " Saved at: $CLIENT_CONF"
echo "============================================================"
