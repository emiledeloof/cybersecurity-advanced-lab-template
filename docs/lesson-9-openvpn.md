# Lesson 9: OpenVPN with Easy-RSA

**[→ How to test](#how-to-test)**

Answers to [lesson 9 theory](https://hogenttin.github.io/cybersecurity-advanced/lesson-9/theory/) and [lab](https://hogenttin.github.io/cybersecurity-advanced/lesson-9/lab/). Done on 2026-12-26: server **companyrouter**, client **remote-employee**, MitM check from **red**. Files: [`openvpn/`](../openvpn/).

**Theory:** [IPsec downsides](#t1-downsides-of-ipsec) · [CA](#t2-what-is-a-ca) · [chamilo, no warning](#t3-why-no-warning-on-httpschamilohogentbe) · [OpenVPN goal](#t4-goal-of-openvpn) · [How it works](#t5-how-openvpn-works) · [PKI](#t6-pki) · [IPsec vs OpenVPN](#t7-ipsec-vs-openvpn) · [WireGuard](#t8-wireguard)
**Lab:** [Install](#l1-install) · [PKI](#l2-pki-with-easy-rsa) · [Server](#l3-server) · [Client](#l4-client) · [SELinux fix](#l5-selinux-problem-auth_failed) · [Encryption test](#l6-is-it-encrypted) · [Extras](#l7-optional-extras) · [How to test](#how-to-test)

---

## Theory

### T1. Downsides of IPsec
- **Complex:** many options (AH/ESP, modes, IKE phases, proposals); hard to configure and debug; interoperability problems between vendors.
- **NAT:** AH doesn't work through NAT; ESP needs NAT-T (UDP 4500).
- **Often blocked:** firewalls/hotel networks block ESP (protocol 50) and UDP 500/4500.
- **In the kernel:** bugs there are serious.
- **Not made for road warriors:** machine authentication by default, no user/password/MFA without extras.

### T2. What is a CA?
A **Certificate Authority** is a trusted third party that verifies an identity (e.g. control of a domain) and then **signs a certificate** binding that identity to a public key. Clients trust a small set of **root CAs** (the trust store in the OS/browser) and accept every certificate that chains up to one of them through signatures (via intermediates). Revocation: CRL/OCSP.

### T3. Why no warning on https://chamilo.hogent.be?
Checked with `openssl s_client -connect chamilo.hogent.be:443 -showcerts`:
- **Server certificate:**
  - `CN=*.hogent.be`, **SAN `*.hogent.be, hogent.be`**: the wildcard matches `chamilo.hogent.be`
  - valid March 2026 → March 2027
  - issued by **GEANT TLS RSA 1**
- **Chain:** GEANT TLS RSA 1 → HARICA TLS RSA Root CA 2021. That root is also **cross-signed** by the older *Hellenic Academic and Research Institutions RootCA 2015*, so old devices trust it too. HARICA's root is in the browser/OS **trust store**.
- **The browser checks:**
  - every signature in the chain
  - name ↔ SAN
  - validity dates
  - key usage `serverAuth`
  - revocation
- **The TLS handshake** (`ECDHE-RSA-AES128-GCM-SHA256`, TLS 1.2): the server **signs** the handshake with the private key that belongs to the certificate, proving it really is the owner.

All OK → `Verify return code: 0 (ok)` → no warning.

### T4. Goal of OpenVPN
A secure VPN (mostly **remote access**, also site-to-site) that is **easy to deploy and gets through NAT and firewalls**: a single UDP (or TCP) port, TLS-based, userspace, open-source, cross-platform.

### T5. How OpenVPN works
- **Control channel = TLS:** mutual authentication with certificates (+ optional username/password), key exchange (DH/ECDH).
- **Data channel:** your IP packets (`tun`, L3) or Ethernet frames (`tap`, L2), encrypted with the negotiated keys (AES-256-GCM) and sent over UDP 1194.
- A virtual **tun** interface on both sides; the server hands out IPs (10.8.0.0/24) and **pushes routes**.
- **Crucial elements:**
  - a **PKI** (CA cert, server cert+key, client cert+key)
  - DH parameters
  - server + client config
  - the port reachable through the firewall
  - IP forwarding + routes on the server side
  - a firewall rule from the VPN interface into the LAN

### T6. PKI
**Public Key Infrastructure:** the whole system that binds public keys to identities:
- CA(s)
- certificates, key pairs
- registration (CSRs)
- policies
- **revocation** (CRL/OCSP)

**Easy-RSA** is a small command-line tool that runs such a PKI for you (a wrapper around `openssl`).

### T7. IPsec vs OpenVPN
| | IPsec | OpenVPN |
|---|---|---|
| OSI layer | **L3**, part of the IP stack (kernel) | userspace; TLS over **L4** (UDP/TCP), tunnels L3 (`tun`) or L2 (`tap`) |
| Goal | **Same**: encrypted tunnel between networks/hosts | same; mostly remote access |
| Choose it when | site-to-site between routers/firewalls of different vendors (standard, built into OSes/hardware), performance (kernel, hardware offload) | clients behind NAT/firewalls (one port, even TCP 443), simple config, flexible user authentication (PAM/LDAP/MFA) |

### T8. WireGuard
**Both.** Like **IPsec**: it runs **in the kernel at L3** (fast, a `wg0` interface carrying IP packets). Like **OpenVPN**: one UDP port, through NAT, simple config, a virtual interface. Own design: fixed modern crypto (Noise, Curve25519, ChaCha20-Poly1305), **public keys per peer, no PKI/certificates**, no algorithm negotiation, very small codebase.

---

## Lab

### L1. Install
- companyrouter and remote-employee: **RAM raised to 4096 / 2048 MB** (EPEL + dnf get `Killed` below 1 GB; lesson 7 needs 4 GB on companyrouter anyway).
- EPEL (`dnf install epel-release`; `dnf config-manager --set-enabled crb`), then:
  - companyrouter: `dnf install openvpn easy-rsa`
  - client: `dnf install openvpn`
- Versions: **OpenVPN 2.5.11** (≥ 2.5.9 ✔); Easy-RSA 3 at `/usr/share/easy-rsa/3/easyrsa` (**not in `$PATH`**).

### L2. PKI with Easy-RSA
Script: [`openvpn/01-pki-on-companyrouter.sh`](../openvpn/01-pki-on-companyrouter.sh) (PKI in `/home/csa/pki`, root-owned).
```bash
easyrsa init-pki
easyrsa build-ca nopass                     # pki/ca.crt + pki/private/ca.key
easyrsa gen-req server nopass; easyrsa sign-req server server   # reqs/server.req, private/server.key -> issued/server.crt
easyrsa gen-req client nopass; easyrsa sign-req client client   # same for client
easyrsa gen-dh                              # pki/dh.pem (2048 bit)
openssl verify -CAfile pki/ca.crt pki/issued/server.crt   # OK (client too)
```
| File | Function | Where it goes |
|---|---|---|
| `ca.crt` | CA certificate (public): used to verify the other side | server + every client |
| `private/ca.key` | CA private key: signs certificates | **only** on the CA (ideally an offline machine, not the VPN server) |
| `issued/server.crt` + `private/server.key` | server identity (EKU *TLS Web Server*) | server |
| `issued/client.crt` + `private/client.key` | client identity (EKU *TLS Web Client*) | that client |
| `reqs/*.req` | CSRs: no longer needed after signing | — |
| `dh.pem` | **DH parameters** (prime + generator) for the Diffie-Hellman exchange in the TLS control channel: both sides derive a shared secret without sending it → **forward secrecy**. Public, not secret. | server |
| `index.txt`, `serial` | the CA's database of issued/revoked certificates | CA |

- **openssl (lesson 6) vs Easy-RSA:** Easy-RSA = openssl with sane defaults, a fixed directory layout, a serial/index database and `revoke`/`gen-crl` built in, so far fewer mistakes. openssl gives full control and is better for learning *what* happens. For running a PKI I prefer **Easy-RSA**.
- I made a new CA for the VPN instead of reusing the HTTPS CA on isprouter: different purposes, so if one key is compromised, the other system isn't affected.

### L3. Server
[`openvpn/server.conf`](../openvpn/server.conf) → `/etc/openvpn/server/server.conf`. Lab changes compared to the sample are marked `# lab:`:
- `local 192.168.62.253`, `port 1194`, `proto udp`, `dev tun` (no bridging)
- `ca`/`cert`/`key`/`dh` → copies in `/etc/openvpn/server/`
- `server 10.8.0.0 255.255.255.0`, **`push "route 172.30.0.0 255.255.0.0"`**
- **no `tls-auth`**; the sample's `cipher AES-256-CBC` removed (2.5 negotiates **AES-256-GCM**)
- `user nobody` / `group nobody`
- **`plugin …/openvpn-plugin-auth-pam.so login`**: username/password via PAM, user **`vpnuser`** (password `Vpn-Lab-2026!`, shell `nologin`) on companyrouter

Start: `sudo systemctl enable --now openvpn-server@server` (the lab's manual `sudo openvpn server.conf` works too). Firewall ([`segmentation.nft`](../companyrouter/segmentation.nft)): `iifname "tun0" oifname $LAN accept`. UDP 1194 to the router itself goes through the unfiltered INPUT chain.

### L4. Client
- From companyrouter: `ca.crt`, `client.crt`, `client.key` → `/etc/openvpn/client/` (key `chmod 600`).
- [`openvpn/client.conf`](../openvpn/client.conf): `remote 192.168.62.253 1194`, `remote-cert-tls server`, **`auth-user-pass`** (prompts for username/password).
```bash
sudo openvpn --cd /etc/openvpn/client --config client.conf       # asks: vpnuser / Vpn-Lab-2026!
```
- Result: `Initialization Sequence Completed`, `tun0` = **10.8.0.2**, route `172.30.0.0/16 via 10.8.0.1 dev tun0`.
- Ping web OK, `https://www.cybersec.internal/cmd` → 200.
- `man pam`: PAM = pluggable modules that decide *how* a service authenticates. OpenVPN asks the PAM service `login` (`/etc/pam.d/login` → `pam_unix` → `/etc/shadow`), so any local account with a password can log in. Swap in LDAP/MFA without touching OpenVPN.

### L5. SELinux problem: AUTH_FAILED
- **Symptom:** `AUTH_FAILED`; server log `unix_chkpwd: check pass; user unknown`. Run by hand (`sudo openvpn …`) it worked; as a systemd service it didn't.
- **Cause:** under systemd, openvpn runs confined (`openvpn_t`), so `pam_unix` calls the helper `unix_chkpwd` (`chkpwd_t`). The helper needs `dac_override` to read `/etc/shadow` (mode 000), and the default policy doesn't allow that. The denial was only visible in `/var/log/audit/audit.log`, after a test with `setenforce 0` (switched straight back to `1`).
- **Fix:** a minimal local module [`openvpn/openvpn_pam_chkpwd.te`](../openvpn/openvpn_pam_chkpwd.te) (`allow chkpwd_t self:capability dac_override;`), installed with `checkmodule` + `semodule_package` + `semodule -i`. SELinux stays **Enforcing**.

### L6. Is it encrypted?
"Untested == unencrypted": red runs `ettercap -Tq -i eth1 -M arp:remote /192.168.62.42// /192.168.62.253//` + tcpdump while the client pings web and loads the site.
- Capture [`openvpn/captures/openvpn.pcap`](../openvpn/captures/openvpn.pcap): only **OpenVPN (UDP 1194) 172.10.10.123 ↔ 192.168.62.253**.
- **0** readable ICMP/HTTP packets. (Wireshark: *Decode As → UDP 1194 → OpenVPN*.)

### L7. Optional extras
- **VPN from the Windows host:**
  - install OpenVPN GUI/Connect (installs the TAP/wintun driver)
  - put `ca.crt`, a *separate* client certificate + key and a `.ovpn` with `remote 192.168.62.253 1194` in `config\`
  - the host is on vboxnet7, so it reaches .253 directly
- **CRL:**
  - `easyrsa revoke client && easyrsa gen-crl` → `pki/crl.pem`
  - in server.conf: `crl-verify crl.pem`
  - a revoked certificate (lost laptop, employee leaves) is refused immediately, even though it hasn't expired
- **systemd instead of the binary by hand:** the server already runs as `openvpn-server@server` (enabled):
  - starts at boot, restarts on failure, logs to the journal
  - runs hardened (limited capabilities, `ProtectSystem`, SELinux `openvpn_t`)
  - running the binary yourself = foreground, tied to your terminal, unconfined

  Client: `openvpn-client@client` with `auth-user-pass /etc/openvpn/client/creds` (a file with 2 lines, `chmod 600`), because a service can't prompt.

---

## How to test
**1. On companyrouter** (`ssh csa-companyrouter`)
```bash
systemctl is-active openvpn-server@server          # active
sudo ss -ulnp | grep 1194                           # 192.168.62.253:1194
sudo semodule -l | grep openvpn_pam_chkpwd; getenforce   # module present, Enforcing
sudo openssl verify -CAfile /home/csa/pki/ca.crt /home/csa/pki/issued/{server,client}.crt   # OK OK
```

**2. On remote-employee** (`ssh csa-remote-employee`). Terminal 1, asks `vpnuser` / `Vpn-Lab-2026!` (or add `--auth-user-pass /etc/openvpn/client/creds`):
```bash
sudo openvpn --cd /etc/openvpn/client --config client.conf     # wait for "Initialization Sequence Completed"
```

Terminal 2:
```bash
ip -4 addr show tun0; ip route | grep tun0                     # 10.8.0.2, 172.30.0.0/16 via 10.8.0.1
ping -c3 172.30.0.10
curl -sk --resolve www.cybersec.internal:443:172.30.0.10 https://www.cybersec.internal/ -o /dev/null -w "%{http_code}\n"   # 200
```

**3. On remote-employee:** wrong password is refused (first stop the client in terminal 1 with Ctrl+C)
```bash
printf "vpnuser\nwrong\n" | sudo tee /tmp/bad >/dev/null
sudo openvpn --cd /etc/openvpn/client --config client.conf --auth-user-pass /tmp/bad   # AUTH_FAILED
```

**4. On red** (`ssh csa-red`): only OpenVPN visible. Restart the client on remote-employee and ping web while both run. Terminal 1:
```bash
sudo ettercap -Tq -i eth1 -M arp:remote /192.168.62.42// /192.168.62.253//
```

Terminal 2:
```bash
sudo tcpdump -ni eth1 host 172.10.10.123   # only UDP .1194
```

**5. On the host**, from the repo root: the saved capture
```bash
tshark -r openvpn/captures/openvpn.pcap -d udp.port==1194,openvpn
```
