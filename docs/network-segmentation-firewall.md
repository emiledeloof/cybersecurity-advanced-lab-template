# Network segmentation: companyrouter as a firewall

**[→ How to test](#4-verification-requirements-met)**

This documents **why** and **how** I turned companyrouter into a network-based
firewall so that an attacker on the fake internet (red) can no longer touch the
internal company machines, while the website stays reachable and the internal
machines keep internet access.

- Ruleset + scripts: [`../companyrouter/`](../companyrouter/) (`segmentation.nft`,
  `apply-firewall.sh`, `disable-firewall.sh`, `README.md`).
- The attacks this defends against: [red-team-attacks.md](./red-team-attacks.md).

---

## 1. Concept questions

### What is an "attack vector"?

An **attack vector** is a path or method an attacker can use to reach and
compromise a target — an exposed port/service, a set of credentials, a vulnerable
web endpoint, a protocol that leaks data, etc. The sum of all vectors is the
**attack surface**. In lesson 1/this lesson, red's attack vectors into the company
included: SSH (22) on every host, the RCE web app (80/8000), MariaDB (3306), the
DNS server (53/AXFR), rpcbind (111). **Reducing the attack vector/surface** means
removing or blocking as many of those paths as possible. A network firewall does
this by making whole services unreachable from the untrusted side.

### Is there already network segmentation on the internal company network?

**Not really — only physical/routing separation, no filtering.** VirtualBox puts
the company LAN on its own internal network (`internal-company-lan`) and the home
LAN on another, and companyrouter/homerouter route between them and the fake
internet. But **routing is not segmentation**: companyrouter forwards *everything*
between the fake internet and the company LAN with no restrictions (its forward
path had an empty ruleset and `ip_forward=1`). So from red there was no difference
between "being on the internet" and "being inside the company" — the whole point
of this exercise. True segmentation adds **access control** (a firewall) between
the zones, not just a router.

### What is a DMZ? Which machines belong in it here? Multiple ways?

A **DMZ** (demilitarized zone) is a separate network segment for hosts that must
be reachable from the untrusted outside (public-facing servers), kept apart from
the trusted internal network. If a DMZ host is compromised, the attacker is still
not on the internal LAN. Classic rules: *outside → DMZ* allowed only on the
published service ports; *DMZ → inside* denied (or tightly limited); *inside →
anywhere* allowed.

- **In this environment the DMZ host is `web`** (172.30.0.10) — it's the only
  machine that must answer the outside world (the website). `dns` *could* also be
  considered DMZ-worthy if it had to serve the internet, but here external clients
  resolve through isprouter's unbound, so dns stays internal.
- **Multiple ways to build it, yes:**
  1. **Logical / rule-based DMZ (what I implemented):** keep web physically in the
     company LAN but let the firewall expose only `web:80` to the outside. Simple,
     no VM surgery, fully reversible. Weakness: if web is popped, it's already on
     the internal L2 segment with the database.
  2. **Physical DMZ segment:** give companyrouter a third interface on a new
     VirtualBox internal network (e.g. `company-dmz`, 172.30.1.0/24), move web
     there, and write three-zone rules (WAN→DMZ:80, DMZ→LAN only to db:3306,
     LAN→anywhere). Stronger isolation, more work, and it changes the topology.
  3. A dedicated firewall VM in front of the LAN instead of using companyrouter.

  I chose option 1 for this lab: it meets every requirement, needs no changes to
  the other VMs, and is trivial to revert. Option 2 is the "better" real-world
  design and is described in [companyrouter/README.md](../companyrouter/README.md#alternative-a-real-physical-dmz).

### What can be annoying about segmentation? (client ↔ server interaction)

Segmentation **breaks connectivity that you actually wanted**, and you have to
re-allow each legitimate flow by hand. The classic trap is **client ↔ server
interaction across a zone boundary**:

- A **DMZ web server almost always needs the internal database.** If you move web
  to a DMZ and block DMZ→LAN, the app can't reach MariaDB and the site breaks. You
  then must poke a specific hole (DMZ→db:3306 only).
- **DNS:** here, blocking fake-internet→LAN also blocks isprouter's resolver from
  reaching the internal DNS, so external clients can no longer resolve
  `*.cybersec.internal` (see §4). 
- Return traffic, health checks, monitoring, logging, NTP, package updates — each
  is a flow that a strict default-deny firewall will drop until you allow it.

In **my** topology web and database are in the **same** segment (both
172.30.0.0/16), so web→db does **not** cross companyrouter and keeps working — I
verified it (`DB-REACHABLE`, flask `/services` shows "success"). The annoyance
would appear the moment web is moved into a separate DMZ (option 2 above).

---

## 2. Design of the firewall

companyrouter sits between two zones:

```
  eth1 = 192.168.62.253  -> fake internet 192.168.62.0/24   = UNTRUSTED (WAN)
  eth2 = 172.30.255.254  -> company LAN   172.30.0.0/16     = TRUSTED  (LAN)
```

I filter **only the `forward` hook** (traffic routed *through* the router),
leaving the router's own input/output alone. That keeps companyrouter itself
reachable/manageable and makes the change easy to reason about and revert.

Policy: **default DROP** for forwarded traffic, with a few explicit allows:

| Rule                                               | Purpose                                            |
|----------------------------------------------------|----------------------------------------------------|
| `ct state invalid drop`                            | hygiene                                             |
| `ct state established,related accept`              | let replies to allowed sessions back through        |
| `iifname eth2 accept`  (LAN → anywhere)            | internal machines keep full **internet** access     |
| `iifname eth1 oifname eth2 ip daddr 172.30.0.10 tcp dport 80 accept` | **only** HTTP to the web server from outside |
| `iifname eth1 oifname eth2 … log` then policy drop | everything else outside→inside is logged and dropped |

The full file is [`../companyrouter/segmentation.nft`](../companyrouter/segmentation.nft).

**Why nftables and not firewalld/iptables?** The lab brief recommends nftables:
it's the modern successor to iptables (one tool for v4/v6, atomic reloads, nicer
syntax), and firewalld is really aimed at host-based firewalling on a single
machine rather than a router doing forward-filtering. I write one `forward` chain
directly, which is exactly what a network firewall needs. (On this AlmaLinux 9
router neither firewalld nor nftables was even installed; I installed nftables.)

---

## 3. Applying it (and reproducing it)

On companyrouter (files copied from this repo's `companyrouter/` dir):

```bash
cd companyrouter
./apply-firewall.sh        # installs nftables, deploys the rules, enables at boot
```

Or by hand, which is what the script does:

```bash
sudo dnf install -y nftables
sudo install -D -m0644 segmentation.nft /etc/nftables/segmentation.nft
echo 'include "/etc/nftables/segmentation.nft"' | sudo tee -a /etc/sysconfig/nftables.conf
sudo nft -c -f /etc/nftables/segmentation.nft     # syntax check
sudo nft -f /etc/nftables/segmentation.nft        # load now
sudo systemctl enable --now nftables              # persist across reboots
```

Persistence: `nftables.service` loads `/etc/sysconfig/nftables.conf`, which now
`include`s our file, so the ruleset returns after a reboot.

The one allowed change on red (see §4): a static hosts entry
`172.30.0.10 www.cybersec.internal` in `/etc/hosts`.

---

## 4. Verification: requirements met

Run from **red** with the firewall active:

| Requirement                                              | Test                                             | Result |
|---------------------------------------------------------|--------------------------------------------------|--------|
| Browsing http://www.cybersec.internal works from outside | `curl http://www.cybersec.internal/`             | **200 OK** |
| Company machines still have internet                      | ping/curl from web & database (via RCE/jump)     | **ICMP + DNS + HTTPS ok** |
| red can't ping internal hosts                             | `ping 172.30.0.4/.10/.15/.123`                   | all **FAIL** |
| red can't SSH into internal hosts                         | `ssh vagrant@172.30.0.123`                        | **timed out** |
| red can't reach the database                              | connect `172.30.0.15:3306`                        | **unreachable** |
| red can't reach the vulnerable app ports directly         | connect `web:8000` / `web:9200`                   | **timed out** |

The firewall logs the drops (`dmesg` / `journalctl -k` on companyrouter):

```
FW-DROP-WAN2LAN: IN=eth1 OUT=eth2 SRC=192.168.62.66  DST=172.30.0.4  PROTO=UDP DPT=53
FW-DROP-WAN2LAN: IN=eth1 OUT=eth2 SRC=192.168.62.254 DST=172.30.0.4  PROTO=UDP DPT=53
```

### Why red needs a manual DNS entry (be mindful!)

With segmentation on, `www.cybersec.internal` **stopped resolving** from red once
unbound's cache expired. Reason: red asks the resolver **unbound on isprouter**
(192.168.62.254); unbound forwards the `cybersec.internal` zone to **BIND on dns**
(172.30.0.4). But isprouter is on the *fake internet*, so `isprouter → dns:53` is
exactly the outside→inside traffic the firewall now drops (confirmed in the drop
log above). So:

- The **website** (web:80) is allowed through, but **name resolution** of internal
  names from outside is not — and shouldn't be, because letting isprouter query
  dns would also re-expose dns (and its zone transfer) to the fake internet.
- Fix, explicitly permitted by the assignment: add a static entry on red:
  `echo '172.30.0.10 www.cybersec.internal' | sudo tee -a /etc/hosts`.
  This is a name→IP mapping only (no routing/IP change), so it doesn't violate
  "no network changes on red". After it, browsing by name works regardless of DNS.
- **When is this needed?** Only when an outside client must resolve an *internal*
  name while the firewall blocks its resolver from the internal DNS. In the real
  world you'd instead run **split-horizon DNS** (a public record for the public IP
  of the site). A hosts entry is the lab-scale equivalent.

---

## 5. Functionality lost by the segmentation (overview)

What no longer works from the fake internet / home LAN, by design:

| Lost capability                                                      | Who's affected                | Intended? |
|---------------------------------------------------------------------|-------------------------------|-----------|
| Ping / any ICMP to internal hosts                                   | red, remote-employee          | yes       |
| SSH from outside to any internal host (dns/web/db/employee)         | admins from outside, attacker | yes (use a jump host inside, e.g. via companyrouter) |
| Direct access to MariaDB :3306                                      | everyone outside              | yes       |
| Direct access to web's app ports :8000 (Java) and :9200 (Flask)    | everyone outside              | yes (only :80 is public) |
| Resolving `*.cybersec.internal` from outside via isprouter/unbound  | red, remote-employee          | yes → use hosts entry / split DNS |
| DNS zone transfer of `cybersec.internal` from the fake internet     | attacker                      | yes (nice side effect) |
| Any outside→inside flow not explicitly allowed                      | everyone outside              | yes       |

Still working (verified): website on :80 from outside; internet access for all
company machines; web↔database (same segment); internal-to-internal traffic.

**Management impact to be aware of:** because outside→inside SSH is now blocked,
to administer internal machines you connect **through** an inside host — e.g.
`ssh` to companyrouter (its own input chain is open) and jump onward to
dns/web/database, or add a specific jump-host allow rule.

---

## 6. Reverting (easy, and documented)

```bash
cd companyrouter
./disable-firewall.sh              # temporary: flush the table from the kernel
./disable-firewall.sh --permanent  # also stop/disable the service + remove include
```

By hand:

```bash
sudo nft delete table inet segmentation      # off now; returns on reboot
# permanent off:
sudo systemctl disable --now nftables
sudo sed -i '\#segmentation.nft#d' /etc/sysconfig/nftables.conf
```

After reverting, red can reach everything again (the lab's original "insecure"
state). I used exactly this to run the open/closed/filtered comparison below.

---

## 7. Open vs. closed vs. filtered (final nmap exercise)

Scanning **web** on ports **80, 22, 666** from red, with the firewall ON, then
"insecure again" (firewall flushed), then restored:

```bash
nmap -Pn -p 22,80,666 172.30.0.10
```

| Port | Firewall ON (segmented) | Firewall OFF (insecure) | Why                                             |
|------|-------------------------|-------------------------|-------------------------------------------------|
| 80   | **open**                | **open**                | Apache is listening *and* the firewall allows :80 |
| 22   | **filtered**            | **open**                | sshd is listening, but the firewall silently drops the packets |
| 666  | **filtered**            | **closed**              | nothing listens on 666; firewall hides it when on |

**What the three states mean:**

- **open** — something is listening and you got a positive response
  (TCP SYN → SYN/ACK). Port 80 in both scans.
- **closed** — the host is reachable and replied, but **nothing is listening**: the
  kernel sent a **TCP RST**. Port 666 with the firewall off. "Closed" tells you the
  host is up and the port simply has no service.
- **filtered** — nmap got **no answer at all** (no SYN/ACK, no RST): a firewall
  **dropped** the packet. nmap can't tell whether a service is there. Ports 22 and
  666 with the firewall on.

**The key lesson:** *closed vs. filtered* reveals whether a **firewall** is in the
path. With the firewall **off**, 666 is **closed** (reachable host, no service,
RST returned) and 22 is **open**. With the firewall **on**, both 22 and 666 become
**filtered** — the DROP policy makes them indistinguishable and invisible, which is
exactly what you want: the attacker can no longer even tell what's running behind
the firewall. (If the firewall used `reject` instead of `drop`, those ports would
show as **closed** instead of **filtered**, because reject sends an RST/ICMP back —
dropping is stealthier.)
