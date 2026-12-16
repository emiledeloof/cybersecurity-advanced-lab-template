# companyrouter firewall (network segmentation)

Turns **companyrouter** (AlmaLinux 9) into a network-based firewall between the
untrusted *fake internet* and the trusted *company LAN*, using **nftables**.

Full reasoning, concept questions, verification and the open/closed/filtered
analysis are in
[`../docs/network-segmentation-firewall.md`](../docs/network-segmentation-firewall.md).
This file is the operational how-to.

## Files

| File                 | Purpose                                                        |
|----------------------|----------------------------------------------------------------|
| `segmentation.nft`   | the nftables ruleset (default-drop `forward`, allow web:80 in, LAN out) |
| `apply-firewall.sh`  | install nftables, deploy the ruleset, enable it at boot        |
| `disable-firewall.sh`| revert: `--temporary` (default) flush, or `--permanent`        |

## What it does

```
eth1 192.168.62.253  = fake internet (UNTRUSTED)
eth2 172.30.255.254  = company LAN   (TRUSTED)

forward policy = DROP
  established/related        -> accept
  LAN (eth2) -> anywhere     -> accept   (internal machines keep internet)
  WAN -> 172.30.0.10 tcp/80  -> accept   (the company website only)
  everything else WAN->LAN   -> log + drop
```

Result: from the fake internet, only `http://www.cybersec.internal` (web:80) is
reachable; SSH, MariaDB, the Java/Flask app ports, DNS and ICMP into the LAN are
all blocked. Internal machines still reach the internet, and web still reaches the
database (same segment).

## Install

```bash
# copy this directory to companyrouter, then on companyrouter:
cd companyrouter
./apply-firewall.sh
sudo nft list ruleset        # verify
```

## Revert

```bash
./disable-firewall.sh             # off until next reboot / reload
./disable-firewall.sh --permanent # off for good (stops & disables the service)
```

## Note for clients that must resolve internal names

Blocking outside→inside also stops isprouter's resolver from reaching the internal
DNS, so external clients can't resolve `*.cybersec.internal`. On the attacker/test
box this is handled with a static hosts entry (allowed by the assignment):

```bash
echo '172.30.0.10 www.cybersec.internal' | sudo tee -a /etc/hosts
```

In production you'd use split-horizon DNS instead. Details and the reasoning are
in the docs file linked above.

## Alternative: a real (physical) DMZ

The ruleset here gives a **logical** DMZ (web stays in the LAN; only :80 is
exposed). A stronger design gives web its **own** segment:

1. Add a third VirtualBox internal network, e.g. `company-dmz` (172.30.1.0/24),
   and a third interface `eth3` on companyrouter in it.
2. Move web (172.30.1.10) there.
3. Three-zone rules: `WAN → DMZ:80 accept`, `DMZ → LAN` only to `database:3306`,
   `LAN → anywhere accept`, default drop.

Trade-off: if web is compromised it is no longer on the same L2 segment as the
database, but it needs an explicit `DMZ→db:3306` rule (the "client↔server across a
boundary" annoyance). Not implemented here to avoid changing the other VMs and to
keep the lab easily reversible.
