# Lesson 3: answers

**[→ How to test](#how-to-test)**

Short answers to every question of [lesson 3 theory](https://hogenttin.github.io/cybersecurity-advanced/lesson-3/theory/) and [lab](https://hogenttin.github.io/cybersecurity-advanced/lesson-3/lab/). Full write-up: [ssh-access-and-tunneling.md](./ssh-access-and-tunneling.md).

**Theory:** [SSH essentials](#t1-essential-elements-to-configure-ssh) · [Bastion](#t2-jump--bastion-host) · [-L vs -R](#t3-local-vs-remote-port-forwarding) · [SOCKS](#t4-socks)
**Lab:** [Client config](#l1-ssh-client-config) · [Port forwarding questions](#l2-port-forwarding-questions) · [Expectations checklist](#l3-expectations-checklist) · [How to test](#how-to-test)

---

## Theory

### T1. Essential elements to configure SSH
| Element | Answer |
|---|---|
| Keys instead of user/password | `ssh-keygen -t ed25519`, then put the **public** key on the server (`ssh-copy-id`). Login proves possession of the private key; no secret crosses the network and brute force becomes useless. Then set `PasswordAuthentication no`. |
| `authorized_keys` | `~/.ssh/authorized_keys` **on the server**: the public keys allowed to log in as that user. Permissions: 700 on `~/.ssh`, 600 on the file. |
| `known_hosts` | `~/.ssh/known_hosts` **on the client**: the host keys of servers you trust (TOFU, trust on first use). If a host key changes you get a warning: possible man-in-the-middle. |
| Client + server config | Client: `~/.ssh/config` (`Host web` → `HostName`, `User`, `IdentityFile`, `ProxyJump`), so `ssh csa-web` just works. Server: `/etc/ssh/sshd_config` + `sshd_config.d/*.conf` (first value wins), e.g. `PasswordAuthentication no`, `PermitRootLogin no`. Check with `sshd -t`, then reload. |
| Passphrase vs password | A **password** is checked by the server and sent (encrypted) to it, so it can be guessed or brute-forced remotely. A **passphrase** only encrypts the private key file locally and never leaves your machine. It protects you if the key file is stolen. Use `ssh-agent` so you only type it once. |

### T2. Jump / bastion host
One hardened, monitored server that is the **only** SSH entry point into an internal network (`ssh -J bastion target`).
Why a company uses one:
- a single place to open in the firewall
- one place to log and audit access
- the internal servers' SSH is not exposed to the internet
- easy to revoke access
*Here:* companyrouter for the company LAN, homerouter for the home LAN.

### T3. Local vs remote port forwarding
- **`-L` (local):** opens a port **on the client**; connections to it go through the tunnel to a destination the **server** can reach. *Use case:* `ssh -L 8080:172.30.0.10:80 csa-companyrouter` lets you browse the internal website from your laptop.
- **`-R` (remote):** opens a port **on the server**; connections to it come back through the tunnel to a destination the **client** can reach. *Use case:* from inside the company (database), `ssh -R 0.0.0.0:3306:localhost:3306 companyrouter` exposes the internal DB on the router, through an *outbound* connection the firewall allows.

### T4. SOCKS
A generic proxy protocol (L5): the client tells the proxy "connect me to host:port" and the proxy relays any TCP (SOCKS5 also does UDP and DNS). Unlike `-L` it works for **any destination**, not one fixed port. `ssh -D 1080 csa-companyrouter`, then set the browser or `proxychains` to `socks5://localhost:1080` and you can reach the whole company LAN through the bastion. *When useful:* pivoting during a pentest, browsing internal web apps, or getting around a network that blocks sites.

---

## Lab

### L1. SSH client config
Details: [ssh-access-and-tunneling.md §1](./ssh-access-and-tunneling.md#1-ssh-client-configuration-bastion--jump-host). Config: [`ssh/ssh_config.snippet`](../ssh/ssh_config.snippet).
- **How:**
  - `Host csa-*` entries in `~/.ssh/config`, user `csa`, key `~/.ssh/csa_ed25519`
  - internal hosts use `ProxyJump csa-companyrouter` (home LAN: `csa-homerouter`)
  - `ssh csa-web` works from the laptop
- **Files transferred where:**
  - only the **public key** → `/home/csa/.ssh/authorized_keys` on every VM, plus `/etc/sudoers.d/csa`
  - the private key and the config never leave the host
  - host keys come back → `~/.ssh/known_hosts_csa` on the host
  - nothing is stored on the bastion; ProxyJump only relays the encrypted stream
- **Most secure? No, critically:**
  - the key has no passphrase
  - one key for all machines
  - `accept-new` trusts host keys blindly the first time
  - NOPASSWD sudo
  - the vagrant user + default password/key still exist
  - the bastion isn't hardened or logged separately
  - no MFA
  - **don't** use agent forwarding (`-A`) instead of `-J`: root on the bastion could then use your agent
  [§5](./ssh-access-and-tunneling.md#5-is-this-the-most-secure-method-critical-review)

### L2. Port forwarding questions
The `-R` demo (red reaches the blocked database through companyrouter:3306): [§3](./ssh-access-and-tunneling.md#3-reverse-forwarding--r-reach-the-blocked-database-from-the-fake-internet).

| Question | Answer |
|---|---|
| Why interesting for security? | Any TCP traffic travels inside encrypted SSH, so it passes firewalls and IDS unseen. It's **pivoting**: one foothold + one allowed SSH connection bypasses the whole segmentation (my `-R` demo). Blue team: restrict outbound SSH, `GatewayPorts no`, `AllowTcpForwarding no` where not needed, watch for long sessions and new listeners. |
| When local (`-L`)? | When **you** want to reach a service that only the SSH server (or its network) can reach: internal web/DB from your laptop (examples 1–3). |
| When remote (`-R`)? | When you want to make a service on the **client side** reachable from the server side: "call home" from behind NAT/a firewall, exposing an internal service over an outbound connection. |
| Which is more common in security? | `-L` (and `-D`) is used most for everyday access and pivoting. `-R` is *the* technique when a foothold only has outbound access (egress is usually less filtered), which makes it the most dangerous one for defenders. |
| Why "poor man's VPN"? | It gives encrypted access to a remote network with only an SSH account, no VPN server or client. "Poor man's" because it's per port/app (or SOCKS with `-D`), with no full routing, no central management, TCP only. |

### L3. Expectations checklist
| Expectation | Status / answer |
|---|---|
| SSH to every machine via the bastion, firewall on. What does the firewall need? | Done (all 9 hosts). **Nothing extra** with my firewall: it filters only *forwarded* traffic. SSH *to* companyrouter hits the INPUT chain (open), and companyrouter → internal hosts is the router's own OUTPUT. With a stricter INPUT policy: allow tcp/22 to the bastion only. |
| Keys everywhere, password auth off, extra user | Done: user `csa`, ed25519 key, `PasswordAuthentication no` on all VMs (`ssh/` scripts). |
| Example 1: webpage in the host's browser | `ssh -N -L 8080:172.30.0.10:80 csa-companyrouter` → http://localhost:8080 |
| Example 2: database from the host | `ssh -N -L 13306:172.30.0.15:3306 csa-companyrouter` → `mysql -h 127.0.0.1 -P 13306 -u toor -p` |
| Example 3: both at once | `ssh -N -L 8080:172.30.0.10:80 -L 13306:172.30.0.15:3306 csa-companyrouter` |
| `-L` vs `-R` | see [T3](#t3-local-vs-remote-port-forwarding) |
| `-J`: log in to web without routes | `ssh -J csa@192.168.62.253 csa@172.30.0.10` (= what `ProxyJump` does) |

## How to test
All commands run on the host.
```bash
# every host reachable by name, key-only, through the jump host (those that are running)
for h in companyrouter isprouter homerouter dns web database employee remote-employee red wazuh; do
  printf "%s: " $h; ssh -o ConnectTimeout=8 csa-$h hostname 2>/dev/null || echo FAIL; done

# password login is refused
ssh -o PubkeyAuthentication=no -p 2222 csa@192.168.62.253     # Permission denied (publickey,...)

# local forward: web:80 on the laptop
ssh -N -L 8080:172.30.0.10:80 csa-companyrouter &  curl -I http://localhost:8080   # 301
# SOCKS proxy: browser/curl through the company LAN
ssh -N -D 1080 csa-companyrouter &  curl -k --socks5-hostname localhost:1080 https://172.30.0.10 -o /dev/null -w "%{http_code}\n"
```
