# Lab network overview

**[→ How to test](#12-useful-commands-for-re-checking-this)**

My own notes on the lab environment as it **actually** behaves. Everything below was checked from the machines on 2026-11-26, not just read from the template. The DNS zone-transfer investigation is in [dns-zone-transfer.md](./dns-zone-transfer.md). The attacker VM is described in [../red/README.md](../red/README.md).

---

## 1. Network diagram

```mermaid
flowchart TB
    internet((Real internet))
    host["Host laptop<br/>vboxnet7: 192.168.62.1"]

    subgraph NAT["VirtualBox NAT (isprouter's adapter 1) - 10.0.2.0/24"]
        natgw["NAT gateway 10.0.2.2<br/>NAT DNS 10.0.2.3"]
    end

    subgraph FI["Fake internet - host-only vboxnet7 - 192.168.62.0/24"]
        isp["<b>isprouter</b> (Alpine 3.18)<br/>eth0 10.0.2.15 (DHCP)<br/>eth1 192.168.62.254<br/>NAT + unbound DNS"]
        cr["<b>companyrouter</b> (Alma 9)<br/>eth1 192.168.62.253"]
        hr["<b>homerouter</b> (Alma 9)<br/>eth1 192.168.62.42"]
        red["<b>red</b> (Debian 13)<br/>eth1 192.168.62.66<br/>attacker"]
    end

    subgraph CL["Company LAN - intnet internal-company-lan - 172.30.0.0/16"]
        cr2["companyrouter eth2<br/>172.30.255.254/16"]
        dns["<b>dns</b> (Alpine)<br/>172.30.0.4/24<br/>BIND 9.18"]
        web["<b>web</b> (Alma 9)<br/>172.30.0.10/24<br/>httpd, java, flask"]
        db["<b>database</b> (Alpine)<br/>172.30.0.15/24<br/>MariaDB"]
        emp["<b>employee</b> (Alpine)<br/>172.30.0.123/24"]
    end

    subgraph HL["Employee home LAN - intnet employee-home-lan - 172.10.10.0/24"]
        hr2["homerouter eth2<br/>172.10.10.254"]
        remp["<b>remote-employee</b> (Alma 9)<br/>172.10.10.123"]
    end

    internet --- natgw --- isp
    host --- FI
    cr --- cr2
    hr --- hr2
```

The same diagram as plain text, with the address of every interface:

```
                              ( real internet )
                                     |
                     VirtualBox NAT 10.0.2.0/24 (only used by isprouter)
                       gw 10.0.2.2 / dns 10.0.2.3
                                     |
                              eth0 10.0.2.15 (DHCP)
                            +------------------+
                            |    isprouter     |  NAT (masquerade on eth0), unbound DNS,
                            +------------------+  static routes to both LANs, Ansible host
                              eth1 192.168.62.254
                                     |
 ==================== fake internet 192.168.62.0/24 (host-only vboxnet7) =====================
      |                         |                         |                         |
 host 192.168.62.1     red 192.168.62.66      eth1 192.168.62.253          eth1 192.168.62.42
  (your laptop)          (attacker)          +---------------+           +---------------+
                                             | companyrouter |           |  homerouter   |
                                             +---------------+           +---------------+
                                             eth2 172.30.255.254/16      eth2 172.10.10.254/24
                                                     |                           |
     ============ company LAN 172.30.0.0/16 (intnet) ========    === home LAN 172.10.10.0/24 ===
        |              |                |              |                   |
   dns .0.4/24    web .0.10/24   database .0.15/24  employee .0.123/24   remote-employee .123
   BIND :53       httpd :80       MariaDB :3306      (workstation)        (workstation)
                  java :8000
                  flask :9200
```

> Note the masks: the company hosts are configured as **/24** (172.30.0.0/24), but the router interface is **/16** and its address 172.30.255.254 lies *outside* the hosts' /24. See [§10 finding 9](#10-security--configuration-findings-the-setup-is-not-perfect).

---

## 2. Machine inventory

| Machine         | OS               | Interface(s): address              | Network(s)                         | Login             |
|-----------------|------------------|------------------------------------|------------------------------------|-------------------|
| isprouter       | Alpine 3.18      | eth0 10.0.2.15 (DHCP), eth1 192.168.62.254/24 | VirtualBox NAT, fake internet | vagrant / vagrant |
| companyrouter   | AlmaLinux 9.8    | eth1 192.168.62.253/24, eth2 172.30.255.254/16 | fake internet, company LAN  | vagrant / vagrant |
| homerouter      | AlmaLinux 9.8    | eth1 192.168.62.42/24, eth2 172.10.10.254/24 | fake internet, home LAN       | vagrant / vagrant |
| dns             | Alpine 3.18      | eth1 172.30.0.4/24                 | company LAN                        | vagrant / vagrant |
| web             | AlmaLinux 9.8    | eth1 172.30.0.10/24                | company LAN                        | vagrant / vagrant |
| database        | Alpine 3.18      | eth1 172.30.0.15/24                | company LAN                        | vagrant / vagrant |
| employee        | Alpine 3.18      | eth1 172.30.0.123/24               | company LAN                        | vagrant / vagrant |
| remote-employee | AlmaLinux 9.8    | eth1 172.10.10.123/24              | home LAN                           | vagrant / vagrant |
| red             | Debian 13        | eth1 192.168.62.66/24              | fake internet                      | vagrant / vagrant |

Every VM also has an `eth0` Vagrant NAT adapter. `disable-nat.py` switches its link off on every VM **except isprouter**, which needs it as the uplink to the real internet.

---

## 3. What did red need for internet access and to ping web?

On red itself (details in [../red/README.md](../red/README.md)):

1. **One interface on the fake internet**: `eth1` 192.168.62.66/24 on `vboxnet7`.
2. **Default gateway 192.168.62.254 (isprouter)**, made persistent with a `gateway` line on eth1 in `/etc/network/interfaces`. dhcpcd was told not to install a default route from the Vagrant NAT adapter (`nogateway` for eth0 in `/etc/dhcpcd.conf`).
3. **DNS server 192.168.62.254 (unbound on isprouter)** in `/etc/resolv.conf`, plus `search cybersec.internal`. dhcpcd was stopped from overwriting it (`nohook resolv.conf`).
4. Switch off the Vagrant NAT link (`VBoxManage controlvm red setlinkstate1 off`).

Nothing else is needed on red. isprouter already has routes to both LANs and NATs everything out through its eth0. There are **no static routes on red**.

**Ping web:**

| Command on red                  | Result | Why                                                                     |
|---------------------------------|--------|-------------------------------------------------------------------------|
| `ping 172.30.0.10`              | works  | routed red → (isprouter) → companyrouter → web                          |
| `ping www.cybersec.internal`    | works  | red → unbound on isprouter → forward-zone → BIND on dns (172.30.0.4)   |
| `ping www`                      | works  | thanks to `search cybersec.internal` in red's resolv.conf               |
| `ping web`                      | fails  | no record called `web` exists. The VM's hostname is `web`, but DNS only knows `www` |
| `ping web.cybersec.internal`    | fails  | same reason (NXDOMAIN)                                                  |

So ping works on IP and on the **DNS name** `www.cybersec.internal`, but **not on the hostname** `web`. To make `web` work, add `web IN A 172.30.0.10` to the zone (or `web IN CNAME www`), or add an `/etc/hosts` entry on red.

**Before the fix, DNS didn't work at all.** At the start, the lab's Ansible setup had not completed: BIND wasn't installed, so `cybersec.internal` names did not resolve anywhere. See [§11](#11-what-i-had-to-repair-to-get-the-lab-working).

---

## 4. Default gateway of each machine

Values from `ip route` on each machine:

| Machine         | Default gateway                    | Configured in                                                  |
|-----------------|------------------------------------|----------------------------------------------------------------|
| isprouter       | 10.0.2.2 (VirtualBox NAT) via eth0 | DHCP on eth0 (`iface eth0 inet dhcp`)                         |
| companyrouter   | 192.168.62.254 (isprouter)         | NetworkManager, `System eth1`, `ipv4.gateway`                 |
| homerouter      | 192.168.62.254 (isprouter)         | NetworkManager, `System eth1`, `ipv4.gateway`                 |
| dns             | 172.30.255.254 (companyrouter)     | `gateway` line in `/etc/network/interfaces`                   |
| web             | 172.30.255.254 (companyrouter)     | NetworkManager, `System eth1`                                 |
| database        | 172.30.255.254 (companyrouter)     | `/etc/network/interfaces`                                      |
| employee        | 172.30.255.254 (companyrouter)     | `/etc/network/interfaces`                                      |
| remote-employee | 172.10.10.254 (homerouter)         | NetworkManager, `System eth1`                                 |
| red             | 192.168.62.254 (isprouter)         | `gateway` line in `/etc/network/interfaces`                   |

On the Alpine VMs (dns, database, employee), a second, stale default route `default via 10.0.2.2 dev eth0 metric 202` from the dead NAT adapter is still in the table. It has a worse metric than the real one (metric 1), so it's harmless but confusing.

---

## 5. DNS server of each machine

| Machine         | Resolver (`/etc/resolv.conf`)       | Notes                                                                       |
|-----------------|-------------------------------------|-----------------------------------------------------------------------------|
| isprouter       | 10.0.2.3 (VirtualBox NAT DNS)       | from DHCP on eth0. isprouter *itself* serves DNS to the others with unbound |
| companyrouter   | 172.30.0.4 (dns)                    | set by `dns.yml` (nmcli, on `System eth2`)                                  |
| homerouter      | 192.168.62.254 (isprouter)          | set by `dns.yml`                                                            |
| dns             | 192.168.62.254 (isprouter)          | set by `dns.yml`. BIND also forwards non-local queries to 192.168.62.254   |
| web             | 172.30.0.4 (dns)                    | set by `dns.yml`                                                            |
| database        | 172.30.0.4 (dns)                    | set by `dns.yml`                                                            |
| employee        | 172.30.0.4 (dns)                    | set by `dns.yml`                                                            |
| remote-employee | 192.168.62.254 (isprouter)          | set by `dns.yml`                                                            |
| red             | 192.168.62.254 (isprouter)          | my configuration                                                            |

**Resolution chain:**

```
company hosts ──> BIND on dns (172.30.0.4)
                    ├─ cybersec.internal: authoritative (zone file /var/bind/cybersec.internal)
                    └─ everything else:   forwarder ──> unbound on isprouter

fake internet / home hosts ──> unbound on isprouter (192.168.62.254)
                    ├─ cybersec.internal: forward-zone ──> BIND on dns (172.30.0.4)
                    └─ "."               forward-zone ──> 10.0.2.3 (VirtualBox NAT DNS) ──> internet
```

The repo also contains `ansible/files/dns/etc/cybersec-internal.conf`, an unbound `local-data` version of the zone. **No playbook uses it**, so it's dead config.

---

## 6. Static IP or DHCP?

**Every lab interface is static.** There is no DHCP server in any of the three lab networks: the `vboxnet7` DHCP server is disabled, and internal networks have none.

| Interface                         | Addressing                                         |
|-----------------------------------|----------------------------------------------------|
| all `eth1`/`eth2` lab interfaces  | static (written by Vagrant or NetworkManager)      |
| `eth0` on every VM (Vagrant NAT)  | DHCP from VirtualBox's built-in NAT DHCP (10.0.2.15) |
| host laptop on `vboxnet7`         | static 192.168.62.1 (host-only adapter)           |

Only isprouter actually *uses* a DHCP address: eth0 10.0.2.15 with gateway 10.0.2.2. On the others the NAT link is down, so their `eth0` has no carrier. The main `Vagrantfile` still has a `# TODO DHCP` for employee, so a DHCP server in the company LAN is probably a future exercise.

---

## 7. How many networks are there really?

**Three lab networks** that connect machines to each other:

1. **Fake internet**, 192.168.62.0/24: VirtualBox host-only network `vboxnet7`. Members: isprouter, companyrouter, homerouter, red, and the host laptop.
2. **Company LAN**, 172.30.0.0/16: VirtualBox internal network `internal-company-lan`. Members: companyrouter, dns, web, database, employee.
3. **Employee home LAN**, 172.10.10.0/24: VirtualBox internal network `employee-home-lan`. Members: homerouter, remote-employee.

**Plus the VirtualBox NAT networks.** The template diagram draws "one" 10.0.2.0/24 network, but VirtualBox **NAT mode gives every VM its own private, isolated NAT network**. All of them use 10.0.2.0/24 with gateway 10.0.2.2, and VMs cannot reach each other through it. With 9 VMs, that's **9 separate NAT networks**. Only isprouter's is still in use; the other 8 are link-down.

So: **3 lab networks + 9 per-VM NAT networks = 12 networks**, of which **4 carry traffic** (3 lab networks plus isprouter's NAT).

---

## 8. Static routes: which, where, and how to make them persistent

| Where             | Route                                       | Why                                         | Persistent via                                              |
|-------------------|---------------------------------------------|---------------------------------------------|-------------------------------------------------------------|
| **isprouter**     | `172.30.0.0/16 via 192.168.62.253`          | reach the company LAN behind companyrouter  | `up ip route add ...` line in `/etc/network/interfaces` (from `routing.yml`) |
| **isprouter**     | `172.10.10.0/24 via 192.168.62.42`          | reach the home LAN behind homerouter        | same                                                        |
| companyrouter     | none (directly connected + default → isprouter) | n/a                                     | n/a                                                         |
| homerouter        | none (directly connected + default → isprouter) | n/a                                     | n/a                                                         |
| everything else   | only a default gateway                      | n/a                                         | see §4                                                      |

isprouter is the only machine that needs real static routes: it's the only one that has to know about networks that aren't directly connected and aren't behind its default gateway.

Routing also needs **IP forwarding** on all three routers: `net.ipv4.ip_forward = 1`, set persistently by Ansible's `ansible.posix.sysctl`, which writes `/etc/sysctl.conf`. All three were verified at `1`.

**Making a static route persistent, per OS:**

Alpine / Debian (ifupdown): add to the iface stanza in `/etc/network/interfaces`
```
    up ip route add 172.30.0.0/16 via 192.168.62.253
```

AlmaLinux (NetworkManager):
```bash
nmcli connection modify "System eth1" +ipv4.routes "172.30.0.0/16 192.168.62.253"
nmcli connection up "System eth1"
```

Temporary only (gone after a reboot):
```bash
ip route add 172.30.0.0/16 via 192.168.62.253
```

On isprouter the two `up` lines sit at the end of the file, after the `eth1` stanza, so ifupdown runs them when eth1 comes up.

**Side effect: ICMP redirects.** red sends traffic for 172.30.0.0/16 to isprouter. isprouter forwards it back out the same interface to companyrouter, and sends red an ICMP redirect ("use 192.168.62.253 directly"). Debian accepts redirects, so `traceroute` from red shows **192.168.62.253 as the first hop**, and isprouter is skipped from then on. Return traffic from the company LAN goes companyrouter → red directly anyway, because companyrouter is on the same subnet.

---

## 9. Purpose of each machine, and what's essential on it

| Machine         | Role                                                    | Essential processes / packages                                                                            | Listening (from the network)             |
|-----------------|---------------------------------------------------------|----------------------------------------------------------------------------------------------------------|------------------------------------------|
| isprouter       | "the ISP": edge router to the real internet, NAT, public DNS resolver, Ansible control node | `ip_forward=1`, **nftables** (input filter + `masquerade` on eth0), **unbound**, sshd, ansible-core, sshpass | 22/tcp, 53/tcp+udp on 192.168.62.254 |
| companyrouter   | router between fake internet and company LAN            | `ip_forward=1`, NetworkManager, sshd. firewalld is **not** active                                        | 22/tcp, 111/tcp+udp (rpcbind)           |
| homerouter      | router between fake internet and employee home LAN      | `ip_forward=1`, NetworkManager, sshd                                                                     | 22/tcp, 111/tcp+udp (rpcbind)           |
| dns             | authoritative DNS for `cybersec.internal` + recursive forwarder for the company | **bind** (named 9.18), python3 (for Ansible)                                       | 22/tcp, 53/tcp+udp on all interfaces    |
| web             | company web server                                      | **httpd** (`/` static site; reverse proxy `/cmd` `/exec` `/assets` → :8000 and `/services` → :9200), **java** `insecurewebapp` (`/opt/insecurewebapp/app.jar`, :8000), **flaskapp** (`/opt/flask/app.py`, :9200, debug mode, talks to MariaDB) | 22, 80, 111, 8000, 9200 |
| database        | company database                                        | **mariadb** (database `db_services`, user `toor`), python3 + py3-pymysql (for Ansible)                   | 22/tcp, 3306/tcp on 0.0.0.0             |
| employee        | internal workstation                                    | sshd                                                                                                     | 22/tcp                                  |
| remote-employee | home-office workstation (will probably reach the company through a VPN later) | NetworkManager, sshd                                                             | 22/tcp, 111/tcp+udp                     |
| red             | attacker                                                | nmap, dnsutils, tcpdump, curl, netcat, sshpass                                                           | 22/tcp                                  |

---

## 10. Security / configuration findings: the setup is not perfect

| #  | Finding                                                                                                                         | Impact                                                                                     |
|----|---------------------------------------------------------------------------------------------------------------------------------|--------------------------------------------------------------------------------------------|
| 1  | **DNS zone transfer allowed from anywhere** (`allow-transfer { any; }`, and it's also BIND's default). See [dns-zone-transfer.md](./dns-zone-transfer.md). | anyone on the fake internet can map the internal network                     |
| 2  | **No firewall between the fake internet and the company LAN.** firewalld is inactive on companyrouter, and isprouter's nftables has no `forward` chain. | red reaches MariaDB :3306, the java app :8000 and the Flask debugger :9200 directly |
| 3  | **Flask runs with `debug=True` on 0.0.0.0:9200.** The Werkzeug debugger is exposed (its PIN is even printed in the journal).   | remote code execution risk                                                                 |
| 4  | **MariaDB listens on 0.0.0.0:3306**, and the credentials (`toor`/`summer`, root `rootpassword`) are in plain text in `ansible/database.yml`. | database reachable from the "internet"                                                  |
| 5  | **BIND is an open recursive resolver** (`recursion yes` + `allow-query { any; }`) and also listens on its NAT address 10.0.2.15. | abuse for DNS amplification / cache snooping                                               |
| 6  | **PTR records are in the forward zone**, so BIND ignores them (`ignoring out-of-zone data (172.30.0.4.in-addr.arpa)`). | reverse DNS doesn't work (`dig -x 172.30.0.10` returns nothing)                     |
| 7  | **DNS names ≠ hostnames**: the zone only has `dns` and `www`. There are no records for `web`, `database`, `employee` or the routers. | `ping web` fails                                                         |
| 8  | **Password SSH with `vagrant`/`vagrant` on every VM, and passwordless sudo.**                                                    | one leaked default password = root on everything                                           |
| 9  | **Subnet mismatch in the company LAN**: hosts use /24, companyrouter uses /16, and the gateway 172.30.255.254 lies outside the hosts' /24. It only works because of an `onlink` route (Alpine) or an automatic host route (NetworkManager). | fragile, and confusing for DHCP later. The hosts should be /16 |
| 10 | **rpcbind (111) is exposed** on all AlmaLinux machines, which don't need it.                                                     | needless attack surface                                                                     |
| 11 | Stale `default via 10.0.2.2 dev eth0` routes and DHCP-written `resolv.conf` files on the Alpine VMs point at the dead NAT.       | DNS broke after `disable-nat.py`, before Ansible fixed it                                   |
| 12 | Hosts accept ICMP redirects (seen on red).                                                                                      | redirect-based MITM is possible on the fake internet                                        |
| 13 | Unused file `ansible/files/dns/etc/cybersec-internal.conf`.                                                                     | dead config                                                                                 |

---

## 11. What I had to repair to get the lab working

When I started, only `routing.yml` had taken effect. The rest of `run-on-isprouter.sh` failed, so BIND, MariaDB and the web apps were not installed. Root causes and fixes, in order:

| Problem                                                                                   | Root cause                                                                                                                   | Fix                                                                                                               |
|-------------------------------------------------------------------------------------------|------------------------------------------------------------------------------------------------------------------------------|-------------------------------------------------------------------------------------------------------------------|
| `alpine-reboot-fix.yml` and `dns.yml` failed on **dns**: `/usr/bin/python: not found`     | the Vagrant provisioner's `apk add python3` hadn't installed python3 on dns                                                   | on dns: `nameserver 192.168.62.254` in `/etc/resolv.conf` (its old 10.0.2.3 is unreachable with NAT off), then `apk add python3`, then rerun `sudo ./run-on-isprouter.sh` on isprouter |
| **web**: `Could not resolve host: mirrors.almalinux.org`                                   | web had no DNS server at all. `dns.yml` sets it, but `dns.yml` had failed earlier on dns                                     | fixed by the step above (`dns.yml` now completes)                                                                 |
| **database**: `Destination directory /etc/my.cnf.d does not exist`                         | Ansible's `package` module reported "ok" for mariadb on Alpine **without installing it**                                     | `sudo apk add mariadb mariadb-client py3-pymysql` on database, then `sudo ansible-playbook -i inventory.yml database.yml` |
| **web** `/services` returned 503; `flaskapp.service` failed with `Failed to locate executable /usr/bin/python` | bug in the template: AlmaLinux 9 has only `/usr/bin/python3`                                                                 | fixed `ExecStart` to `/usr/bin/python3` in `ansible/files/web/flaskapp.service` **and** on web (`systemctl daemon-reload && systemctl restart flaskapp`) |

After this, the lab's own check (`sudo ansible-playbook --inventory inventory.yml check.yml` on isprouter) passed on all hosts with 0 failures.

**Changes made on the VMs** (so they can be reproduced or undone):

- dns: `resolv.conf` → 192.168.62.254, `python3` installed. A backup `/etc/bind/named.conf.orig` was left behind by the zone-transfer tests; the active `named.conf` is the original lab config again.
- database: mariadb packages installed by hand.
- web: `flaskapp.service` fixed.
- employee: `bind-tools` installed temporarily for the zone-transfer tests, then removed.
- red: `sshpass` installed.
- Full playbook runs of `run-on-isprouter.sh` (twice) and `database.yml`.

---

## 12. Useful commands for re-checking this

**On red:** check that every lab address answers, then the open ports of the company LAN as seen from the "internet"
```bash
for ip in 192.168.62.254 192.168.62.253 192.168.62.42 172.30.255.254 172.30.0.4 \
          172.30.0.10 172.30.0.15 172.30.0.123 172.10.10.254 172.10.10.123; do
  printf "%-15s " $ip; ping -c1 -W2 $ip >/dev/null && echo ok || echo FAIL
done

nmap -Pn -sT 172.30.0.0/24 --top-ports 1000
```

**On any machine** (Alpine uses busybox: no `ip -br`, use `ip a` / `netstat -tulpn`):
```bash
ip a; ip r; cat /etc/resolv.conf; cat /proc/sys/net/ipv4/ip_forward
```

**AlmaLinux / Debian only** (`nmcli`: AlmaLinux only):
```bash
sudo ss -tulpn
nmcli -g ipv4.method,ipv4.addresses,ipv4.gateway,ipv4.dns,ipv4.routes c show "System eth1"   # AlmaLinux
```

**On isprouter:** lab health check
```bash
cd ~/ansible && sudo ansible-playbook --inventory inventory.yml check.yml
```
