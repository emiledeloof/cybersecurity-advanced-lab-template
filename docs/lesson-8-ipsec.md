# Lesson 8: IPsec site-to-site tunnel (manual keys)

**[→ How to test](#how-to-test)**

Answers to [lesson 8 theory](https://hogenttin.github.io/cybersecurity-advanced/lesson-8/theory/) and [lab](https://hogenttin.github.io/cybersecurity-advanced/lesson-8/lab/). Done on 2026-12-26. Files: [`ipsec/`](../ipsec/).

**Theory:** [Goal](#t1-goal-of-ipsec) · [SP/SA](#t2-how-it-works-sp-and-sa) · [Modes](#t3-transport-vs-tunnel-mode) · [AH](#t4-ah) · [ESP](#t5-esp) · [IKE](#t6-ike)
**Lab:** [Network](#l1-network) · [MitM](#l2-mitm-with-ettercap) · [One-way tunnel](#l3-one-way-tunnel) · [Both directions + firewall](#l4-both-directions-firewall-on) · [Decrypt](#l5-decrypting-in-wireshark) · [Weaknesses](#l6-weaknesses-of-this-setup) · [How to test](#how-to-test)

---

## Theory

### T1. Goal of IPsec
Securing traffic **at the IP layer (L3)**, transparently for every application:
- **confidentiality** (encryption)
- **integrity**
- **data-origin authentication**
- **anti-replay**

Typical use: site-to-site VPNs between routers/firewalls.

### T2. How it works: SP and SA
- **SP (Security Policy, in the SPD):** *which* traffic must be protected and how. A selector (src/dst subnet, protocol, direction `out`/`in`/`fwd`) + a template (ESP/AH, mode, tunnel endpoints). See: `ip xfrm policy`.
- **SA (Security Association, in the SAD):** the actual agreement for **one direction**: identified by **SPI** + destination + protocol, and holds the algorithms, keys, lifetime and sequence counter. Two-way traffic needs **two SAs**. See: `ip xfrm state`.
- Flow: an outgoing packet matches an SP → the kernel uses the matching SA → ESP-encrypts it. On arrival the SPI tells the receiver which SA (key) to use.

### T3. Transport vs tunnel mode
- **Transport mode:** only the payload is protected; the original IP header stays. Host ↔ host.
- **Tunnel mode:** the **whole original packet** is encrypted and wrapped in a new IP header (gateway ↔ gateway). Hides the internal addresses; used for VPNs, and in this lab. Outer header 192.168.62.42 ↔ .253, inner 172.10.10.123 ↔ 172.30.0.10.

### T4. AH
**Authentication Header** (IP protocol 51):
- integrity + authentication of the **whole packet**, including the immutable outer IP header fields, + anti-replay
- **No encryption.**
- Breaks with NAT (NAT changes the authenticated header), so it's rarely used.

### T5. ESP
**Encapsulating Security Payload** (IP protocol 50):
- **encryption** + (optional but recommended) integrity/authentication of the payload (not the outer header) + anti-replay
- nowadays usually AEAD (AES-GCM)
- the protocol everyone uses
- NAT traversal: ESP in UDP 4500

### T6. IKE
**Internet Key Exchange** (UDP 500/4500, IKEv2) **automates** the SAs:
- authenticates the peers (PSK or certificates)
- runs **Diffie-Hellman** to derive fresh keys
- negotiates algorithms
- creates the IPsec SAs and **rekeys** them regularly

Phase 1 = the IKE SA (a secure channel); phase 2 = the child/IPsec SAs. **This lab has no IKE:** keys are static and typed in by hand.

---

## Lab

### L1. Network
```
remote-employee 172.10.10.123 ── homerouter ══ fake internet 192.168.62.0/24 ══ companyrouter ── web 172.30.0.10
                       eth2 172.10.10.254 │ eth1 .42                    eth1 .253 │ eth2 172.30.255.254
                                                     red .66 (MitM)
```
- The home LAN is **172.10.10.0/24**; the lab text says 172.10.0.0/24, a typo.
- Routing on homerouter: `net.ipv4.ip_forward = 1` (already set).
- remote-employee: default gateway 172.10.10.254, DNS 192.168.62.254, internet OK.
- **Direct routes between the routers** (not via isprouter), persistent with NetworkManager:

  On homerouter:
  ```bash
  nmcli con mod "System eth1" +ipv4.routes "172.30.0.0/16 192.168.62.253"
  ```
  On companyrouter:
  ```bash
  nmcli con mod "System eth1" +ipv4.routes "172.10.10.0/24 192.168.62.42"
  ```
  `tracepath 172.30.0.10` from remote-employee: 172.10.10.254 → **192.168.62.253** → web.

### L2. MitM with ettercap
```bash
sudo apt install ettercap-text-only
sudo ettercap -Tq -i eth1 -M arp:remote /192.168.62.42// /192.168.62.253//
```
- **The slashes:** a TARGET is `MAC/IPv4/IPv6/PORTs` (this ettercap is built with IPv6 support). `/192.168.62.42//` = any MAC, this IPv4 address, any IPv6, any port. Without IPv6 support the form is `MAC/IPs/PORTs`, i.e. `/ip/`.
- `-T` text UI, `-q` quiet, `-M arp:remote` ARP poisoning (`remote` = also intercept traffic going to other networks via these routers).
- **Result:**
  - homerouter's ARP entry for .253 became red's MAC (`08:00:27:a7:66:32`)
  - the ping RTT went from ~3 ms to ~20 ms
  - red sees `172.10.10.123 > 172.30.0.10: ICMP echo request` **in plaintext**: [`captures/mitm-plain.pcap`](../ipsec/captures/mitm-plain.pcap)
- ettercap restores the ARP tables when it stops.

### L3. One-way tunnel
Script: [`ipsec/ipsec-tunnel.sh`](../ipsec/ipsec-tunnel.sh) `homerouter|companyrouter oneway|both|off` (run as root on both routers).

**homerouter** (entrance):
```bash
ip xfrm policy flush; ip xfrm state flush
ip xfrm state  add src 192.168.62.42 dst 192.168.62.253 proto esp spi 0x007 mode tunnel enc aes $ENCKEY7
ip xfrm policy add src 172.10.10.0/24 dst 172.30.0.0/16 dir out \
    tmpl src 192.168.62.42 dst 192.168.62.253 proto esp spi 0x007 mode tunnel
```
- **companyrouter** (exit): the **same SA**, but the policy with **`dir fwd`** (decrypted packets that get *forwarded*, e.g. to web) and **`dir in`** (decrypted packets for the router itself).
- **Result** ([`captures/ipsec-oneway.pcap`](../ipsec/captures/ipsec-oneway.pcap)): requests are `ESP (SPI=0x7)`; the **replies are still plaintext ICMP**.

### L4. Both directions, firewall on
- **Both directions? Yes:** a second SA with a **new key** and SPI `0x008` (key made with `dd if=/dev/random count=24 bs=1 | xxd -ps` = 192-bit AES). The policies are mirrored:
  - `out` on companyrouter
  - `fwd`/`in` on homerouter
- **Firewall on companyrouter** (still ON), [`segmentation.nft`](../companyrouter/segmentation.nft):
  ```
  iifname $WAN oifname $LAN ip saddr $HOME_LAN meta ipsec exists accept
  ```
  - only home-LAN packets that the kernel **decrypted from IPsec** may enter the company LAN
  - plaintext with a home source address is dropped (tested: 100% loss before the tunnel)
  - ESP itself goes to the router's INPUT chain, which isn't filtered. With a filtered INPUT you'd also allow `ip protocol esp ip saddr 192.168.62.42`.
- **Endgame** ([`captures/ipsec-both.pcap`](../ipsec/captures/ipsec-both.pcap)):
  - ping, HTTP (301) and HTTPS (200) from remote-employee to web all work
  - red only sees **ESP 0x7 / 0x8**, nothing readable
- **Not persistent:** rerun the script on both routers after a reboot.

### L5. Decrypting in Wireshark
- Static keys, so whoever has the key + SPI can decrypt.
- Wireshark: Preferences → Protocols → ESP → ☑ *Attempt to detect/decode encrypted ESP payloads* → *ESP SAs* → add one line per direction:
  - IPv4, src, dst, SPI
  - encryption **AES-CBC [RFC3602]**, key `0x…` (from the script)
  - authentication **NULL**
- Ready-made: [`ipsec/esp_sa`](../ipsec/esp_sa). Copy it into your Wireshark profile directory (`~/.config/wireshark/esp_sa`).
- Result: the original pings and `GET /` → `301` become readable again.

### L6. Weaknesses of this setup
- **Static keys** that never rotate (no IKE, no PFS): one leaked key = all traffic, past and future.
- **Encryption only, no integrity** (`enc aes`, no `auth`): packets can be modified (bit flipping) without anyone noticing.
- No anti-replay.
- The keys are in plaintext in a script (and in this repo).

The fix: **IKEv2** (strongSwan/libreswan) with certificates and AES-GCM.

---

## How to test
**1. On homerouter and on companyrouter** (`ssh csa-homerouter`, `ssh csa-companyrouter`): tunnel is up. After a reboot, first run `sudo ./ipsec-tunnel.sh <homerouter|companyrouter> both`.
```bash
sudo ip xfrm state | grep -E "^src|spi"        # 2 SAs: 0x7 and 0x8
sudo ip xfrm policy | grep dir                 # out + fwd + in
```

**2. On remote-employee** (`ssh csa-remote-employee`): works through the firewall
```bash
ping -c3 172.30.0.10
curl -sk -o /dev/null -w "%{http_code}\n" --resolve www.cybersec.internal:443:172.30.0.10 https://www.cybersec.internal/   # 200
```

**3. On red** (`ssh csa-red`): only ESP visible. Run both, then ping from remote-employee. Terminal 1:
```bash
sudo ettercap -Tq -i eth1 -M arp:remote /192.168.62.42// /192.168.62.253//
```

Terminal 2:
```bash
sudo tcpdump -ni eth1 'host 172.10.10.123 or esp'   # only "ESP(spi=0x00000007/8)"
```

**4. Firewall blocks plaintext:** turn the tunnel off on both routers. On homerouter:
```bash
sudo ./ipsec-tunnel.sh homerouter off
```

On companyrouter:
```bash
sudo ./ipsec-tunnel.sh companyrouter off
```

On remote-employee:
```bash
ping -c3 172.30.0.10   # 100% loss
```
Then turn the tunnel back on: same commands on both routers, with `both` instead of `off`.

**5. On the host**, from the repo root: decryption
```bash
cd ipsec
d=$(mktemp -d); cp esp_sa $d/
WIRESHARK_CONFIG_DIR=$d tshark -r captures/ipsec-both.pcap -o esp.enable_encryption_decode:TRUE -Y "icmp || http"
```
