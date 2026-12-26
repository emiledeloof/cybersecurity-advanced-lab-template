# Lesson 7: SIEM (Wazuh) and IDS (Suricata)

**[→ How to test](#how-to-test)**

Answers to [lesson 7 theory](https://hogenttin.github.io/cybersecurity-advanced/lesson-7/theory/) and [lab](https://hogenttin.github.io/cybersecurity-advanced/lesson-7/lab/). Done on 2026-12-26: Wazuh **5.0.0** server on new VM **wazuh** (172.30.0.20), agents on **web** and **companyrouter**, Suricata 7 on **companyrouter**. Files: [`wazuh/`](../wazuh/), [`suricata/`](../suricata/), [`windows-client/`](../windows-client/).

**Theory:** [SIEM](#t1-what-is-a-siem) · [SOC](#t2-what-is-a-soc) · [Compliance](#t3-compliance) · [Wazuh features](#t4-wazuh-features) · [FIM](#t5-fim) · [Sysmon](#t6-sysmon) · [IDS vs IPS](#t7-ids-vs-ips) · [Firewall vs IDS/IPS](#t8-firewall-vs-idsips) · [Suricata rules](#t9-basic-suricata-rules) · [IDS placement](#t10-where-to-place-a-physical-idsips) · [Security Onion](#t11-security-onion)
**Lab:** [Wazuh server](#l1-wazuh-server) · [Agents](#l2-linux-agents) · [FIM](#l3-fim-demo) · [Compliance](#l4-regulatory-compliance) · [Threat hunting](#l5-threat-hunting-commands) · [Windows + Sysmon](#l6-windows-client-sysmon--powershell) · [Suricata](#l7-suricata-on-companyrouter) · [Suricata questions](#l8-suricata-questions) · [eve.json → Wazuh](#l9-evejson-in-wazuh) · [How to test](#how-to-test)

---

## Theory

### T1. What is a SIEM?
**Security Information and Event Management**: it collects logs and events from many sources (servers, endpoints, firewalls, IDS), normalises and stores them centrally, **correlates** them with rules, raises **alerts**, and offers search and dashboards for investigation and reporting.
Examples: **Wazuh**, Splunk ES, Elastic Security (ELK), Microsoft Sentinel, IBM QRadar, Graylog, Security Onion.

### T2. What is a SOC?
A **Security Operations Center** is the team, plus its processes and tools, that monitors an organisation 24/7 and detects, analyses and responds to incidents.
- **SIEM vs SOC:** the SIEM is a *tool*, the SOC is the *people and processes* that use it (and other tools: EDR, IDS, ticketing).
- **SOC/SIEM-as-a-service** exists because running a 24/7 team with specialised staff is expensive, so smaller companies outsource it to an MSSP.

### T3. Compliance
Following the security **laws, standards and contractual rules** that apply to you, e.g. GDPR, NIS2, PCI DSS, ISO 27001, HIPAA. Compliance means having the required controls (logging, access control, encryption, patching…) and being able to **prove** it in an audit. Wazuh maps every rule and SCA check to these frameworks (see [L4](#l4-regulatory-compliance)).

### T4. Wazuh features
- **Agents:** endpoint data collection (XDR/EDR).
- **Log data analysis:** decoders and rules produce findings.
- **File integrity monitoring.**
- **Security configuration assessment (SCA):** CIS benchmarks.
- **Vulnerability detection:** from the package inventory.
- **IT hygiene/inventory:** packages, ports, processes, users.
- **Malware/rootkit detection.**
- **Threat hunting and threat intel (IOC) matching.**
- **Regulatory compliance mapping.**
- **Active response:** e.g. block an IP.
- **Integrations:** Suricata, cloud (AWS, Azure, GCP), containers.
- **Dashboard and API.**

### T5. FIM
**File Integrity Monitoring**: Wazuh keeps a baseline (hash, size, owner, permissions, mtime) of chosen files and directories and reports when a file is **added, modified or deleted**. It can work in real time (inotify), show the diff (`report_changes`), and record *who* made the change (`whodata` via auditd). Use it to detect tampering with config files, web roots and binaries.

### T6. Sysmon
**System Monitor** is a free Microsoft Sysinternals Windows service and driver. It writes detailed security events to the `Microsoft-Windows-Sysmon/Operational` event log:
- **ID 1:** process create, with full command line, hashes and parent process
- **ID 3:** network connection
- **ID 7:** image loaded
- **ID 10:** process access (e.g. LSASS → Mimikatz)
- **ID 11:** file create
- **ID 13:** registry
- **ID 22:** DNS

A config file (e.g. SwiftOnSecurity's) filters out the noise. A SIEM agent then ships these events.

### T7. IDS vs IPS
- **IDS (intrusion *detection*):** gets a **copy** of the traffic (SPAN port, TAP, sniffing). It **alerts** only. It's passive and can't break the network, but it can't stop the attack.
- **IPS (intrusion *prevention*):** sits **inline** in the traffic path and can **drop** or reject the offending packets. It stops attacks, but false positives or a crash block legitimate traffic. It also adds latency and is a single point of failure.

### T8. Firewall vs IDS/IPS
- A (classic) **firewall** decides on **headers and state**: IPs, ports, protocol, connection state. It answers "is this connection *allowed*?".
- An **IDS/IPS** does **deep packet inspection** of the *content* and behaviour (signatures, protocol anomalies, thresholds). It answers "is this allowed traffic *malicious*?".

Example: the SQL brute force through an allowed SSH tunnel (see [L8](#l8-suricata-questions)). A firewall can't see inside allowed or encrypted flows. An NGFW combines both.

### T9. Basic Suricata rules
Format: `action proto src_ip src_port -> dst_ip dst_port (msg:"..."; options; sid:N; rev:N;)`
```
# specific protocol (app-layer keyword "dns" or "icmp"):
alert icmp any any -> any any (msg:"ICMP seen"; sid:1000101; rev:1;)
alert dns any any -> any any (msg:"DNS query for cybersec.internal"; dns.query; content:"cybersec.internal"; nocase; sid:1000102; rev:1;)
# specific port:
alert tcp any any -> $HOME_NET 3306 (msg:"MySQL port"; flow:to_server; flags:S; sid:1000103; rev:1;)
```
- **Actions:** `alert`, `pass`, `drop` / `reject` (IPS only).
- `sid` is a unique ID; local rules use ≥ 1000000.
- `flow:to_server`: only client→server traffic. `flags:S`: only SYN, so one alert per connection.
- `threshold` limits how often a rule alerts, or makes it alert only after N hits.

Our rules: [`suricata/local.rules`](../suricata/local.rules).

### T10. Where to place a physical IDS/IPS
- **IPS:** **inline**, right **behind the firewall** (between firewall and core switch), so all traffic to the internal network passes through it. Put it in bridge (transparent) mode so no IP changes are needed. Use fail-open/bypass NICs so the network keeps working if it crashes.
  - Impact: added latency and a throughput limit, a single point of failure, and false positives block real traffic.
- **IDS:** connect it to a **SPAN/mirror port** on the core switch, or a network **TAP**, so it gets a copy of all traffic, including **east-west** traffic between internal hosts that the firewall never sees.
  - Impact on the network: none (passive). Risk: the SPAN port drops packets under load.
- Put a sensor on every important segment (DMZ, server LAN).

### T11. Security Onion
A free, open-source **Linux distribution for threat hunting, network security monitoring and log management**. It bundles, ready to use:
- **network IDS:** Suricata
- **network metadata:** Zeek, or Suricata metadata
- **full packet capture:** Stenographer
- **host data:** Elastic Agent
- **storage and search:** Elasticsearch
- **analyst tools:** SOC web interface, Hunt, Cases, CyberChef, Playbooks

Goal: give a (small) blue team a complete monitoring platform in one install, with separate roles: sensor, manager and search nodes.

---

## Lab

### L1. Wazuh server
New VM: its own Vagrantfile, [`wazuh/Vagrantfile`](../wazuh/Vagrantfile), used only once.
- **Box:** Ubuntu 24.04, 8 GB RAM, 4 vCPU
- **Network:** IP **172.30.0.20/16** on `internal-company-lan`
- **Install:** `wazuh-install.sh -a` (all-in-one: indexer, manager and dashboard)
- **Afterwards (with VBoxManage and ssh, no vagrant):**
  - netplan default route via companyrouter, DNS 172.30.0.4
  - NAT link off (`VBoxManage controlvm wazuh setlinkstate1 off`; also in [`disable-nat.py`](../disable-nat.py))
  - user `csa` + key via [`ssh/01-provision-csa.sh`](../ssh/01-provision-csa.sh) and `02-harden-sshd.sh`
  - `Host csa-wazuh` in [`ssh/ssh_config.snippet`](../ssh/ssh_config.snippet)
- **Passwords:** `sudo cat /root/wazuh-passwords.txt` on wazuh. That file is a copy of `/etc/wazuh-{indexer,manager}/export/credentials.env`.
  - Dashboard login: user **admin**, password = `WAZUH_INDEXER_ADMIN_PASSWORD`.
- **Dashboard from the laptop:** `ssh -N -L 8443:172.30.0.20:443 csa-companyrouter`, then open https://localhost:8443.
- **No firewall change needed:**
  - Agents are internal (same LAN), or companyrouter itself.
  - Wazuh has its own outgoing internet through companyrouter, which is allowed.

> **Wazuh 5 is different from the course videos (v4):**
> - Agents enroll with a **token** (`wazuh-manager-authd --create-enrollment-token`).
> - Alerts are called **findings** (index `wazuh-findings-v5-*`). All events are in `wazuh-events-v5-*`.
> - Integrations (e.g. Suricata) must be **enabled** in *Ruleset management*.
> - There's no `agent_control`. Use the API instead: [`wazuh/wazuh-api.sh`](../wazuh/wazuh-api.sh).

### L2. Linux agents
On **web** and **companyrouter** (AlmaLinux):

**On wazuh:** token (valid 7 days, 5 uses)
```bash
sudo /var/wazuh-manager/bin/wazuh-manager-authd --create-enrollment-token --address 172.30.0.20 --ttl 7d --max-uses 5
```

**On web and on companyrouter:** repo + install (on companyrouter use `WAZUH_AGENT_NAME=companyrouter`)
```bash
printf '[wazuh]\ngpgcheck=1\ngpgkey=https://packages.wazuh.com/key/GPG-KEY-WAZUH\nenabled=1\nname=Wazuh\nbaseurl=https://packages.wazuh.com/production/5.x/yum/\n' | sudo tee /etc/yum.repos.d/wazuh.repo
sudo WAZUH_ENROLLMENT_TOKEN='<token>' WAZUH_AGENT_NAME=web dnf -y install wazuh-agent
sudo systemctl enable --now wazuh-agent
```

**On web:** FIM + auditd
```bash
sudo ./configure-linux-agent.sh
```

**On companyrouter:** the same + eve.json
```bash
sudo ./configure-linux-agent.sh --suricata
```
[`wazuh/configure-linux-agent.sh`](../wazuh/configure-linux-agent.sh) adds a lab `<ossec_config>` block (FIM on `/home/csa`) and auditd `execve` rules.
Alpine hosts (isprouter, dns, database, employee) are skipped: Wazuh doesn't support Alpine (allowed by the lab).

### L3. FIM demo
The agent config has `<directories realtime="yes" check_all="yes" report_changes="yes">/home/csa</directories>`, with `/home/csa/.cache` ignored because borg's cache was too noisy.
- **Demo on web:**
  ```bash
  echo v1 > ~/fim-demo.txt; echo v2 >> ~/fim-demo.txt; rm ~/fim-demo.txt
  ```
- **In Wazuh:**
  - Findings: **File created / File modified / File deleted - /home/csa/fim-demo.txt**
  - Dashboard: *File Integrity Monitoring* → agent **web** → *Events*
  - Search: `wazuh.agent.name:web AND file.path:*fim-demo*`

### L4. Regulatory compliance
Wazuh tags every finding and every SCA check with the controls it helps satisfy. Example: SCA check "CIS AlmaLinux 9 Benchmark v1.0.0: Ensure mounting of squashfs is disabled" maps to `pci_dss 1.2.5, 2.2.4`, `gdpr IV_32.1`, `nis2 21.2.e`, `iso_27001 A.8.32`, `hipaa`, `nist_800_53 CM-7`, and more.
Two frameworks to explore in the dashboard (*Security operations → Regulatory compliance*):
- **PCI DSS:** card data. Requirements such as 10.x "log and monitor all access" and 11.5 "FIM".
- **GDPR:** personal data. Art. 32 "security of processing", plus breach detection (art. 33).

Others available: NIS2, HIPAA, NIST 800-53, ISO 27001, TSC.

### L5. Threat hunting: commands
- **auditd** logs every `execve`. The rules are in `/etc/audit/rules.d/wazuh.rules`, key `audit-wazuh-c`:
  - **root**: `euid=0`
  - **real users**: `auid>=1000`, so both `curl …` and `sudo dnf …` by csa are logged
- The agent reads `/var/log/audit/audit.log`. Wazuh 5 parses each record into `process.command_line`, `user.name` (the login user) and `user.effective.name` (`root` under sudo).
- **Overview of all commands on a machine:**
  - **Dashboard:** *Discover* (events), query `wazuh.agent.name:web AND rule.name:audit-wazuh-c`, add the columns `user.name`, `user.effective.name` and `process.command_line`.
  - **CLI:** `sudo ./wazuh-search.sh 'wazuh.agent.name:web AND rule.name:audit-wazuh-c' events 50`. The script is [`wazuh/wazuh-search.sh`](../wazuh/wazuh-search.sh).
  - Sample output:
    ```
    web | [csa as csa]  curl -s -o /tmp/evil.sh http://example.com/
    web | [csa as root] /usr/bin/python3.9 /bin/dnf -y -q reinstall nano
    ```
- **Without auditd** you only see `sudo` commands (from the auth log / journald). Those arrive as the finding **"Sudo command executed - csa"**. Commands of normal users and of a root shell are not visible. With these rules you see **all** commands of root and of every real user. System daemons (auid unset) are left out, because they would be pure noise.

### L6. Windows client: Sysmon + PowerShell
[`windows-client/Vagrantfile`](../windows-client/Vagrantfile) creates the VM:
- **Box:** Windows 11 Enterprise, IP 172.30.0.124/16, gateway companyrouter, DNS 172.30.0.4
- **Logging:** PowerShell **Script Block Logging** and **Module Logging** via the registry (event 4104 in `Microsoft-Windows-PowerShell/Operational`)
- **Sysmon:** installed with the SwiftOnSecurity config
- **Wazuh agent 5.0.0 MSI:** `WAZUH_MANAGER=172.30.0.20`
- **Agent log sources:** `<localfile>` entries for `Microsoft-Windows-Sysmon/Operational` and `Microsoft-Windows-PowerShell/Operational` (eventchannel)

> **Done 2026-12-26:** created with the command below (box ~10 GB, 4 GB RAM). Agent **win11** (id 003) is active, Sysmon64 and WazuhSvc are running, NAT link is off, and internet goes via companyrouter.
> Wazuh 5 needs an enrollment token, so the command creates one and passes it in:
> `cd windows-client && WAZUH_TOKEN=$(ssh csa-wazuh sudo /var/wazuh-manager/bin/wazuh-manager-authd --create-enrollment-token --address 172.30.0.20 2>/dev/null) vagrant up`
> After that: `VBoxManage controlvm windows-client setlinkstate1 off`. Manage the VM afterwards with `VBoxManage guestcontrol windows-client run --username vagrant --password vagrant --exe ...` or the VirtualBox GUI (login vagrant/vagrant).

Results (see [How to test](#how-to-test)):
- **Process create:** Sysmon event ID 1, search `wazuh.agent.name:win11 AND event.code:1`. Seen: `[vagrant] C:\WINDOWS\system32\ipconfig.exe`, plus findings such as *"Local accounts listed with net user (Sysmon)"*.
- **PowerShell cmdlets:** event ID 4104, the script block text. Seen: `powershell.exe -NoProfile -Command Get-Process lsass | ...; Get-LocalUser ...`, plus findings such as *"Files searched for passwords (PowerShell)"*.
- **Mimikatz (Wazuh blog, optional, not done):** Sysmon ID 10, access to `lsass.exe`. Defender must be off.

### L7. Suricata on companyrouter
companyrouter routes **all traffic between the internet (eth1) and the company LAN (eth2)**, so it is the right place to sniff. RAM was already raised to 4 GB.
```bash
sudo dnf -y install suricata tcpdump          # EPEL, Suricata 7.0
sudo ./configure-suricata.sh                  # suricata/configure-suricata.sh
```
- **[`configure-suricata.sh`](../suricata/configure-suricata.sh):**
  - sets `HOME_NET` = company LAN + home LAN + VPN
  - af-packet on **eth2** (one interface), also in `/etc/sysconfig/suricata`
  - adds [`local.rules`](../suricata/local.rules)
  - runs `suricata-update` (ET Open, ~53 800 rules) and `suricata -T`
  - fixes log ownership
  - enables the service
- **Local rules:** see [`suricata/local.rules`](../suricata/local.rules).

| sid | Detects |
|---|---|
| 1000001 | ping red → database (`icmp`, `itype:8`) |
| 1000002 | POST `/exec` with `"cmd"` in the body (the /cmd page) |
| 1000003 | every new TCP connection to database:3306 |
| 1000004 | > 10 connections to 3306 from one source in 60 s (brute force) |
| 1000005 | DNS query for `*cybersec.internal` |

For testing, add a temporary rule: `sudo nft insert rule inet segmentation forward ip saddr 192.168.62.66 ip daddr 172.30.0.15 accept comment "TEMP"`. Delete it again with `nft -a list chain …` + `nft delete rule … handle N`.

**Result** of ping, hydra, `/cmd` and dig from red (`fast.log`):
```
24 LAB connection to MySQL port on database           5 ET SCAN Suspicious inbound to mySQL port 3306
 3 LAB ICMP echo request red -> database              3 GPL ICMP PING *NIX
 2 LAB possible MySQL brute force (>10 conn/60s)      2 ET SCAN Multiple MySQL Login Failures Possible Brute Force
 1 LAB command injection attempt POST /exec           1 LAB DNS query for cybersec.internal
```
Watch it live: `sudo tail -f /var/log/suricata/fast.log`. The hydra burst is clearly visible.

### L8. Suricata questions
- **fast.log vs eve.json:**
  - `fast.log`: one human-readable line per **alert** only.
  - `eve.json`: JSON lines for **everything**: alerts plus flow, dns, http, tls, fileinfo and stats events, with all fields. Machine-readable, so it's what a SIEM ingests.
- **tcpdump: red → database (ping, hydra):** visible on companyrouter, because it routes the traffic.
  - **web → database:** **not** visible (0 packets). Same subnet, so the traffic goes host-to-host over the switch (intnet) and never passes the router.
  - Suricata on the router therefore misses **east-west** traffic. It also misses the *content* of encrypted traffic (HTTPS, SSH, IPsec, OpenVPN).
- **/cmd + `id`:** the ET rules don't fire, so I wrote sid 1000002.
  - **Since lesson 6 the site is HTTPS-only**, so a real browser request is encrypted and Suricata can't see it.
  - The alert fires on the plain-HTTP POST (`curl -X POST http://172.30.0.10/exec -d '{"cmd":"id"}'`): the body is sent in clear **before** the 301 redirect.
  - To inspect HTTPS, decrypt it (TLS termination or a proxy), or put the IDS behind the TLS endpoint.
- **IDS or IPS by default?** **IDS**: af-packet / pcap mode only sniffs a copy.
- **Switching to IPS:** run inline.
  - **NFQUEUE:** `suricata -q 0`, plus an nftables rule `queue num 0` in the forward chain (bypass/fail-open optional).
  - **Or af-packet inline:** `copy-mode: ips` between two interfaces.
  - Then change rules from `alert` to **`drop`**.
- **Firewall on + hydra through an SSH tunnel** (`ssh -p 2222 -L 13306:172.30.0.15:3306 csa@192.168.62.253` from red, then `hydra … -s 13306 mysql://127.0.0.1`):
  - The firewall only sees allowed SSH to the router, so the attack **succeeds**.
  - Suricata on eth2 still sees the **decapsulated** connections companyrouter → database:3306 and alerts (24× sid 1000003, 2× sid 1000004, `172.30.255.254 → 172.30.0.15:3306`).
  - **Firewall vs IPS:** the firewall allows by header (SSH to port 2222 = OK). The IDS/IPS looks at **behaviour and content** (many MySQL logins), so as an IPS (`drop` rules) it can stop the brute force while legitimate SSH keeps working.

### L9. eve.json in Wazuh
- **companyrouter agent:** `<localfile><log_format>json</log_format><location>/var/log/suricata/eve.json</location></localfile>` (the `--suricata` flag of `configure-linux-agent.sh`).
- **Wazuh 5:** the events are dropped until the **suricata integration is enabled**.
  - Dashboard: *Ruleset management → Overview → Standard → suricata → Actions → Enable*
  - or CLI: [`wazuh/enable-integration.sh`](../wazuh/enable-integration.sh) `suricata`
- **Result:** findings *"Suricata alert - … - LAB command injection attempt POST /exec"*, *"… LAB possible MySQL brute force"* etc. Search: `wazuh.integration.name:suricata` (Threat Hunting → Findings).

---

## How to test
Run everything on the host, except the tunnel bypass (on red).

**Wazuh server**
```bash
ssh csa-wazuh 'systemctl is-active wazuh-manager wazuh-indexer wazuh-dashboard'      # active x3
ssh csa-wazuh 'sudo ./wazuh-api.sh "/agents?select=name,ip,status"'                 # web + companyrouter active
ssh -N -L 8443:172.30.0.20:443 csa-companyrouter &   # browser: https://localhost:8443, admin / see /root/wazuh-passwords.txt
```

**FIM:** change a file on web
```bash
ssh csa-web 'echo test > ~/fim-test.txt; echo more >> ~/fim-test.txt; rm ~/fim-test.txt'
```

About 30 s later:
```bash
ssh csa-wazuh "sudo ./wazuh-search.sh 'file.path:*fim-test*' findings"              # created / modified / deleted
```

**Threat hunting: commands**
```bash
ssh csa-web 'curl -s -o /dev/null http://example.com/hunt-me; sudo id'
ssh csa-wazuh "sudo ./wazuh-search.sh 'wazuh.agent.name:web AND rule.name:audit-wazuh-c' events 5"   # [csa as csa] curl ... / [csa as root] id
```

**Suricata.** Terminal 1 (leave open):
```bash
ssh csa-companyrouter 'systemctl is-active suricata; sudo suricata -T -c /etc/suricata/suricata.yaml 2>&1 | tail -1'
ssh csa-companyrouter 'sudo tail -f /var/log/suricata/fast.log'
```

Terminal 2: temporarily let red reach the database, then attack
```bash
ssh csa-companyrouter 'sudo nft insert rule inet segmentation forward ip saddr 192.168.62.66 ip daddr 172.30.0.15 accept comment \"TEMP\"'
ssh csa-red 'ping -c3 172.30.0.15; hydra -l toor -P /tmp/wl.txt -t 4 -I mysql://172.30.0.15;
  curl -s -X POST -d "{\"cmd\":\"id\"}" http://172.30.0.10/exec; dig www.cybersec.internal @172.30.0.4'
#   -> LAB ICMP / LAB MySQL / LAB brute force / LAB command injection / LAB DNS
```

Clean up: find the handle of the TEMP rule, then delete it with `sudo nft delete rule inet segmentation forward handle <N>` on companyrouter
```bash
ssh csa-companyrouter 'sudo nft -a list chain inet segmentation forward | grep TEMP'
```

The same alerts in Wazuh:
```bash
ssh csa-wazuh "sudo ./wazuh-search.sh 'wazuh.integration.name:suricata' findings"  # same alerts in Wazuh
```

**Tunnel bypass, on red** (`ssh csa-red`), firewall on and TEMP rule removed:
```bash
ssh -p 2222 -f -N -L 13306:172.30.0.15:3306 csa@192.168.62.253   # needs a key of red in csa's authorized_keys
hydra -l toor -P /tmp/wl.txt -s 13306 -I mysql://127.0.0.1         # fast.log: LAB MySQL ... 172.30.255.254 -> 172.30.0.15
```

**Windows client**, on the host:
```bash
VBoxManage guestcontrol windows-client run --username vagrant --password vagrant \
  --exe 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -- powershell.exe -NoProfile -Command \
  "Get-Service Sysmon64,WazuhSvc; Get-LocalUser; whoami; ipconfig"
ssh csa-wazuh "sudo ./wazuh-search.sh 'wazuh.agent.name:win11 AND event.code:1 AND process.name:(whoami.exe OR ipconfig.exe)' events 5"   # Sysmon process create
ssh csa-wazuh "sudo ./wazuh-search.sh 'wazuh.agent.name:win11 AND event.code:4104 AND Get-LocalUser' events 3"                         # PowerShell script block
```
On the VM itself: Event Viewer > Applications and Services > Microsoft > Windows > Sysmon/Operational (ID 1), PowerShell/Operational (ID 4104).

`/tmp/wl.txt` on red is a 12-word list that contains the real password `toor:summer` (see [lesson 2](lesson-2-answers.md)). Recreate it with `printf '123456\npassword\nsummer\n' > /tmp/wl.txt`.
