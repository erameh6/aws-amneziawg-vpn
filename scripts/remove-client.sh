#!/usr/bin/env bash
# remove-client.sh — run on the EC2 instance as root. Revokes a device.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Run with sudo."; exit 1; }
[[ $# -eq 1 ]] || { echo "Usage: sudo $0 <client-name>"; exit 1; }
NAME="$1"
AWG_DIR=/etc/amnezia/amneziawg
AWG_CONF=$AWG_DIR/awg0.conf
CLIENTS_DIR=$AWG_DIR/clients
[[ -f $CLIENTS_DIR/$NAME.pub ]] || { echo "Unknown client '$NAME'. Existing:"; ls "$CLIENTS_DIR" 2>/dev/null | sed 's/\..*//' | sort -u; exit 1; }
CLIENT_PUB=$(cat "$CLIENTS_DIR/$NAME.pub")
awg set awg0 peer "$CLIENT_PUB" remove || true
python3 - "$AWG_CONF" "$CLIENT_PUB" <<'PYEOF'
import sys
path, pub = sys.argv[1], sys.argv[2]
with open(path) as f:
    lines = f.read().split('\n')
out, i = [], 0
while i < len(lines):
    if lines[i].strip() == '[Peer]':
        j = i + 1; block = []
        while j < len(lines) and lines[j].strip() != '' and not lines[j].strip().startswith('['):
            block.append(lines[j]); j += 1
        if any(pub in b for b in block):
            if out and out[-1] == '': out.pop()
            i = j; continue
    out.append(lines[i]); i += 1
with open(path, 'w') as f:
    f.write('\n'.join(out))
PYEOF
rm -f "$CLIENTS_DIR/$NAME.key" "$CLIENTS_DIR/$NAME.pub" "$CLIENTS_DIR/$NAME.conf"
echo "Client '$NAME' revoked. Current peers:"; awg show awg0 peers
