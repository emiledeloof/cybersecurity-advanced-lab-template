# red: the attacker machine

**[→ How to test](#4-verification)**

`red` is the attacker VM of the lab. It is a headless Debian 13 machine attached to the **fake internet** (the host-only network `vboxnet7`, 192.168.62.0/24). From there it can reach the internet through `isprouter`, and every other lab VM through the routers.

| Property        | Value                                                  |
|-----------------|--------------------------------------------------------|
| Hostname        | `red`                                                  |
| OS / box        | Debian 13 (trixie), Vagrant box `hogenttin/debian-13`  |
| CPU / RAM       | 2 vCPU / 2048 MB                                       |
| Interface       | `eth1`, 192.168.62.66/24 on `vboxnet7` (fake internet) |
| Default gateway | 192.168.62.254 (`isprouter`)                           |
| DNS server      | 192.168.62.254 (unbound on `isprouter`)                |
| Credentials     | `vagrant` / `vagrant`                                  |

```
                 real internet
                       |
           VirtualBox NAT (10.0.2.0/24)
                       |
                  isprouter  192.168.62.254   (NAT/masquerade + DNS)
                       |
  ------------------ fake internet 192.168.62.0/24 (vboxnet7) ------------------
       |                     |                       |                      |
   red .66             companyrouter .253        homerouter .42        your host .1
                             |                       |
                 company LAN 172.30.0.0/16    home LAN 172.10.10.0/24
           (dns .4, web .10, database .15,     (remote-employee .123)
                    employee .123)
```

---

## 1. Design choices

### Why Debian without a GUI instead of Kali?

- **Footprint.** The installed system uses about 1 GB of disk and about 225 MB of RAM at idle. A Kali desktop needs roughly 10–20 GB and 2–4 GB of RAM, which matters next to the 8 VMs already in the lab.
- **Learning.** Without a GUI you have to use CLI tools (`nmap`, `tcpdump`, `dig`, `curl`, `nc`, ...) and SSH tricks such as port forwarding and SOCKS proxies, which is exactly what the course is about.
- **Same tools.** Kali is Debian with extra repositories and preconfigured tools, so almost every attacker tool can be installed with `apt` (or `pipx`, `go install`, a git clone, ...) on plain Debian.

### Why the `hogenttin/debian-13` box?

The box was already present locally (`vagrant box list`), so nothing had to be downloaded. It is a minimal Debian 13 install that uses **ifupdown** (`/etc/network/interfaces`) for networking and **dhcpcd** as the DHCP client. It does not use NetworkManager or systemd-networkd. This matters for the network configuration below.

### Why a separate directory with its own Vagrantfile?

The course rules:

1. Vagrant is only used for the **initial** `vagrant up`.
2. New VMs get **their own directory and Vagrantfile**. The main `../Vagrantfile` is not extended to manage the whole infrastructure.
3. After that, VMs are managed with VirtualBox, `VBoxManage` and `ssh`, never with `vagrant halt`, `vagrant up` or `vagrant ssh`.

That is why this VM is defined in `red/Vagrantfile` and not in the main Vagrantfile.

### Why 192.168.62.66?

The Ansible inventory of the lab template already had a commented-out `red` entry with `ansible_host: 192.168.62.66`. Using that address keeps red consistent with the rest of the lab tooling.

---

## 2. Prerequisites

- The base lab is up, and `isprouter` is configured (step 6 of the main [README](../README.md)), because red uses it for routing and DNS.
- The host-only network `vboxnet7` exists with range 192.168.62.0/24. Change `HOST_ONLY_NETWORK` in `red/Vagrantfile` if yours has another name, e.g. `vboxnet1` or `VirtualBox Host-Only Ethernet Adapter #2` on Windows.
- The box is available: `vagrant box list | grep hogenttin/debian-13`.

---

## 3. Step by step

### Step 1: Create the directory and Vagrantfile

```
cybersecurity-advanced-lab-template/
├── Vagrantfile          # the original lab, untouched apart from the network name
└── red/
    ├── Vagrantfile      # only the red VM
    └── README.md        # this file
```

The important parts of [`Vagrantfile`](./Vagrantfile):

```ruby
host.vm.box = "hogenttin/debian-13"
host.vm.hostname = "red"
host.vm.synced_folder ".", "/vagrant", disabled: true
host.vm.network "private_network", ip: "192.168.62.66", netmask: "255.255.255.0", name: HOST_ONLY_NETWORK
```

- **`private_network` with `name: HOST_ONLY_NETWORK`** attaches adapter 2 to the existing host-only network `vboxnet7`, the fake internet. This is the single interface the assignment asks for.
- Adapter 1 is the **Vagrant NAT adapter**. Vagrant always adds it and needs it to SSH in during provisioning. It is switched off after setup (step 4), so in normal operation red has only its fake-internet interface.
- **Synced folder disabled:** there is no reason to share the repo with the attacker VM, and a shared folder is one more thing that depends on Vagrant.

### Step 2: `vagrant up` (once)

```bash
cd red/
vagrant up
```

Vagrant imports the box, creates the VM `red` in VirtualBox, sets the hostname, writes the eth1 static IP into `/etc/network/interfaces` (between `#VAGRANT-BEGIN` and `#VAGRANT-END`) and runs the shell provisioner.

### Step 3: What the provisioner does, and why

**3a. Stop taking the default route and DNS from the NAT interface.**

With the box defaults, dhcpcd on `eth0` (NAT) installs `default via 10.0.2.2` and writes `nameserver 10.0.2.3` into `/etc/resolv.conf`. Both stop working when the NAT link is cut in step 4. So dhcpcd is told not to touch them for `eth0`:

```bash
# appended to /etc/dhcpcd.conf
interface eth0
nogateway
nohook resolv.conf
```

- `nogateway` means dhcpcd does not install a default route from the DHCP lease.
- `nohook resolv.conf` stops dhcpcd from running its `20-resolv.conf` hook, so it no longer overwrites `/etc/resolv.conf`.

**3b. Set isprouter as the default gateway, persistently.**

```bash
# appended to /etc/network/interfaces, directly after the Vagrant block
      gateway 192.168.62.254
```

The line comes right after the `iface eth1 inet static` stanza that Vagrant generated, so ifupdown treats it as part of eth1's configuration. This is the same trick the main Vagrantfile uses for the Alpine VMs. Vagrant only rewrites the part between its markers, and only on `vagrant up`/`reload`, which we never run again.

**3c. Apply the change immediately.**

```bash
dhcpcd -n eth0                                     # dhcpcd re-reads its config and rebinds
ip route del default dev eth0                      # remove the NAT default route (IPv4 + IPv6)
ip route replace default via 192.168.62.254 dev eth1
```

The NAT default route can be removed without breaking `vagrant ssh` during provisioning. Vagrant reaches the VM through a port forward on the NAT adapter, and the replies go to 10.0.2.2, which is on the directly connected 10.0.2.0/24 network and doesn't need a default route.

**3d. Use isprouter as the DNS server.**

```bash
printf 'search cybersec.internal\nnameserver 192.168.62.254\n' > /etc/resolv.conf
```

`isprouter` runs **unbound** on 192.168.62.254 (see `../ansible/files/isprouter/etc/unbound/unbound.conf`):

- `cybersec.internal` is forwarded to the company DNS server 172.30.0.4.
- Everything else is forwarded to VirtualBox's NAT DNS (10.0.2.3) through isprouter's own NAT interface.

The `search cybersec.internal` line lets you type `dig www` instead of `dig www.cybersec.internal`.

> **Order matters.** `resolv.conf` is written *after* the `dhcpcd -n` rebind. In the first version of the provisioner it was written before, and the rebind (still using the old config) immediately overwrote it with `nameserver 10.0.2.3`. See [Troubleshooting](#6-troubleshooting).

**3e. Allow password SSH like on the other lab VMs.**

```bash
echo "vagrant:vagrant" | chpasswd
echo "PasswordAuthentication yes" > /etc/ssh/sshd_config.d/10-lab.conf
systemctl restart ssh
```

The other lab VMs can be reached with `vagrant`/`vagrant`, and the lab's Ansible inventory also logs in with that password. A drop-in file under `sshd_config.d/` is cleaner than editing `sshd_config`.

**3f. Install some basic tools.**

```bash
apt-get install -y nmap dnsutils tcpdump curl netcat-openbsd traceroute
```

This runs **after** the routing change, so the packages are downloaded through isprouter. That makes it a first real test of the internet path. Add more tools as you need them, for example `hydra`, `sqlmap`, `john`, `metasploit-framework` (via Rapid7's installer) or `responder`.

### Step 4: Cut the Vagrant NAT link

`red` was added to the list in [`../disable-nat.py`](../disable-nat.py), so the usual step from the main README covers it:

```bash
python3 disable-nat.py
# or for this VM alone:
VBoxManage controlvm red setlinkstate1 off
```

From now on `vagrant ssh` no longer works. This is intended. Use the real network:

```bash
ssh vagrant@192.168.62.66
```

### Step 5: Add red to the Ansible inventory

In [`../ansible/inventory.yml`](../ansible/inventory.yml), the commented-out `red` entry under `fake_internet` was enabled:

```yaml
fake_internet:
  hosts:
    ...
    red:
      ansible_host: 192.168.62.66
```

---

## 4. Verification

All tests were run from red over SSH, with the NAT link **off**, and again after a reboot (`ssh vagrant@192.168.62.66 sudo reboot`) to prove the configuration survives it.

```bash
vagrant@red:~$ ip -br a
lo     UNKNOWN  127.0.0.1/8 ::1/128
eth0   DOWN                                 # NAT adapter disabled
eth1   UP       192.168.62.66/24

vagrant@red:~$ ip r
default via 192.168.62.254 dev eth1 onlink
192.168.62.0/24 dev eth1 proto kernel scope link src 192.168.62.66

vagrant@red:~$ cat /etc/resolv.conf
search cybersec.internal
nameserver 192.168.62.254
```

**Internet access** (through isprouter's NAT):

```bash
vagrant@red:~$ ping -c2 1.1.1.1                 # 0% packet loss
vagrant@red:~$ dig +short debian.org            # 151.101.x.x  (resolved via 192.168.62.254)
vagrant@red:~$ curl -sI https://deb.debian.org  # HTTP/2 200
```

**Reachability of every lab VM:**

| Target             | IP             | Path                         | Result |
|--------------------|----------------|------------------------------|--------|
| isprouter          | 192.168.62.254 | direct                       | ok     |
| companyrouter      | 192.168.62.253 | direct                       | ok     |
| homerouter         | 192.168.62.42  | direct                       | ok     |
| companyrouter (in) | 172.30.255.254 | isprouter, then companyrouter | ok    |
| dns                | 172.30.0.4     | isprouter, then companyrouter | ok    |
| web                | 172.30.0.10    | isprouter, then companyrouter | ok    |
| database           | 172.30.0.15    | isprouter, then companyrouter | ok    |
| employee           | 172.30.0.123   | isprouter, then companyrouter | ok    |
| homerouter (in)    | 172.10.10.254  | isprouter, then homerouter    | ok    |
| remote-employee    | 172.10.10.123  | isprouter, then homerouter    | ok    |

red needs no extra static routes. It sends everything to isprouter, which has static routes for 172.30.0.0/16 (via .253) and 172.10.10.0/24 (via .42), as configured by `../ansible/routing.yml`.

A quick script to rerun the checks:

```bash
for ip in 192.168.62.254 192.168.62.253 192.168.62.42 172.30.255.254 172.30.0.4 \
          172.30.0.10 172.30.0.15 172.30.0.123 172.10.10.254 172.10.10.123; do
  printf "%-15s " $ip; ping -c1 -W2 $ip >/dev/null && echo ok || echo FAIL
done
```

---

## 5. Managing the VM without Vagrant

```bash
# boot (headless, no VirtualBox window)
VBoxManage startvm red --type headless

# clean shutdown
ssh vagrant@192.168.62.66 sudo poweroff

# state
VBoxManage showvminfo red | grep State
```

An optional `~/.ssh/config` entry on the host makes `ssh red` work:

```
Host red
    HostName 192.168.62.66
    User vagrant
```

---

## 6. Troubleshooting

**`resolv.conf` keeps saying `nameserver 10.0.2.3`.**
dhcpcd is still running with its old config, from before `interface eth0 / nohook resolv.conf` was added, and rewrote the file during a rebind. Make sure the lines are in `/etc/dhcpcd.conf`, then rewrite `/etc/resolv.conf` (step 3d) or reboot. After the NAT link is off, dhcpcd gets no new leases, so it won't touch the file again.

Lookups to 10.0.2.3 can still *seem* to work. With red's default route via isprouter, a query to 10.0.2.3 gets routed out through isprouter's NAT to *its* VirtualBox DNS. That only works by accident and does not resolve `cybersec.internal`.

**`dig www.cybersec.internal` times out, but `dig debian.org` works.**
This is not a problem with red. unbound on isprouter forwards that zone to the company DNS server 172.30.0.4. Check that server directly from red:

```bash
dig www.cybersec.internal @172.30.0.4   # "connection refused" = BIND not running on dns
nmap -Pn -p 53 172.30.0.4
```

When red was first set up, `dns` (172.30.0.4:53) and `web` (172.30.0.10:80) both refused connections, because the lab's Ansible setup had not completed. That has since been repaired (see [../docs/network-overview.md §11](../docs/network-overview.md#11-what-i-had-to-repair-to-get-the-lab-working)), and `dig www` from red now resolves to 172.30.0.10.

**No internet at all from red.**
Check from red, one hop at a time: `ping 192.168.62.254` (fake internet / isprouter up?), then `ping 1.1.1.1` (isprouter NAT working?), then `dig debian.org` (DNS working?). isprouter needs `net.ipv4.ip_forward=1` and the nftables `masquerade` rule on `eth0`, both from `../ansible/routing.yml`.

---

## 7. Summary of all changes in the repository

| File                       | Change                                                    |
|----------------------------|-----------------------------------------------------------|
| `red/Vagrantfile`          | New: definition and provisioning of the red VM           |
| `red/README.md`            | New: this documentation                                  |
| `disable-nat.py`           | Added `"red"` to the list of VMs whose NAT link is cut   |
| `ansible/inventory.yml`    | Enabled the `red` host (192.168.62.66) in `fake_internet` |
| `Vagrantfile`              | Unchanged by this work (only the existing `vboxnet7` edit) |

`red/.vagrant/` (VM ID and generated SSH key) is already ignored by the repo's `.gitignore`.
