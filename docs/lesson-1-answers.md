# Lesson 1: answers

**[→ How to test](#how-to-test)**

Short answers to every question of [lesson 1 theory](https://hogenttin.github.io/cybersecurity-advanced/lesson-1/theory/) and [lab](https://hogenttin.github.io/cybersecurity-advanced/lesson-1/lab/). The "Details" links go to the full write-up.

**Theory:** [Swiss cheese](#t1-swiss-cheese-model) · [Network attacks](#t2-network-attacks-ddos-dns-as-attack-vector) · [DNS](#t3-dns) · [tcpdump](#t4-tcpdump) · [Wireshark](#t5-wireshark-windows)
**Lab:** [Wireshark recap](#l1-wireshark-recap-capture-lab1pcap) · [tcpdump on companyrouter](#l2-capture-traffic-with-the-cli-companyrouter) · [Network questions](#l3-understanding-the-network) · [Zone transfer](#l4-dns-zone-transfer) · [How to test](#how-to-test)

---

## Theory

### T1. Swiss cheese model
Each security layer (firewall, patching, authentication, logging, user awareness…) is a slice of cheese with holes, i.e. weaknesses. An attack only succeeds when the holes in every slice line up. So use **defence in depth**: several independent layers, so that one failing layer doesn't mean compromise.
*In this lab:* the `/cmd` RCE (hole 1) + no firewall (hole 2) + root service (hole 3) line up into a full compromise.

### T2. Network attacks, (D)DoS, DNS as attack vector
- **Types:** reconnaissance/scanning, sniffing/eavesdropping, spoofing (ARP, IP, DNS), man-in-the-middle, (D)DoS, brute force / credential attacks, exploitation of exposed services, lateral movement/pivoting.
- **(D)DoS:** overwhelm a target (bandwidth, connections, CPU) so legitimate users can't use it; it attacks availability. The "D" means many sources at once (a botnet), so blocking one IP doesn't help.
- **DNS as attack vector:**
  - recon (zone transfer, brute-forcing subdomains)
  - cache poisoning / spoofing, which sends victims to a fake IP
  - DNS amplification DDoS: a small spoofed query gives a large answer aimed at the victim
  - DNS tunnelling / exfiltration, because DNS is almost always allowed out
  - domain hijacking

### T3. DNS
| Question | Answer |
|---|---|
| What can be enumerated? | All records: A/AAAA (hosts and IPs), MX (mail servers), NS, TXT (SPF, verification tokens), SRV (services such as `_ldap._tcp`, `_kerberos`), CNAMEs, PTRs. Together they make a map of the network. |
| What is a normal resolve, and how with the CLI? | A client asks its resolver for one name and gets one answer (recursive query). This is the intended use: answer specific questions, not hand out the whole zone. `dig www.cybersec.internal`, `dig @172.30.0.4 www.cybersec.internal A`, `nslookup www.cybersec.internal`. |
| Reverse lookup? | IP → name via a PTR record in `in-addr.arpa`. `dig -x 172.30.0.10` or `nslookup 172.30.0.10`. |
| Authoritative nameserver? | The server that holds the zone itself (primary, or a secondary with a copy) and gives the official answer (`aa` flag in dig). Not a cache. For `cybersec.internal` that's BIND on `dns` (172.30.0.4). |
| Zone transfer: what, why an "attack", always harmful? | AXFR copies the **entire zone** from primary to secondary. It's an "attack" when a server allows it to anyone: one query gives the attacker the full internal map. **Not always harmful:** between your own primary and secondaries it's required. The fix is to restrict it (IP ACL or TSIG). Details: [dns-zone-transfer.md](./dns-zone-transfer.md). |

### T4. tcpdump
| Question | Command |
|---|---|
| Capture to a file on a machine without a GUI | `sudo tcpdump -i eth2 -w /tmp/cap.pcap`, then `scp host:/tmp/cap.pcap .` and open it in Wireshark. |
| Exclude SSH | `sudo tcpdump -i eth1 not port 22` (otherwise your own SSH session floods the output) |
| Only HTTP | `sudo tcpdump -i eth2 tcp port 80`, or only to/from web: `'tcp port 80 and host 172.30.0.10'` |
Useful flags: `-n` (no name lookups), `-c N` (stop after N packets), `-A` (show the payload in ASCII), `-i any`.

### T5. Wireshark windows
The tcpdump questions are the same in Wireshark: display filters `!(tcp.port==22)` and `http`, File → Save As.
- **Statistics → Conversations:** who talks to whom (IP/TCP/UDP pairs), with bytes, packets and duration. Shows the big talkers, unexpected connections and odd ports.
- **Statistics (Capture File Properties, I/O Graph, Endpoints):** capture duration, packet and byte totals, traffic over time.
- **Statistics → Protocol Hierarchy:** % of traffic per protocol. Spot cleartext protocols (HTTP, FTP, Telnet) and unexpected ones.

---

## Lab

### L1. Wireshark recap (capture-lab1.pcap)
Analysed with `tshark` (same data as the GUI's Statistics windows).

| Question | Answer |
|---|---|
| Which OSI layers are captured? | L2 (Ethernet, ARP), L3 (IPv4/IPv6, ICMP), L4 (TCP/UDP) and L7 (DNS, HTTP, SSH, Kerberos, LDAP, DCERPC/DRSUAPI, SSDP, mDNS). Layers 5–6 have no separate headers in TCP/IP. |
| Conversations: what do you notice? | One conversation dominates: **172.30.128.10 → 172.30.42.2:22 (SSH)** carries ~1.8 MB of the 1.9 MB. Also: Windows client 172.30.128.11 to the web server (:80) and to a **domain controller** 172.30.42.4 (Kerberos 88, LDAP 389, RPC 135); 192.168.56.199 ↔ 172.30.128.10 on **port 9999**; repeated SYNs to 172.30.128.126:9001 answered with RST (closed port). |
| Most interesting protocols? | **HTTP** (cleartext; the `/exec` RCE app on `www.insecure.cyb`), **raw TCP "data" on 9999** (cleartext shell), **Kerberos/LDAP/DRSUAPI** (Active Directory), **SSH** (largest volume), DNS (reveals hostnames). |
| SSH session: machines, client/server, ports, TCP/UDP? | **Client 172.30.128.10** (`OpenSSH_8.9p1 Ubuntu`), source port 37700 → **server 172.30.42.2** (`OpenSSH_8.7`), port **22**. **TCP**. |
| Cleartext data: what happened? | TCP stream on **port 9999**: a netcat-style **shell**. 172.30.128.10 sends `ls /`, `pwd`, `whoami`, `uname -a`, `cat /etc/passwd`; 192.168.56.199 answers as **root** on a Kali box called `red`. In other words, an unencrypted remote shell. Plus the HTTP `POST /exec` with body `{"cmd":"ip a"}`: command injection on the web app, with the output in the response. |
| PNG transfer: exportable? Other HTTP objects? | The PNG went over **raw TCP port 9999** (netcat), so *Export Objects* doesn't see it. Use Follow → TCP Stream → "Show data as Raw" → Save As, and strip the leading bytes before `\x89PNG`. **HTTP objects are easy:** File → Export Objects → HTTP (`tshark --export-objects http,dir`) gives `poweredby.png`, `index.js`, `/cmd`, `/exec` responses, favicon. |

### L2. Capture traffic with the CLI (companyrouter)
Verified on 2026-12-21 with the VMs running.

- **IP config:**
  - companyrouter: eth1 192.168.62.253/24 (fake internet), eth2 172.30.255.254/16 (LAN)
  - dns: 172.30.0.4/24
  - employee: 172.30.0.123/24
  - dns and employee both use gateway 172.30.255.254
- **dns → internet:** capture on **eth1** (or eth2: it passes both). Seen on eth1 with source 172.30.0.4, so companyrouter does no NAT; isprouter does.
- **dns → employee:** **cannot** be captured on companyrouter. They are in the same subnet, so the traffic goes straight over the VirtualBox internal network (a switch) and never reaches the router.
- **Ping test** (`tcpdump -ni eth2 icmp`): employee → companyrouter **visible**; employee → dns **not visible**, same reason.
- **To a file + Wireshark on the host:** `sudo tcpdump -ni any -w /tmp/web-http.pcap ...`, then `scp csa-companyrouter:/tmp/web-http.pcap .` and open it. Done; it opens fine in Wireshark/tshark.
- **Filter out SSH:** `sudo tcpdump -ni eth2 not port 22`
- **Only HTTP to/from web:** `sudo tcpdump -ni any 'tcp port 80 and host 172.30.0.10'`
  - Browsing from red: **visible** (GET / → 200), because red is on another network and the traffic is routed through companyrouter.
  - Browsing from employee: **not visible**, because employee and web are on the same LAN.
- **HTTP vs HTTPS:** the site is HTTP, so the full request and response are readable in the capture.

### L3. Understanding the network
Full answers, tables and diagram: [network-overview.md](./network-overview.md).

| Question | Short answer | Details |
|---|---|---|
| What did red need for internet + ping web? IP or hostname? | One interface on vboxnet7 (192.168.62.66/24), default gateway **192.168.62.254** (isprouter), DNS 192.168.62.254, NAT adapter disabled. No routes. Ping works on IP and `www.cybersec.internal`, **not** on hostname `web` (no DNS record). | [§3](./network-overview.md#3-what-did-red-need-for-internet-access-and-to-ping-web) |
| Default gateway of each machine | isprouter → 10.0.2.2 (VirtualBox NAT); companyrouter, homerouter, red → 192.168.62.254; dns/web/database/employee → 172.30.255.254; remote-employee → 172.10.10.254 | [§4](./network-overview.md#4-default-gateway-of-each-machine) |
| DNS server of each machine | company LAN hosts + companyrouter → 172.30.0.4 (BIND); dns, homerouter, remote-employee, red → 192.168.62.254 (unbound); isprouter → 10.0.2.3 | [§5](./network-overview.md#5-dns-server-of-each-machine) |
| Static or DHCP? | All lab interfaces static. Only the VirtualBox NAT `eth0` uses DHCP (in use only on isprouter). | [§6](./network-overview.md#6-static-ip-or-dhcp) |
| How many networks? | **3 lab networks** (fake internet 192.168.62.0/24, company 172.30.0.0/16, home 172.10.10.0/24) + one separate NAT network per VM. | [§7](./network-overview.md#7-how-many-networks-are-there-really) |
| Static routes, where, persistent? | Only on **isprouter**: `172.30.0.0/16 via 192.168.62.253` and `172.10.10.0/24 via 192.168.62.42`. Persistent with `up ip route add …` in `/etc/network/interfaces` (Alma: `nmcli con mod … +ipv4.routes`). Plus `ip_forward=1` on the routers. | [§8](./network-overview.md#8-static-routes-which-where-and-how-to-make-them-persistent) |
| Purpose of each machine | isprouter = ISP/NAT/DNS; companyrouter/homerouter = routers; dns = BIND; web = Apache + Java app + Flask; database = MariaDB; employee/remote-employee = clients; red = attacker | [§9](./network-overview.md#9-purpose-of-each-machine-and-whats-essential-on-it) |
| Own network diagram | yes | [§1](./network-overview.md#1-network-diagram) |

### L4. DNS zone transfer
Full write-up: [dns-zone-transfer.md](./dns-zone-transfer.md).

- **Vulnerable?** **Yes.** `dig axfr cybersec.internal @172.30.0.4` returns the whole zone. BIND 9.18 allows AXFR to anyone by default. From red this only works with the lesson 2 firewall off; from inside the LAN (e.g. employee) it always works.
- **What does it involve?** Requesting a full copy of the zone (AXFR over TCP/53) as if you were a secondary server.
- **Check or execute it:**
  - Linux: `dig axfr <zone> @<ns>`, `host -l <zone> <ns>`, or `nmap --script dns-zone-transfer`
  - Windows: `nslookup` → `server <ns>` → `ls -d <zone>`
- **Both Windows and Linux?** Yes. Only the Linux method was run; there's no Windows VM in the lab.
- **Fix:** `allow-transfer { none; };`, or only the secondaries' IPs, or TSIG keys. A zone-level setting overrides the global options one. All 9 configurations tested: [§3](./dns-zone-transfer.md#3-experiments-when-does-bind-allow-or-refuse-the-transfer).

## How to test
All commands run on the host.

**L2: tcpdump on companyrouter sees traffic from red.** Terminal 1 (stop with Ctrl+C):
```bash
ssh csa-companyrouter 'sudo tcpdump -ni eth1 icmp'
```

Terminal 2:
```bash
ssh csa-red 'ping -c2 192.168.62.253'
```

**L2: capture to a file** (stop with Ctrl+C):
```bash
ssh csa-companyrouter 'sudo tcpdump -ni eth2 -w /tmp/t.pcap' # then scp it back and open it in Wireshark
```

**L4: zone transfer** (vulnerable on purpose):
```bash
ssh csa-employee 'sudo apk add -q bind-tools; dig axfr cybersec.internal @172.30.0.4'   # full zone
ssh csa-red 'dig +time=2 axfr cybersec.internal @172.30.0.4' # firewall ON -> "no servers could be reached"
```
