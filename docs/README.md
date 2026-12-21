# Lab documentation

My own notes and documentation for the cybersecurity advanced lab, built up per
lesson. Everything here was verified against the running environment, not just
read from the templates.

## Quick answers (start here)

Every theory + lab question per lesson, answered briefly, with links to the details below.

- [lesson-1-answers.md](./lesson-1-answers.md): Swiss cheese, DNS, tcpdump/Wireshark, capture-lab1.pcap, network questions, zone transfer
- [lesson-2-answers.md](./lesson-2-answers.md): firewalls, DMZ, nmap states, systemd, proxies, red-team attacks, segmentation
- [lesson-3-answers.md](./lesson-3-answers.md): SSH keys/config, bastion, `-L`/`-R`, SOCKS, port forwarding questions
- [honeypot.md](./honeypot.md): lesson 4. Honeypots, honey/canary tokens, Docker security, Cowrie setup on companyrouter + attack results
- [lesson-5-backups.md](./lesson-5-backups.md): lesson 5. Backup rules, full vs incremental, sync ≠ backup, BorgBackup web → database (restore, automation, retention)

## Detailed write-ups

| Document | What's in it |
|----------|--------------|
| [network-overview.md](./network-overview.md) | Lesson 1. Full network diagram, per-machine gateway/DNS/IP/DHCP tables, number of networks, static routes, purpose of each machine, security findings, and the repairs I had to make to get the lab running. |
| [dns-zone-transfer.md](./dns-zone-transfer.md) | Lesson 1. DNS zone-transfer (AXFR) investigation: what it is, how to run/check it on Linux and Windows, 9 BIND configs tested (when it's allowed vs. refused), and how to fix it. |
| [red-team-attacks.md](./red-team-attacks.md) | Lesson 2. Attacks from `red`: website + `/cmd` RCE, nmap default/`-sV`/`-sC` scans, DB version + hydra/nmap brute force, SSH with default creds, and a blue-team deep-dive of the web server config. |
| [network-segmentation-firewall.md](./network-segmentation-firewall.md) | Lesson 2. Segmentation concepts (attack vector, DMZ, client↔server), the nftables firewall on companyrouter, verification, lost functionality, revert, and open/closed/filtered. |
| [ssh-access-and-tunneling.md](./ssh-access-and-tunneling.md) | Lesson 3. SSH bastion/jump config for the whole lab, a dedicated `csa` user with keys (password auth disabled), `-L`/`-R`/`-J` port-forwarding examples, the "poor man's VPN" questions, and a critical security review. |

## Related

- [../red/README.md](../red/README.md) — the attacker VM `red` (build, network, management).
- [../companyrouter/](../companyrouter/) — the firewall ruleset and apply/disable scripts.
- [../ssh/](../ssh/) — the SSH access toolkit (keys, user provisioning, hardening, client config).

## Current state of the environment

- The lab is fully provisioned and healthy (`check.yml` passes on all hosts).
- The **segmentation firewall on companyrouter is ACTIVE**. To return to the
  original "insecure" state, run `companyrouter/disable-firewall.sh`.
- `red` has a static `/etc/hosts` entry for `www.cybersec.internal` so the site
  resolves from outside while the firewall is up.
- The DNS server keeps its original (zone-transfer-vulnerable) config on purpose,
  so the AXFR exercise is reproducible; the fix is documented but not applied.
- **SSH password authentication is now DISABLED on all machines** (key-only, user
  `csa`). Access from the host with `ssh csa-web`, etc. The original `vagrant`
  user + its per-machine key still work as a recovery path.
  **Caveat:** the lab's stock `ansible/run-on-isprouter.sh` logs in with the
  vagrant *password*, so re-enable password auth with `ssh/99-unharden-sshd.sh`
  before re-running it (or point the inventory at the keys).
