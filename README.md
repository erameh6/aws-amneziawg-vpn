# aws-amneziawg-vpn

**A DPI-resistant self-hosted VPN on AWS EC2 — WireGuard's speed, with obfuscation that survives Russian/Iranian/Chinese deep-packet inspection.**

This is the censorship-resistant sibling of a plain WireGuard setup. [AmneziaWG](https://github.com/amnezia-vpn/amneziawg-linux-kernel-module) is a fork of WireGuard that adds junk packets, randomized packet headers, and variable padding so that DPI systems can't fingerprint the traffic as a VPN. Standard WireGuard has a fixed, recognizable handshake signature that Russia's TSPU equipment detects and throttles — which is the classic cause of "handshake succeeds, keepalives pass, but browsing dies." AmneziaWG breaks that signature while keeping WireGuard's kernel-speed performance and near-identical config format.

```
 ┌──────────────┐   obfuscated UDP (looks like noise, not a VPN)   ┌──────────────────────┐
 │ Phone/Laptop ├────────────────────────────────────────────────▶│  EC2 "awg-vpn"       │──▶ Internet
 │ AmneziaWG app│         Jc/Jmin/Jmax junk + H1-H4 headers        │  Elastic IP (fixed)  │
 └──────────────┘                                                  │  NAT / exit node     │
                                                                   └──────────────────────┘
    Behind TSPU/DPI                                                  Websites see this IP
```

**When to use this instead of plain WireGuard:** you're on a network that blocks or throttles WireGuard — Russia (especially mobile carriers: MTS, MegaFon, Beeline, Tele2), Iran, China, Turkmenistan, or any corporate/campus DPI filter. On an unrestricted network, plain WireGuard is simpler; use the `aws-wireguard-vpn` project.

**Cost & specs:** identical to plain WireGuard — t3.micro/t4g.micro, ~$10–12/month. The one extra requirement is that AmneziaWG builds a **kernel module via DKMS**, so the instance needs matching kernel headers (the setup script handles this).

---

## Important notes before you start

- **Client app is different:** you need the **AmneziaWG** app (not the standard WireGuard app) on your phone/laptop, because only it understands the obfuscation parameters. Available for [Android](https://play.google.com/store/apps/details?id=org.amnezia.awg), iOS, Windows, macOS, Linux.
- **Server and client obfuscation params must match** — except `Jc`, `Jmin`, `Jmax`, which may differ per peer. The scripts generate a matched set automatically and bake identical values into every client config.
- **This does not change the exit IP story:** you still exit from your AWS datacenter IP. AmneziaWG hides *that you're using a VPN*; it doesn't give you a residential IP. (Combine with the `home-exit-vpn` approach if you need both.)
- **Kernel updates can break the module.** If the VPN dies after `apt upgrade` + reboot, the kernel changed and DKMS needs to rebuild — re-run `setup-server.sh`, it's idempotent and rebuilds the module.

---

## Step 1 — Launch the EC2 instance

Identical to a standard setup:

1. EC2 → **Launch instance**, name `awg-vpn`
2. Region = where you want to appear
3. AMI: **Ubuntu Server 24.04 LTS**
4. Type: `t3.micro` (x86) or `t4g.micro` (ARM)
5. Key pair: create/download
6. Security group `awg-vpn-sg`:

   | Type | Protocol | Port | Source |
   |---|---|---|---|
   | Custom UDP | UDP | 51820 | 0.0.0.0/0 |
   | SSH | TCP | 22 | My IP |

   > Tip: some Russian carriers shape all UDP except destination port 443 (assuming it's QUIC). If your first attempt struggles, you can re-run setup with `WG_PORT=443` and open UDP 443 instead — see Step 5.
7. Storage 8 GB gp3 → **Launch**

## Step 2 — Attach a fixed IP

1. EC2 → **Elastic IPs → Allocate → Associate** → `awg-vpn`
2. This is `VPN_IP` below.

## Step 3 — Install the AmneziaWG server

```bash
ssh -i awg-vpn-key.pem ubuntu@VPN_IP

git clone https://github.com/YOUR_USERNAME/aws-amneziawg-vpn.git
cd aws-amneziawg-vpn
sudo bash scripts/setup-server.sh
```

The script: adds the Amnezia PPA (key pinned by fingerprint), installs the kernel module + tools via DKMS, installs matching kernel headers, enables forwarding + NAT, generates the server keypair **and a valid random obfuscation profile**, writes `/etc/amnezia/amneziawg/awg0.conf`, and starts `awg-quick@awg0` on boot. It prints the obfuscation profile — every client will reuse it.

> If DKMS fails to build, it's almost always missing headers for a just-upgraded kernel. The script installs `linux-headers-$(uname -r)`; if you upgraded the kernel and haven't rebooted, reboot first, then re-run.

## Step 4 — Add your devices

```bash
sudo bash scripts/add-client.sh phone
```

Prints a QR code + a `.conf` — import it into the **AmneziaWG** app (Add tunnel → scan QR). The config already contains the matched `Jc/Jmin/Jmax/S1/S2/H1–H4` values, so it just works.

Connect, then check `https://ifconfig.me` → your Elastic IP. Since browsing was your failure point, also confirm a real page loads, not just the IP check.

Remove a device: `sudo bash scripts/remove-client.sh phone`

## Step 5 — If it still gets blocked (Russian mobile carrier escalation)

Enforcement varies by carrier and month. In rough order of effort:

1. **Set client MTU to 1280** (in the AmneziaWG app, Interface section). Fixes fragmentation black holes — try this first, it's free.
2. **Move to UDP 443.** Re-run on the server: `sudo WG_PORT=443 bash scripts/setup-server.sh`, add inbound UDP 443 to the security group, and re-issue client configs (`add-client.sh`). Helps against port-based UDP shaping.
3. **Regenerate the obfuscation profile** if a specific fingerprint got flagged: `sudo bash scripts/setup-server.sh --new-obfuscation` then re-issue clients.
4. **Try mobile vs Wi-Fi** — if it works on one, the other's carrier is the blocker, not your server.

The scripts use conservative, widely-working AWG 2.x defaults. If your specific carrier (e.g. MegaFon in some regions) needs tuned values, the parameter constraints are documented in `configs/obfuscation-notes.md`.

---

## Operations

| Task | Command |
|---|---|
| Show peers / handshakes | `sudo awg show` |
| Service status | `sudo systemctl status awg-quick@awg0` |
| Restart | `sudo systemctl restart awg-quick@awg0` |
| Verify module loaded | `lsmod \| grep amneziawg` |
| List clients | `ls /etc/amnezia/amneziawg/clients/` |

## Migrating your existing wg0 box

You do **not** need a new instance. On your current WireGuard server, AmneziaWG installs alongside; just run `setup-server.sh` from this repo — it creates `awg0` on the same UDP port and you switch clients to the AmneziaWG app. You can leave `wg0` stopped (`sudo systemctl disable --now wg-quick@wg0`) to free the port.

## Security notes

- `.gitignore` blocks `*.key`, `*.pem`, `clients/`, and live `awg0.conf`.
- The obfuscation profile is a secret-ish shared parameter — treat generated configs like keys; don't post them publicly.
- Keep the box patched, but know a kernel bump means a DKMS rebuild (re-run setup).

## Credits & license

Built on [AmneziaWG](https://github.com/amnezia-vpn) by the Amnezia VPN project (open-source anti-censorship tooling). This repo is MIT-licensed automation around it.
