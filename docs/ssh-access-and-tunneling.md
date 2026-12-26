# SSH access, bastion and port forwarding

**[→ How to test](lesson-3-answers.md#how-to-test)**

How I reach every machine over SSH from the host, with the segmentation firewall
on, and how I tunnel to internal services. Toolkit (keys, scripts, config
snippet): [`../ssh/`](../ssh/).

My "host" is the Linux laptop running the lab; it sits on the fake internet at
`vboxnet7` = 192.168.62.1, so it can reach the three fake-internet machines
(isprouter, companyrouter, homerouter, and red) directly, but **not** the internal
LANs (no route, and the firewall blocks it).

---

## 1. SSH client configuration (bastion / jump host)

### Design

- **Direct** from the host: isprouter, companyrouter, homerouter, red (all on the
  fake internet).
- **Company LAN** (dns, web, database, employee): jump through **companyrouter**,
  which has a leg in both the fake internet (192.168.62.253) and the LAN
  (172.30.255.254). It is the natural **bastion** for that zone.
- **Home LAN** (remote-employee): jump through **homerouter**.

The whole thing is one block appended to `~/.ssh/config`
([`../ssh/ssh_config.snippet`](../ssh/ssh_config.snippet)), using `ProxyJump`:

```sshconfig
Host csa-*
    User csa
    IdentityFile ~/.ssh/csa_ed25519
    IdentitiesOnly yes
    StrictHostKeyChecking accept-new
    UserKnownHostsFile ~/.ssh/known_hosts_csa
Host csa-companyrouter
    HostName 192.168.62.253
Host csa-web
    HostName 172.30.0.10
    ProxyJump csa-companyrouter      # <-- the bastion, applied automatically
...
```

Now from the host:

```bash
ssh csa-web          # host -> companyrouter -> web, one command
ssh csa-database
ssh csa-remote-employee   # host -> homerouter -> remote-employee
```

All 9 machines verified reachable this way **with the firewall on**.

### What do you need to configure on the firewall for the bastion?

**Nothing extra, with my firewall.** The companyrouter firewall
([network-segmentation-firewall.md](./network-segmentation-firewall.md)) only
filters the **forward** hook (transit traffic). SSH *to the bastion itself*
(host → companyrouter:22) hits the router's **input** chain, which I left open, so
it works. And when the bastion jumps onward (companyrouter → web:22) that
connection is **originated by the router locally** (output), not forwarded, so it
is also unaffected.

If the firewall also filtered the router's **input** chain (a stricter, more
realistic setup), you would need to **allow inbound TCP/22 to the bastion** from
the fake internet, and ideally *only* to the bastion, not to the internal hosts.
That is exactly the point of a bastion: one small, hardened, allowed entry point
instead of SSH open to every box.

### Keys, and a dedicated user

The lab's stock login is `vagrant/vagrant` (a password, same on every box). I
replaced that with the recommended setup:

- A dedicated user **`csa`** on every machine (`ssh/01-provision-csa.sh`), with
  passwordless sudo.
- A single **ed25519 key** generated on the host (`~/.ssh/csa_ed25519`); only its
  **public** half is installed on the machines.
- **Password authentication disabled** everywhere (`ssh/02-harden-sshd.sh`);
  verified that password login is now refused and only `publickey` is offered.

> Alpine gotcha I hit: `adduser -D` creates a **password-locked** account (`!` in
> `/etc/shadow`), and Alpine's PAM-less OpenSSH then refuses *even key* login to a
> locked account. Fix: set the field to `*` (unlocked, still no password). This is
> the same "locked account" class the repo's git history mentions for AlmaLinux.

### What files are transferred to which machines?

- **Only the PUBLIC key** (`~/.ssh/csa_ed25519.pub`, one line) is written to each
  machine, into `/home/csa/.ssh/authorized_keys`. Plus the small sudoers drop-in
  `/etc/sudoers.d/csa`.
- The **PRIVATE key never leaves the host.** SSH proves possession of it
  cryptographically; it is not sent anywhere.
- With **ProxyJump (`-J`)**, *nothing* is placed on the bastion. The bastion only
  pipes an encrypted byte-stream through to the target (`-W host:port`); the
  authentication to the target happens **end-to-end from the host**, so the
  bastion never sees the key or the target session in clear. (This is the key
  difference from agent forwarding — see §4's critique.)
- **The other direction:** on the first connection each machine's **public host
  key** is sent to the host and stored in `~/.ssh/known_hosts_csa`
  (`StrictHostKeyChecking accept-new` = trust on first use). That is how later
  connections detect a man-in-the-middle.
- The **client config** (`~/.ssh/config`) and the private key stay only on the
  host; nothing about the jump setup is configured on the bastion.

---

## 2. SSH port forwarding — the examples

All run from the host, firewall on. `-L` opens a port on the **local** (client)
side that is tunnelled to a host reachable from the **server** side.

### Example 1 — see the web server's page in the host's browser (`-L`)

```bash
ssh -L 8080:172.30.0.10:80 csa-companyrouter
# then browse http://localhost:8080  (tunnels to web:80 via the bastion)
```

Verified: `curl http://127.0.0.1:8080/` → `Welcome to the cybersec webserver!`

`8080:172.30.0.10:80` = "listen on my localhost:8080; send it through the SSH
connection to companyrouter, which then connects to 172.30.0.10:80."

### Example 2 — access the database from the host (`-L`)

```bash
ssh -L 13306:172.30.0.15:3306 csa-companyrouter
# then: mysql -h 127.0.0.1 -P 13306 -u toor -psummer
```

Verified by reading the MariaDB handshake through the tunnel:
`5.5.5-10.11.11-MariaDB`.

### Example 3 — both at once, one command

```bash
ssh -L 8080:172.30.0.10:80 -L 13306:172.30.0.15:3306 csa-companyrouter
```

Verified: localhost:8080 serves the site (HTTP 200) **and** localhost:13306 talks
to MariaDB, simultaneously. You can stack as many `-L` as you need. Add `-N`
(no remote command) and `-f` (background) for a pure tunnel:
`ssh -f -N -L ... -L ... csa-companyrouter`.

### `-J` — log in to web from the host with no routes added

```bash
ssh -J csa-companyrouter csa@172.30.0.10
```

Verified: reaches web even though `ip route get 172.30.0.10` on the host shows it
would otherwise go out the laptop's normal internet gateway (no LAN route).
`-J` is the command-line form of the `ProxyJump` config line; it is for **getting
an interactive session / running commands** on a host behind a bastion. `-L`/`-R`
are for **forwarding a specific service port**. (They combine:
`ssh -J bastion -L 13306:172.30.0.15:3306 csa@web`.)

---

## 3. Reverse forwarding (`-R`): reach the blocked database from the fake internet

Goal: open a port **on the router** (reachable from the fake internet) that
connects back to the database, so someone on the fake internet can reach the DB
even though the firewall blocks a direct connection. Not made persistent.

**Setup (one-time) on the bastion:** an `-R` listener may only bind a
non-loopback address if sshd allows it:

```sshconfig
# /etc/ssh/sshd_config.d/98-csa-gatewayports.conf on companyrouter
GatewayPorts clientspecified
```

**Open the tunnel from an internal host that can reach the DB** (here `database`
itself plays the insider):

```bash
# on database:
ssh -f -N -R 0.0.0.0:3306:localhost:3306 csa@172.30.255.254
#        └ bind on companyrouter:3306 (all interfaces) ──► back to database:3306
```

**Use it from red (the fake internet):**

```bash
# red, 192.168.62.66:
mysql -h 192.168.62.253 -P 3306 -u toor -psummer
```

Verified: a **direct** `red → 172.30.0.15:3306` is **blocked by the firewall**,
but `red → companyrouter:3306` returns the MariaDB banner `5.5.5-10.11.11-MariaDB`
— the DB is reached **through the router, bypassing the firewall**.

`-R bind:port:host:hostport` = "listen on the **server** (companyrouter) at
`bind:port`, and forward each connection back through the SSH link to the
**client** side, which connects to `host:hostport`." The forward target is
resolved on the **client** (database) side — that is why the client must be able
to reach the DB.

Teardown (done): kill the tunnel, remove the one-off key, set `GatewayPorts` back
to `no`.

---

## 4. Questions

**Why is port forwarding interesting from a security point of view?**
It smuggles arbitrary TCP inside an encrypted SSH session, so it **walks straight
through firewalls and (payload-blind) IDS** — on the wire it just looks like SSH.
That makes it a core **pivoting** tool: from one foothold you reach services you
otherwise couldn't. Offensively it bypasses segmentation (my `-R` demo defeats the
whole company firewall from one internal foothold + one allowed outbound SSH).
Defensively (blue team) you must assume it exists: restrict **egress** SSH, watch
for long-lived SSH sessions and unexpected listeners, disable `GatewayPorts`,
and segment so a single foothold can't reach everything.

**When would you use local forwarding (`-L`)?**
When **you** (on the client) want to reach a service that only the SSH server, or
hosts behind it, can see — you pull a remote service to a local port. Examples 1–3:
reach the internal web server and database from my laptop through the bastion.

**When would you use remote forwarding (`-R`)?**
When you want to expose a service that the **client** can reach to the **server**
side of the connection — you push a local service out, or "connect back". Classic
uses: reach a host stuck behind NAT/a firewall, publish a dev service to a shared
jump box, or (as in §3) an insider exposing an internal service to the outside
over an *outbound* connection that the firewall happily allows.

**Which is more common in security?**
`-L` (and its dynamic cousin `-D`) is the everyday workhorse for reaching/pivoting
into target networks through a jump host. `-R` is the one you reach for when you
**only have outbound connectivity** from a foothold (very common: egress is
usually laxer than ingress) — reverse shells and "call-home" tunnels are `-R`-style
in spirit. So: `-L` is more common overall; `-R` is the key technique for getting
*out of* a restricted network, and it is what makes port forwarding scary for a
blue team.

**Why is SSH port forwarding called a "poor man's VPN"?**
Because it gives you VPN-like reachability — an encrypted tunnel carrying traffic
between networks — without any VPN software or infrastructure, just an SSH account.
With `-L`/`-R` you tunnel individual ports; with **`-D`** you get a **SOCKS proxy**
(dynamic forwarding) that routes many destinations through the tunnel, which is the
closest to a real VPN. It is "poor man's" because it's ad-hoc and per-port/per-app
(no automatic routing of all traffic, no proper client, no central policy) — fine
for a few services, not a managed VPN.

---

## 5. Is this the most secure method? (critical review)

It's a big improvement over `vagrant/vagrant` everywhere, but it is **not** ideal:

1. **The key has no passphrase** (I made it passwordless for lab automation). A
   stolen `~/.ssh/csa_ed25519` = instant access to every machine. *Better:* a
   passphrase + `ssh-agent`, or a hardware-backed key (FIDO2 `ed25519-sk`).
2. **`csa` has `NOPASSWD:ALL` sudo.** Convenient, but key compromise = instant
   root everywhere. *Better:* require a sudo password, or scope sudo to specific
   commands.
3. **One shared key, reused as the human on all hosts.** No per-host or per-user
   isolation and hard to revoke for a single machine. *Better:* an **SSH
   certificate authority** issuing short-lived, per-user certs (also fixes host-key
   trust, see #5), or at least per-scope keys.
4. **The vagrant user and its key still exist** (I kept them as a recovery path).
   In real hardening you'd remove/disable the default account entirely — leaving a
   well-known default user is a liability.
5. **Host-key trust is TOFU** (`accept-new`). The first connection could be
   MITM'd. *Better:* distribute a known `known_hosts`, or sign host keys with an
   SSH CA (`@cert-authority`).
6. **Single bastion = single point of compromise.** Own companyrouter and you can
   reach the whole company LAN. Mitigate: harden and heavily monitor the bastion,
   restrict it to forwarding only (`ForceCommand`/`PermitTTY no` for a pure jump
   account), add MFA, and log all sessions.
7. **Use `-J`, never `-A` (agent forwarding), through an untrusted bastion.** `-J`
   keeps authentication end-to-end from the host; `-A` exposes your agent socket on
   the bastion, so a compromised bastion could use your agent to authenticate
   onward as you. My config uses ProxyJump only.
8. **`GatewayPorts` + reverse tunnels are a real exfil/bypass risk** (§3). Keep it
   `no`, and on the blue-team side restrict outbound SSH from internal hosts so an
   insider can't build the tunnel in the first place.

Reverting all of this: `ssh/99-unharden-sshd.sh` re-enables password auth
(needed if you want to re-run the lab's password-based Ansible), delete the `csa`
user to undo the account, and remove the `Host csa-*` block from `~/.ssh/config`.
