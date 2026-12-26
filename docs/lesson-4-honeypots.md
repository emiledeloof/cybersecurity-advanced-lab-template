# Lesson 4: Honeypots (Cowrie on companyrouter)

**[→ How to test](#how-to-test)**

Answers to [lesson 4 theory](https://hogenttin.github.io/cybersecurity-advanced/lesson-4/theory/) and [lab](https://hogenttin.github.io/cybersecurity-advanced/lesson-4/lab/). Lab results tested from red on 2026-12-21.

**Theory:** [Honeypot](#t1-what-is-a-honeypot) · [Types](#t2-types-of-honeypots) · [Honey/canary tokens](#t3-honeytokens--canarytokens) · [Docker security](#t4-docker-from-a-security-standpoint)
**Lab:** [Why the router?](#l1-why-companyrouter) · [sshd → 2222](#l2-move-sshd-to-port-2222) · [Install cowrie](#l3-install-and-run-cowrie-on-port-22) · [Verify 2222](#l4-real-ssh-still-works-on-2222) · [Attack results](#l5-attacking-the-honeypot) · [Docker as a service](#l6-docker-as-a-service) · [Docker socket](#l7-docker-deepdive-dockersock) · [Other honeypots](#l8-other-honeypots) · [How to test](#how-to-test)

---

## Theory

### T1. What is a honeypot?
A decoy system or service with **no real production use**. Any interaction with it is therefore suspicious. Goals:
- **detect** attackers early
- **learn** their tools, credentials and commands
- **waste their time**
Its value comes entirely from logging and monitoring.

### T2. Types of honeypots
| By | Types |
|---|---|
| **Interaction** (function) | **Low:** emulates a banner/service, safe, little info. **Medium:** emulated shell/filesystem (Cowrie). **High:** a real OS/service, most info but most risk (it *can* really be compromised). |
| **Use** | **Production:** inside a company network for detection, early warning. **Research:** studying attackers and malware (often internet-facing, e.g. T-Pot). |
| **Goal / target** | **Server** honeypots wait for attackers (SSH: Cowrie/endlessh, web: honeyup, ICS: conpot, malware capture: dionaea). **Client** honeypots actively visit malicious sites. **Honeynet:** a whole network of honeypots. **Tarpit:** slow the attacker down (endlessh). |

### T3. Honeytokens / canarytokens
- **Honey/canary token:** a fake piece of **data**, not a system, that alerts you when someone uses or opens it. Examples: fake AWS keys, a credential in a config file, a Word document or URL that "phones home", a DNS name, a fake DB record.
- **Difference from a honeypot:** a honeypot is a whole system the attacker interacts with. A token is a cheap tripwire you can drop anywhere (file shares, code repos, mailboxes). It only signals "someone touched this" and offers no interaction.

### T4. Docker from a security standpoint
- **Virtualisation, emulation or simulation?** **OS-level virtualisation (containerisation).** It is not a type 1/2 hypervisor: containers share the **host kernel** and are isolated with namespaces + cgroups. Not emulation (same CPU architecture, no emulated hardware) and not simulation.
- **More secure than a VM?** **Usually no, for isolation:**
  - a shared kernel means one kernel exploit or misconfiguration is enough to escape (`--privileged`, mounted docker socket, running as root in the container)
  - the daemon runs as root
  - VMs have a much smaller boundary (the hypervisor)

  **On the other hand**, containers are minimal, immutable and easy to patch and rebuild, which reduces the attack surface. So: "it depends" on configuration.
- **Docker for a honeypot in production?** **Yes, if hardened.** T-Pot does exactly this:
  - non-root user in the container
  - no docker socket and no `--privileged`
  - read-only filesystem, dropped capabilities, resource limits
  - its own network
  - ideally a dedicated host

  For a **high-interaction** honeypot, use a VM, because the attacker is *meant* to get code execution and a kernel escape would give them the host.
- **Container with access to the Docker socket?** It controls the Docker daemon, which runs as root. That is **root on the host**: `docker run -v /:/host --privileged … chroot /host`. Compromising that container = compromising the host.

---

## Lab

### L1. Why companyrouter?
- **Interesting because:** it's the only company machine exposed to the fake internet, and the edge device attackers scan first. SSH on the router is a typical target for brute-force bots. Every attempt from outside hits it, so it's a good sensor.
- **Argument against:**
  - the router is critical infrastructure
  - a honeypot deliberately invites attackers onto the box that holds the firewall and routes into the LAN
  - a bug or escape in the honeypot (or a full disk from its logs/downloads) compromises or breaks the whole network
  - it also makes the real admin SSH harder to find and protect

  Better: a separate machine or VM in a DMZ, with port 22 forwarded (DNAT) to it.

### L2. Move sshd to port 2222
1. Config: `/etc/ssh/sshd_config` includes `/etc/ssh/sshd_config.d/*.conf`, so add a drop-in there instead of editing the main file. `/etc/ssh/sshd_config.d/config.conf`:
   ```
   Port 2222
   AddressFamily any
   ListenAddress 0.0.0.0
   ListenAddress ::
   ```
2. **SELinux** only allows sshd on ports labelled `ssh_port_t` (default only 22). Without this step: `Bind to port 2222 … Permission denied`.
   ```bash
   sudo dnf -y install policycoreutils-python-utils
   sudo semanage port -a -t ssh_port_t -p tcp 2222
   sudo semanage port -l | grep ssh_port_t      # tcp 2222, 22
   sudo sshd -t && sudo systemctl restart sshd
   ```
3. Firewall: nothing to change. My nftables ruleset only filters *forwarded* traffic, and firewalld is off.

### L3. Install and run Cowrie on port 22
AlmaLinux 9's `python3` is 3.9, but cowrie needs ≥ 3.10 (3.1.x needs ≥ 3.11). With 3.9, `pip install cowrie` gives "No matching distribution". So use python3.12:
```bash
sudo dnf -y install python3.12 python3.12-pip python3.12-devel gcc   # devel+gcc: C extensions
mkdir ~/honeypot && cd ~/honeypot
python3.12 -m venv cowrie-env
source cowrie-env/bin/activate
pip install --upgrade pip
pip install cowrie
cowrie init                     # creates ./etc, ./var
```
In `./etc/cowrie.cfg`, section `[ssh]`, change:
```ini
listen_endpoints = tcp:22:interface=0.0.0.0     # was tcp:2222:…
```
Ports < 1024 normally need root; never run a honeypot as root. Lower the unprivileged-port limit instead:
```bash
echo 'net.ipv4.ip_unprivileged_port_start=22' | sudo tee /etc/sysctl.d/90-cowrie.conf   # persistent
sudo sysctl --system                                                                    # apply now
```
Then start it:
```bash
cd ~/honeypot && source cowrie-env/bin/activate
cowrie start        # also: stop / restart / status
sudo ss -tlnp | grep ':22 '     # twistd on 0.0.0.0:22
```
- Always run it from `~/honeypot`, because it reads `./etc/cowrie.cfg`.
- Cowrie started *before* the sysctl took effect can't bind port 22 (`CannotListenError … Permission denied`). Fix: `cowrie restart`.
- It does not start at boot. Run `cowrie start` after a reboot, or add a systemd unit.

### L4. Real SSH still works on 2222
`ssh -p 2222 csa@192.168.62.253` works.
- Add `Port 2222` to `Host csa-companyrouter` in `~/.ssh/config`. Otherwise the bastion, and every `csa-*` host that jumps through it, lands in the honeypot.

### L5. Attacking the honeypot
From red: `ssh root@192.168.62.253`.

| Question | Answer |
|---|---|
| What do you notice? | Logins with almost any password succeed, the banner says `OpenSSH_9.2p1 Debian`, and the prompt is `root@companyrouter` (on an AlmaLinux box). |
| Which credentials work / don't? | **Denied:** `root:root`, `root:123456`, `root:honeypot` (anything containing "honeypot"). **Accepted:** every other root password (`root:toor`, `root:Password1`) and any other user with any password (`admin:admin`, `vagrant:vagrant`, `tomcat:abc`). This is cowrie's default user DB; change it in `etc/userdb.txt`. |
| Do you get a shell? | Yes, a **fake, emulated** shell (`uid=0(root)`) with a fake filesystem. No real commands run on the router. |
| Commands and client IP logged? Where? | Yes. **`~/honeypot/var/log/cowrie/cowrie.json`**: one JSON event per action (`cowrie.login.success` with username/password, `cowrie.command.input` with the command) and `src_ip: 192.168.62.66`. Readable version: **`var/log/cowrie/cowrie.log`** (`CMD: …`). Full session replays (TTY logs): `var/lib/cowrie/tty/` (play back with `playlog`). |
| Can an attacker do malicious things? | Not on the real system: commands are emulated, and files created disappear after the session. But: `wget`/`curl` make **real downloads** (to `var/lib/cowrie/downloads`), the logs and downloads can fill the disk, and a bug in cowrie or Python runs *on the router*. SSH tunnels (`-L`) to the LAN are **logged and discarded** (`forward_redirect = false`); tested: no pivot to web. |
| How would an experienced hacker notice? | - root accepts almost any password, but `root:root` is refused, a known cowrie signature<br>- banner/kernel say Debian (`6.1.0-21-amd64`) while the box is AlmaLinux<br>- `ifconfig` shows `eth0` (real: eth1/eth2)<br>- `/home/phil` (cowrie's default user)<br>- odd errors (`sudo -l`), missing tools (`docker`)<br>- files don't persist between sessions<br>- the real SSH on port 2222 has a different banner<br>- tools like `nmap -sV` and fingerprinting databases recognise cowrie |

### L6. Docker as a service
- **Advantages (≥2):**
  - isolated dependencies (no python3.12 on the host needed)
  - reproducible and fast to deploy, update, roll back or throw away
  - resource limits (cgroups)
  - an extra isolation layer between the service and the host
- **Disadvantage (≥1):**
  - weaker isolation than a VM (shared kernel)
  - the daemon runs as root
  - Docker writes its own iptables/nft rules, which can bypass your firewall
  - needs volumes for persistent data and logs
- **"Docker uses a client-server architecture":** the `docker` CLI is only a **client**. It sends REST API calls to the **daemon** `dockerd`, which builds, runs and manages the containers. They usually talk over the unix socket `/var/run/docker.sock`; it can also be TCP or a remote host (`DOCKER_HOST`).
- **Daemon user by default:** **root.** Members of the `docker` group can talk to it, which makes them effectively root. Rootless mode exists but is opt-in.
- **Honeypot in a VM instead of a container, advantage:** its own kernel, so a much stronger boundary. Safe for high-interaction honeypots, snapshots to revert after an attack, and it looks more like a real machine to the attacker.

### L7. Docker deepdive: docker.sock
Portainer: `docker run -d -p 8000:8000 -p 9443:9443 --name portainer --restart=always -v /var/run/docker.sock:/var/run/docker.sock -v portainer_data:/data portainer/portainer-ce:lts`
- **Why map the socket?** Portainer is a web UI for managing Docker. It needs to call the Docker API (list, start, stop and create containers), and the socket is that API.
- **What is `docker.sock`?** The **unix domain socket** that `dockerd` listens on for its REST API, the same one the `docker` CLI uses.
- **Why is it a security risk?** Full access to the socket = full control of a daemon running **as root**. Anyone who compromises Portainer (a web app exposed on 9443) can start a `--privileged` container with `/` mounted and is **root on the host**. Container isolation is meaningless then. Mitigations:
  - a socket proxy that only allows read-only API calls
  - Portainer Agent with TLS
  - not exposing Portainer publicly

### L8. Other honeypots
From [awesome-honeypots](https://github.com/paralax/awesome-honeypots):
- **honeyup:** a **web honeypot**, specifically an "uploader honeypot". It imitates a website with an insecure file upload, to capture the webshells and malware attackers upload. Low/medium interaction.
- **opencanary** (Thinkst): a lightweight, modular honeypot daemon that **emulates many services** at once (SSH, FTP, HTTP, SMB, MySQL, RDP, SNMP…). The idea: an internal **tripwire / early warning**. No legitimate user should ever touch it, so every connection becomes an alert (mail, syslog, webhook) with almost no false positives.
- **Is an HTTP(S) honeypot a good idea?**
  - **Yes:** web apps are the most attacked surface, and you capture exploit attempts, scanners and payloads.
  - **But:** on the internet it is flooded with bot noise. It must look realistic. A vulnerable web app that *really* executes code is high-interaction and risky. With HTTPS you can only see the payloads where TLS is terminated.
- **`/cmd` as a honeypot, how to get the attacker's commands?** Easy and feasible, because the site is **plain HTTP**. The commands are in the `POST /exec` body `{"cmd":"…"}`:
  - **easiest (tested):** the Java app already logs every command: `sudo journalctl -u insecurewebapp | grep Execute` on web shows `INFO: Execute: echo canary123`
  - sniff on companyrouter: `sudo tcpdump -A -ni eth2 'tcp port 80 and host 172.30.0.10'` (or `tshark -Y 'http.request.method==POST'`)
  - Apache's access log does **not** contain them (no POST bodies); you'd need `mod_dumpio` or ModSecurity's audit log

  With HTTPS, sniffing no longer works and you'd log on the server or reverse proxy.

## How to test
All commands run on the host.
```bash
# companyrouter: real sshd on 2222, cowrie (twistd) on 22
ssh csa-companyrouter 'sudo ss -tlnp | grep -E ":22 |:2222 "'
# after a reboot cowrie is down: ssh csa-companyrouter 'cd ~/honeypot && source cowrie-env/bin/activate && cowrie start'

# attack from red (sshpass is installed there)
ssh csa-red 'sshpass -p toor ssh -o StrictHostKeyChecking=no root@192.168.62.253 "whoami; uname -a"'   # root, fake Debian kernel
ssh csa-red 'sshpass -p root ssh -o StrictHostKeyChecking=no root@192.168.62.253 true'                 # Permission denied

# logged with source IP + credentials + commands
ssh csa-companyrouter 'tail -5 ~/honeypot/var/log/cowrie/cowrie.log; grep -c login.success ~/honeypot/var/log/cowrie/cowrie.json'
```
