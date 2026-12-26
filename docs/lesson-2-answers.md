# Lesson 2: answers

**[→ How to test](#how-to-test)**

Short answers to every question of [lesson 2 theory](https://hogenttin.github.io/cybersecurity-advanced/lesson-2/theory/) and [lab](https://hogenttin.github.io/cybersecurity-advanced/lesson-2/lab/). The "Details" links go to the full write-up.

**Theory:** [Firewall & OSI](#t1-what-does-a-traditional-firewall-do-osi) · [Host vs network FW](#t2-host-based-vs-network-based-firewall) · [Segmentation](#t3-network-segmentation-and-zones) · [DMZ](#t4-dmz-1-vs-2-firewalls) · [nmap](#t5-nmap) · [systemd](#t6-systemd) · [Proxy](#t7-proxies)
**Lab:** [red](#l1-red-routes-gateway-internet) · [Red-team attacks](#l2-red-team-attacks) · [Segmentation questions](#l3-segmentation-questions) · [Firewall](#l4-firewall-on-companyrouter) · [Open/closed/filtered](#l5-open-closed-filtered) · [How to test](#how-to-test)

---

## Theory

### T1. What does a traditional firewall do (OSI)?
It filters packets on **L3 (IP addresses, protocol)** and **L4 (TCP/UDP ports, flags)**. A **stateful** firewall also tracks connections (`ct state established`), so return traffic is allowed automatically. It does not look at the content (L7); that's what a next-gen firewall / WAF does.

### T2. Host-based vs network-based firewall
| | Host-based (firewalld, ufw, Windows FW) | Network-based (companyrouter + nftables) |
|---|---|---|
| **+** | Protects the host even inside the LAN (stops lateral movement); rules per application/host | One central place, protects a whole segment, also hosts you can't configure (IoT, printers) |
| **−** | Configure on every machine; a compromised root user can turn it off | Doesn't see traffic *inside* a segment; single point of failure / bottleneck |
Use both (defence in depth).

### T3. Network segmentation and zones
Splitting the network into separate segments (subnets/VLANs), each a **zone** with one trust level (internet, DMZ, servers, clients…). The firewall only allows explicitly needed traffic *between* zones. This limits the attack vector and lateral movement.

### T4. DMZ: 1 vs 2 firewalls
- **DMZ:** a zone for services that must be reachable from the internet (web, mail, public DNS). It sits between internet and LAN, so a hacked public server doesn't give access to the LAN.
- **1 firewall (three-legged):** one firewall with three interfaces: WAN, DMZ, LAN. Cheaper and simpler, but it is a single point of failure: one misconfiguration or bug exposes everything.
- **2 firewalls (back-to-back):** internet → FW1 → DMZ → FW2 → LAN. An attacker must break two firewalls, ideally from different vendors. **Advantage:** more security. **Disadvantage:** cost and management.

### T5. nmap
- **open:** an application answers (TCP: SYN → **SYN/ACK**; UDP: a reply).
- **closed:** the host answers but nothing listens (TCP: **RST**; UDP: ICMP port unreachable).
- **filtered:** **no answer** (or ICMP admin-prohibited): a firewall drops the packet, so nmap can't tell.
- UDP without an answer is shown as `open|filtered`, because silence is normal for UDP.
- **Banner grab:** connect to a port and read what the service announces about itself (software + version). `nmap -sV` (service/version detection), `nc host 22`, or `nmap --script banner`.

### T6. systemd
- **Unit file locations:**
  - `/usr/lib/systemd/system/` (packages)
  - `/etc/systemd/system/` (admin; overrides the package files; drop-ins in `*.service.d/`)
  - `/run/systemd/system/` (runtime)
  - `~/.config/systemd/user/` (user units)
- **Subcommands:**
  - `systemctl cat X`: show the unit file and its drop-ins
  - `systemctl show X`: all effective properties
  - `systemctl edit X`: create an override drop-in (`--full` to edit a copy of the whole file)
  - `systemctl list-units`: loaded/active units
  - `systemctl list-unit-files`: installed units + enabled/disabled
  - `systemctl daemon-reload`: re-read unit files after a change
- **Own service:** write `/etc/systemd/system/x.service`, then `daemon-reload` and `systemctl enable --now x`. Example on web (`systemctl cat flaskapp`):
  ```ini
  # /etc/systemd/system/flaskapp.service
  [Unit]
  Description = start script for flask app in dev mode
  [Service]
  Type=simple
  ExecStart = /usr/bin/python3 /opt/flask/app.py
  User=root                      # runs as root: bad practice
  [Install]
  WantedBy = multi-user.target   # start at boot (when enabled)
  ```
- **systemd timers:** `.timer` units that start a matching `.service` on a schedule (`OnCalendar=daily`) or after an event (`OnBootSec=`). They replace cron, with logging in the journal. List them with `systemctl list-timers`.

### T7. Proxies
- **Forward proxy:** sits in front of **clients**, makes requests to the internet for them. Used for filtering, caching, logging, hiding the client (e.g. Squid, corporate proxy).
- **Reverse proxy:** sits in front of **servers**; clients think it is the server. Used for TLS termination, routing paths to backends, caching, hiding the backends. *In this lab:* Apache on web proxies `/cmd` and `/exec` to Java :8000 and `/services` to Flask :9200.
- **Load balancers:** a load balancer is a reverse proxy that spreads requests over several backends. Software that does both: **nginx, HAProxy, Traefik, Envoy**, Apache (`mod_proxy_balancer`).

---

## Lab

### L1. red: routes, gateway, internet
- **Routes to add:** none on red. isprouter already routes 172.30.0.0/16 and 172.10.10.0/24.
- **Default gateway:** 192.168.62.254 (isprouter).
- **Internet:** yes, because isprouter NATs it.
Details: [red-team-attacks.md §0](./red-team-attacks.md#0-can-red-reach-everything-lesson-1-recap).

### L2. Red-team attacks
Details: [red-team-attacks.md](./red-team-attacks.md).

| Question | Answer |
|---|---|
| Browse `www.cybersec.internal` | Works (static Apache page). Without a GUI: `curl`. |
| `/cmd` | Command-injection app. `POST /exec {"cmd":"id"}` gives **RCE as root**, unauthenticated. |
| Default nmap, all machines | web 22/80/111/8000/9200 · database 22/3306 · dns 22/53 · employee 22 · routers 22/111 · isprouter 22/53 |
| Database software + version | **MariaDB 10.11.11** (`nmap -sV -p3306`) |
| Brute force | `nmap --script mysql-brute` and `hydra -l toor -P wordlist mysql://172.30.0.15` both find **toor:summer**. root only exists as `root@localhost`. |
| SSH vagrant/vagrant from red? | **Yes**, to every machine (and vagrant has passwordless sudo). |
| Web server software | **Apache httpd 2.4.62** (AlmaLinux), as a reverse proxy |
| `-sC`? | Runs the **default NSE scripts** (= `--script=default`). Found HTTP TRACE enabled and the "Command Injection" title on :8000. |
| Blue team: how is web configured? | Apache serves static `/var/www/html` and reverse-proxies to a **Java** (Vert.x) jar on :8000 and **Python Flask** (debug mode!) on :9200, which talks to MariaDB. No PHP, .NET or Node. Both apps run as **systemd services** (`insecurewebapp.service`, `flaskapp.service`), as root. [§6](./red-team-attacks.md#6-blue-team-how-is-the-web-server-actually-configured) |

### L3. Segmentation questions
Details: [network-segmentation-firewall.md §1](./network-segmentation-firewall.md#1-concept-questions).
- **Attack vector:** the path or means an attacker uses to get in (an open port, a vulnerable app, weak credentials, phishing…). The sum of all of them is the **attack surface**. Segmentation shrinks both.
- **Already segmented?** **No.** Everything (server and clients) is in one flat 172.30.0.0/16 with no filtering. red could reach everything.
- **DMZ here:** **web** (it must be public), and possibly dns if it served the outside. **database** belongs in an internal server zone; **employee** in a client zone. Several ways: a third interface/VLAN on companyrouter (1 firewall), or a second router/firewall (2 firewalls), or just firewall rules on the current flat LAN (what I did: logical, not physical).
- **What's annoying (client ↔ server)?**
  - Every needed flow must be explicitly allowed. Forget one and something breaks: e.g. isprouter's DNS forward to `dns`, so red could no longer resolve `www`.
  - Return traffic needs stateful rules.
  - Admin access (SSH) needs a bastion.
  - Troubleshooting gets harder.

### L4. Firewall on companyrouter
nftables, forward chain with policy **drop**. LAN → anywhere is allowed, WAN → web:80 only, and replies via `ct state established,related`. Files: [`companyrouter/`](../companyrouter/). Details: [network-segmentation-firewall.md](./network-segmentation-firewall.md).
- **Website from outside:** works. red needed an `/etc/hosts` entry (`172.30.0.10 www.cybersec.internal`) because isprouter can no longer reach the internal DNS server ([§4](./network-segmentation-firewall.md#why-red-needs-a-manual-dns-entry-be-mindful)).
- **Company internet:** still works (LAN → out allowed).
- **Lost functionality:** red/the fake internet can no longer reach SSH, the DB, DNS, :8000/:9200 or ping internal hosts; `cybersec.internal` doesn't resolve from outside ([§5](./network-segmentation-firewall.md#5-functionality-lost-by-the-segmentation-overview)).
- **Revert:** `companyrouter/disable-firewall.sh` (temporary or `--permanent`); re-apply with `apply-firewall.sh` ([§6](./network-segmentation-firewall.md#6-reverting-easy-and-documented)).

### L5. Open, closed, filtered
`nmap -Pn -p 22,80,666 172.30.0.10` from red:

| Port | Firewall ON | Firewall OFF |
|---|---|---|
| 80 | open | open |
| 22 | **filtered** (dropped) | open |
| 666 | **filtered** (dropped) | **closed** (RST: host up, nothing listens) |

The firewall *drops* everything except :80, so nmap gets no answer, which shows as filtered. With `reject` instead of `drop` they'd show as closed. [§7](./network-segmentation-firewall.md#7-open-vs-closed-vs-filtered-final-nmap-exercise)

## How to test
All commands run on the host, from the repo root.
```bash
# firewall active and persistent
ssh csa-companyrouter 'sudo nft list ruleset | grep -c "policy drop"; systemctl is-enabled nftables'   # 1, enabled

# L5 from red. Since lesson 6, 443 is also open on web
ssh csa-red 'sudo nmap -Pn -p 22,80,443,666,3306 172.30.0.10 172.30.0.15'
#   web: 80 open, 443 open, 22/666/3306 filtered    database: all filtered

# turn it off and on again (ports go to open/closed instead of filtered)
ssh csa-companyrouter 'bash -s' < companyrouter/disable-firewall.sh     # (from the repo root) then re-run nmap: 666 closed, 22 open
ssh csa-companyrouter 'sudo nft -f /etc/nftables/segmentation.nft'      # back on

# website from outside, internet from inside
ssh csa-red 'curl -sI http://www.cybersec.internal | head -1'                  # 301 -> https (lesson 6)
ssh csa-web 'curl -s -o /dev/null -w "%{http_code}\n" https://example.com'     # 200
```
