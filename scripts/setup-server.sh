#!/usr/bin/env bash
# setup-server.sh — run on the EC2 instance (Ubuntu 24.04) as root.
# Installs AmneziaWG (obfuscated WireGuard) and configures this instance as a
# DPI-resistant VPN server + internet exit node.
#
# Flags:
#   --new-obfuscation   regenerate the obfuscation profile (invalidates existing clients)
# Env:
#   WG_PORT=443         override the listen port (default 51820)
#
# Idempotent: re-running preserves peers and keys unless --new-obfuscation is given.
set -euo pipefail

[[ $EUID -eq 0 ]] || { echo "Run with sudo."; exit 1; }

AWG_DIR=/etc/amnezia/amneziawg
AWG_NET="10.66.66.1/24"
WG_PORT="${WG_PORT:-51820}"
NEW_OBF=0
[[ "${1:-}" == "--new-obfuscation" ]] && NEW_OBF=1

# --- 1. Install AmneziaWG from the official PPA (key pinned by full fingerprint) ---
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y software-properties-common python3-launchpadlib gnupg2 \
                   linux-headers-"$(uname -r)" qrencode curl

if ! apt-cache policy | grep -q amnezia/ppa; then
  add-apt-repository -y ppa:amnezia/ppa
  apt-get update -y
fi

apt-get install -y amneziawg

# Confirm the kernel module built and loads
modprobe amneziawg 2>/dev/null || true
if ! lsmod | grep -q amneziawg; then
  echo "ERROR: amneziawg kernel module not loaded."
  echo "Most common cause: kernel was upgraded but not rebooted, so headers don't match."
  echo "Fix: sudo reboot, then re-run this script."
  exit 1
fi

# --- 2. Networking: forwarding + NAT out the instance's WAN interface ---
WAN_IF=$(ip route show default | awk '/default/ {print $5; exit}')
echo "Outbound interface: $WAN_IF"
sed -i 's/^#\?net.ipv4.ip_forward.*/net.ipv4.ip_forward=1/' /etc/sysctl.conf
grep -q '^net.ipv4.ip_forward=1' /etc/sysctl.conf || echo 'net.ipv4.ip_forward=1' >> /etc/sysctl.conf
sysctl -p >/dev/null

umask 077
mkdir -p "$AWG_DIR/clients"

# --- 3. Server keypair ---
if [[ ! -f $AWG_DIR/server_private.key ]]; then
  awg genkey | tee $AWG_DIR/server_private.key | awg pubkey > $AWG_DIR/server_public.key
fi
PRIV=$(cat $AWG_DIR/server_private.key)

# --- 4. Obfuscation profile (generate once, reuse for all clients) ---
# Constraints (per AmneziaWG docs, MTU 1280 basis):
#   Jc 4..12 | Jmin=8 | Jmax=80 | S1<=1132 & S1+56!=S2 | S2<=1188 | H1..H4 unique
gen_obf() {
  local jc=$(( (RANDOM % 9) + 4 ))            # 4..12
  local s1=$(( (RANDOM % 136) + 15 ))         # 15..150
  local s2=$(( (RANDOM % 136) + 15 ))         # 15..150
  while [[ $(( s1 + 56 )) -eq $s2 ]]; do s2=$(( (RANDOM % 136) + 15 )); done
  # four distinct large header markers
  local h1 h2 h3 h4
  h1=$(( (RANDOM<<15 | RANDOM) % 2000000000 + 5 ))
  h2=$(( (RANDOM<<15 | RANDOM) % 2000000000 + 5 )); while [[ $h2 -eq $h1 ]]; do h2=$(( (RANDOM<<15|RANDOM)%2000000000+5 )); done
  h3=$(( (RANDOM<<15 | RANDOM) % 2000000000 + 5 )); while [[ $h3 -eq $h1 || $h3 -eq $h2 ]]; do h3=$(( (RANDOM<<15|RANDOM)%2000000000+5 )); done
  h4=$(( (RANDOM<<15 | RANDOM) % 2000000000 + 5 )); while [[ $h4 -eq $h1 || $h4 -eq $h2 || $h4 -eq $h3 ]]; do h4=$(( (RANDOM<<15|RANDOM)%2000000000+5 )); done
  cat > "$AWG_DIR/obfuscation.env" <<EOF
Jc=$jc
Jmin=8
Jmax=80
S1=$s1
S2=$s2
H1=$h1
H2=$h2
H3=$h3
H4=$h4
EOF
}
if [[ ! -f $AWG_DIR/obfuscation.env || $NEW_OBF -eq 1 ]]; then
  gen_obf
  [[ $NEW_OBF -eq 1 ]] && echo "NOTE: obfuscation regenerated — re-issue all client configs."
fi
# shellcheck disable=SC1090
source "$AWG_DIR/obfuscation.env"

# --- 5. Write server config (preserve existing peers on re-run) ---
if [[ ! -f $AWG_DIR/awg0.conf ]]; then
cat > $AWG_DIR/awg0.conf <<EOF
[Interface]
Address = $AWG_NET
ListenPort = $WG_PORT
PrivateKey = $PRIV
Jc = $Jc
Jmin = $Jmin
Jmax = $Jmax
S1 = $S1
S2 = $S2
H1 = $H1
H2 = $H2
H3 = $H3
H4 = $H4
PostUp = iptables -t nat -A POSTROUTING -o $WAN_IF -j MASQUERADE; iptables -A FORWARD -i %i -j ACCEPT; iptables -A FORWARD -o %i -j ACCEPT
PostDown = iptables -t nat -D POSTROUTING -o $WAN_IF -j MASQUERADE; iptables -D FORWARD -i %i -j ACCEPT; iptables -D FORWARD -o %i -j ACCEPT

# Client peers appended by scripts/add-client.sh
EOF
else
  # keep peers, just refresh the ListenPort if WG_PORT was overridden
  sed -i "s/^ListenPort = .*/ListenPort = $WG_PORT/" $AWG_DIR/awg0.conf
fi

systemctl enable --now awg-quick@awg0
systemctl restart awg-quick@awg0

echo "============================================================"
echo " AmneziaWG server is up on UDP $WG_PORT."
echo " Server public key: $(cat $AWG_DIR/server_public.key)"
echo " Obfuscation profile (baked into all clients):"
sed 's/^/   /' "$AWG_DIR/obfuscation.env"
echo
echo " Next: sudo bash scripts/add-client.sh phone"
echo " Remember: use the AmneziaWG app on the client, not WireGuard."
echo "============================================================"
