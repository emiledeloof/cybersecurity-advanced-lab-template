# DNS zone transfer (AXFR): investigation of the company DNS server

**[→ How to test](#2-executing-the-attack-and-checking-whether-a-server-is-vulnerable)**

**Target:** `dns`, 172.30.0.4, BIND 9.18.37 on Alpine 3.18, authoritative for `cybersec.internal`.
**Attacker:** `red`, 192.168.62.66, on the fake internet (outside the company).
**Verdict:** **vulnerable.** Anyone who can reach 172.30.0.4:53/tcp can download the whole zone. Thanks to the missing firewall, that includes the entire fake internet.

---

## 1. What is a zone transfer, and why is it an "attack"?

DNS has primary (master) and secondary (slave) servers. To keep secondaries in sync, a secondary asks the primary for a copy of the **whole zone**:

- **AXFR**, full zone transfer (RFC 5936): every record in the zone, sent over **TCP 53**.
- **IXFR**, incremental transfer (RFC 1995): only the changes since a given serial.

This is a legitimate replication mechanism. It becomes an "attack" (really an **information-disclosure misconfiguration**) when the primary doesn't restrict *who* may request a transfer. Normal DNS only answers "what is the address of X?", so you need to know or guess X. An AXFR answers "**give me every name you know**" in one request, which gives you:

- every hostname and IP: the internal network map, including hosts you would never guess (`vpn`, `backup`, `dev-db`, ...)
- mail servers, name servers, TXT records (sometimes with tokens or notes), service records
- a prioritised target list for the next step of an attack, with no noisy brute-forcing or scanning needed

It's a classic **reconnaissance** step. It doesn't change anything on the server, so it's often unnoticed. BIND only logs it at `info` level.

---

## 2. Executing the attack and checking whether a server is vulnerable

### 2.1 Linux (from red)

**Step 1: find the authoritative name server of the domain.**

```bash
dig NS cybersec.internal +short          # via red's resolver (isprouter)
# dns.cybersec.internal.
dig A dns.cybersec.internal +short
# 172.30.0.4
```

**Step 2: ask *that* server for the whole zone.**

```bash
dig axfr cybersec.internal @172.30.0.4
```

Result from red, against the lab config:

```
; <<>> DiG 9.20.30-1~deb13u1-Debian <<>> axfr cybersec.internal @172.30.0.4
cybersec.internal.        86400 IN SOA  dns.cybersec.internal. admin.cybersec.internal. 2023092301 3600 1800 1209600 86400
cybersec.internal.        86400 IN NS   dns.cybersec.internal.
txt.at.cybersec.internal. 86400 IN TXT  "Greetings from CSA team!"
dns.cybersec.internal.    86400 IN A    172.30.0.4
www.cybersec.internal.    86400 IN A    172.30.0.10
cybersec.internal.        86400 IN SOA  dns.cybersec.internal. admin.cybersec.internal. ...
;; SERVER: 172.30.0.4#53(172.30.0.4) (TCP)
;; XFR size: 6 records (messages 1, bytes 267)
```

**How to read the result:**

| Output                                           | Meaning                                        |
|--------------------------------------------------|------------------------------------------------|
| Records, ending in a second SOA, plus `XFR size` | **vulnerable**: you were given the zone        |
| `; Transfer failed.`                             | server answered REFUSED, so the transfer is not allowed for you |
| `communications error` / timeout                 | TCP 53 is filtered or the server is unreachable, so you can't tell |

Alternatives that do the same thing:

```bash
host -l cybersec.internal 172.30.0.4              # also an AXFR (output tested in the lab)
dig ixfr=2023092300 cybersec.internal @172.30.0.4 # IXFR, falls back to a full transfer
nmap -p53 --script dns-zone-transfer --script-args dns-zone-transfer.domain=cybersec.internal 172.30.0.4  # printed no zone in my run, so dig/host are more reliable
dnsrecon -d cybersec.internal -n 172.30.0.4 -t axfr   # (Kali / pipx)
```

> **Note:** asking isprouter's **unbound** instead (`dig axfr cybersec.internal @192.168.62.254`) gives `Transfer failed`. unbound is a resolver and doesn't serve zone transfers. The leak comes from querying the authoritative BIND server **directly**, which is only possible because there's no firewall in front of it.

**Server side:** BIND logs every transfer in `/var/log/messages` on dns:

```
named[4532]: client @0x7f22eedc30d0 192.168.62.66#50603 (cybersec.internal): transfer of 'cybersec.internal/IN': AXFR started (serial 2023092301)
named[4532]: client @0x7f22eedc30d0 192.168.62.66#50603 (cybersec.internal): transfer of 'cybersec.internal/IN': AXFR ended: 1 messages, 6 records, 267 bytes
```

The source address is red's real IP (192.168.62.66), because companyrouter routes without NAT. That's why IP-based ACLs work in the tests below.

### 2.2 Windows

**Yes, it works on Windows too.** The built-in `nslookup` can do an AXFR with its interactive `ls` command:

```
C:\> nslookup
> server 172.30.0.4
> ls -d cybersec.internal          (-d = all records; plain "ls" = A/NS only)
> exit
```

Or save the result to a file: `ls -d cybersec.internal > zone.txt`.

- **PowerShell's `Resolve-DnsName` cannot do AXFR**; it has no transfer support. Use `nslookup`, nmap for Windows (same NSE script as above), or `dig.exe` from the ISC BIND tools for Windows.
- **Precondition:** the Windows machine needs a route to 172.30.0.0/16. A laptop on `vboxnet7` only knows 192.168.62.0/24 by default. Add a route, for example in an elevated prompt (`route ADD 172.30.0.0 MASK 255.255.0.0 192.168.62.253`), or run the tools on a Windows VM in the fake internet. The same goes for a Linux host: `sudo ip route add 172.30.0.0/16 via 192.168.62.253`.
- If `ls` prints `*** Can't list domain cybersec.internal: Query refused`, the server is **not** vulnerable for that client. This is the Windows equivalent of `Transfer failed`.

**Not tested hands-on:** there is no Windows VM in this lab, and I did not add routes to the host laptop. The Windows commands are documented from nslookup's behaviour; everything in §2.1 and §3 was actually executed.

---

## 3. Experiments: when does BIND allow or refuse the transfer?

**Method.** For each variant I:
1. replaced `/etc/bind/named.conf` on dns, keeping the original as `/etc/bind/named.conf.orig`
2. validated it with `named-checkconf` and restarted named with `rc-service named restart`
3. ran `dig axfr cybersec.internal @172.30.0.4` from **red** (192.168.62.66, outside the company) and from **employee** (172.30.0.123, inside the company LAN; `bind-tools` installed temporarily)

Only the `allow-transfer` statements (and a `key` for tests 7–9) were changed; the rest of the file matched the lab config.

| # | `options { allow-transfer ... }` | `zone "cybersec.internal" { allow-transfer ... }` | dig option                | red (outside) | employee (inside) |
|---|----------------------------------|---------------------------------------------------|---------------------------|:-------------:|:-----------------:|
| 1 | `{ any; }`                       | `{ any; }`  **(original lab config)**             |                           | **ALLOWED**   | ALLOWED           |
| 2 | *(not set)*                      | *(not set)*                                       |                           | **ALLOWED**   | ALLOWED           |
| 3 | `{ none; }`                      | *(not set)*                                       |                           | refused       | refused           |
| 4 | `{ none; }`                      | `{ any; }`                                        |                           | **ALLOWED**   | ALLOWED           |
| 5 | `{ any; }`                       | `{ none; }`                                       |                           | refused       | refused           |
| 6 | `{ none; }`                      | `{ 172.30.0.0/16; }`                              |                           | refused       | ALLOWED           |
| 7 | `{ none; }`                      | `{ key "xfer-key"; }`                             | *(no key)*                | refused       | refused           |
| 8 | `{ none; }`                      | `{ key "xfer-key"; }`                             | `-y hmac-sha256:xfer-key:<correct secret>` | ALLOWED | ALLOWED |
| 9 | `{ none; }`                      | `{ key "xfer-key"; }`                             | `-y hmac-sha256:xfer-key:<wrong secret>`   | refused | refused |

Afterwards, the original config was restored and verified: the AXFR from red works again (6 records).

### What these results show

1. **The BIND 9.18 default is "allow transfers from anyone"** (test 2). Removing the `allow-transfer { any; }` lines does **not** fix anything. You have to set a restrictive value explicitly. This is the most important lesson: the lab comment `# Allow zone transfers from any machine` is redundant, because BIND does that already.
2. **A zone-level statement overrides the global one** (tests 4 and 5). It doesn't add to it: `options none` + `zone any` is wide open. When auditing, check every `zone { }` block, not just `options { }`.
3. **IP ACLs work** (test 6), but they trust source addresses, and here every company host would be allowed. They are fine for "only my secondaries", but they are not authentication.
4. **TSIG keys are the real fix** (tests 7–9). The secondary has to sign the request with a shared HMAC secret, so a missing or wrong key is refused, whatever the source IP. Test 8 shows that even red is allowed once it has the key. Treat the key like a password.
5. The protocol is TCP 53. Blocking TCP 53 from the outside also prevents AXFR, but it breaks legitimate large DNS answers. It's defence in depth, not the fix.

---

## 4. How to fix it

This lab has **no secondary DNS server**, so nobody legitimately needs a zone transfer. The correct fix is to refuse all transfers.

**Recommended `named.conf` for this lab:**

```
options {
    directory "/var/bind";
    listen-on { 172.30.0.4; 127.0.0.1; };   # not on the NAT address 10.0.2.15
    listen-on-v6 { none; };
    allow-transfer { none; };              # no secondaries: nobody may AXFR/IXFR
    recursion yes;
    allow-recursion { 172.30.0.0/16; 127.0.0.1; };  # no open resolver (finding 5)
    forwarders { 192.168.62.254; };
    allow-query { any; };
};

zone "cybersec.internal" {
    type master;
    file "/var/bind/cybersec.internal";
    allow-transfer { none; };              # explicit at zone level too (it would override options)
};
```

If a secondary is added later, allow only that secondary, authenticated with TSIG:

```
key "xfer-key" { algorithm hmac-sha256; secret "<output of: tsig-keygen xfer-key>"; };

zone "cybersec.internal" {
    type master;
    file "/var/bind/cybersec.internal";
    allow-transfer { key "xfer-key"; };    # only requests signed with this key
    also-notify { <secondary-ip>; };
};
```

**Applying it (on dns):**

```bash
sudo vi /etc/bind/named.conf
sudo named-checkconf                    # syntax check: no output = OK
sudo rc-service named restart
```

**Then verify from red:** `dig axfr cybersec.internal @172.30.0.4` should give `; Transfer failed.`

**Make it reproducible:** put the fixed file in `ansible/files/dns/etc/named.conf` and rerun `dns.yml`. Otherwise the next Ansible run puts the vulnerable version back.

**Defence in depth:**
- a firewall on companyrouter that only allows the services that should be public from the fake internet (finding 2 in the overview)
- monitor `/var/log/messages` for `AXFR started` from unexpected clients

> **Current state:** I left the lab's **original (vulnerable) config active** on dns, so the environment still matches the template for the next lesson's exercises. Apply the fix above when you're ready.
