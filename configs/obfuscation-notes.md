# AmneziaWG obfuscation parameters

The server and every client must share identical values for **all** of these
**except Jc, Jmin, Jmax**, which may differ per peer. `setup-server.sh` generates
one valid set and `add-client.sh` copies it into each client config, so you
normally never touch these by hand.

## Constraints (basis: MTU 1280)

| Param | Meaning | Rule | Recommended |
|-------|---------|------|-------------|
| Jc    | junk packet count            | 1–128 | 4–12 |
| Jmin  | min junk packet size         | Jmin < Jmax, < 1280 | 8 |
| Jmax  | max junk packet size         | Jmin < Jmax ≤ 1280 | 80 |
| S1    | init packet junk size        | ≤ 1132, and S1+56 ≠ S2 | 15–150 |
| S2    | response packet junk size    | ≤ 1188 | 15–150 |
| H1–H4 | header markers (4 values)    | all unique | 5 – 2147483647 |

## Russian mobile-carrier tuning (escalation)

Default AWG 2.x params work on most wired/home connections and many mobile ones.
If a specific carrier still throttles:

1. Set client **MTU = 1280** first (fixes fragmentation, not DPI).
2. Move the server to **UDP 443** (`sudo WG_PORT=443 bash scripts/setup-server.sh`)
   — beats port-based UDP shaping that exempts QUIC on 443.
3. Regenerate params if a fingerprint got flagged:
   `sudo bash scripts/setup-server.sh --new-obfuscation` then re-issue clients.
4. Newest AWG 2.x adds I1–I5 "concealment packets" that imitate real protocols;
   some Tele2/MegaFon regions have needed these. If steps 1–3 fail, that's the
   next lever — check the upstream amneziawg docs for current I-parameter syntax,
   as it evolves.

Reported reality (net4people/bbs): low-traffic AmneziaWG tunnels can survive on
one IP for a long time under TSPU; very high-traffic ones on the same IP are more
likely to draw a block. Rotating the Elastic IP is the fallback if an IP gets burned.
