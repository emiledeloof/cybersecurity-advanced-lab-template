# Lesson 6: HTTPS, own CA, decrypting TLS

**[→ How to test](#how-to-test)**

Answers to [lesson 6 theory](https://hogenttin.github.io/cybersecurity-advanced/lesson-6/theory/) and [lab](https://hogenttin.github.io/cybersecurity-advanced/lesson-6/lab/). Done on 2026-12-26. Scripts and captures: [`https/`](../https/).

**Theory:** [Expired cert](#t1-accept-an-invalid-certificate-still-encrypted) · [X.509](#t2-x509) · [CSR](#t3-csr) · [SAN](#t4-san) · [Chains](#t5-certificate-chains-and-cross-certification) · [SSL vs TLS](#t6-ssl-vs-tls) · [Let's Encrypt](#t7-lets-encrypt) · [Decrypt TLS 1.2](#t8-decrypting-tls-12) · [Why not 1.3](#t9-why-not-tls-13) · [Company DPI](#t10-can-a-company-decrypt-everything)
**Lab:** [Reverse proxy](#l1-reverse-proxy-questions) · [CA + certs](#l2-ca-on-isprouter-and-the-web-certificate) · [Apache HTTPS](#l3-apache-https) · [TLS 1.2 decrypt](#l4-tls-12-decrypt-with-the-server-key) · [TLS 1.3](#l5-tls-13-same-method-fails) · [SSLKEYLOGFILE](#l6-sslkeylogfile) · [services.](#l7-optional-servicescybersecinternal) · [How to test](#how-to-test)

---

## Theory

### T1. Accept an invalid certificate: still encrypted?
**Yes.** The TLS handshake still produces session keys, so the traffic is encrypted. What you lose is **authentication**: you no longer know *who* holds the other end. A man-in-the-middle with his own certificate produces exactly the same warning. An expired certificate may also have a key that was compromised in the meantime.

### T2. X.509
The ITU-T standard format for public-key certificates. It contains:
- version and serial number
- issuer and subject (DN)
- validity period
- the subject's public key
- extensions (SAN, key usage, basic constraints)
- the issuer's signature over all of the above

View one: `openssl x509 -in cert.crt -noout -text`.

### T3. CSR
**Certificate Signing Request** (PKCS#10): the subject name, the **public key** and the requested extensions, signed with the matching **private key** (proof of possession). You send the CSR to the CA; the private key never leaves the server. View one: `openssl req -in x.csr -noout -text`.

### T4. SAN
**Subject Alternative Name:** the extension that lists every DNS name/IP the certificate is valid for. Browsers ignore the CN (Chrome since v58), so **without a SAN you get a warning**, even from a trusted CA.

### T5. Certificate chains and cross-certification
- **Chain:** leaf (server) certificate ← signed by an intermediate CA ← signed by a **root CA** that is in the client's trust store. The client builds and verifies this path.
- **Cross-certification:** a CA's certificate is *also* signed by another CA. Certificates under it then chain to either root. Example: Let's Encrypt's ISRG Root X1 was cross-signed by IdenTrust DST Root CA X3, so old devices trusted it before X1 was in their stores.
- **Root renewal via cross-cert:**
  1. The old root signs the new root's key ("new-with-old").
  2. The new root signs the old root's key ("old-with-new").
  3. Clients that only know the old root, and clients that only know the new one, can both validate during the transition.

### T6. SSL vs TLS
- **SSL** (Netscape, 2.0/3.0) is the predecessor: all versions are broken (e.g. POODLE) and forbidden.
- **TLS** is the IETF successor.
- **Current: TLS 1.3** (RFC 8446). TLS 1.2 is still acceptable; 1.0/1.1 are deprecated (RFC 8996).
- **MD5 in TLS 1.3?** No. TLS 1.3 uses only SHA-256/384 (HKDF) and AEAD ciphers. MD5 was last used in the TLS ≤ 1.1 PRF (MD5+SHA-1).

### T7. Let's Encrypt
A free, automated (ACME protocol), non-profit CA (ISRG) that issues **domain-validated** certificates that are short-lived (90 days).
**Is it bad that hackers get free certificates too? No.** A DV certificate only proves *control of the domain*, not that the site is honest. That has always been true for cheap DV certificates. Encryption for everyone protects far more people than it helps phishers. The real lesson: **a padlock ≠ a trustworthy site**. Certificate Transparency logs let owners spot certificates issued for look-alike domains.

### T8. Decrypting TLS 1.2
- **RSA key exchange** (no PFS): the client encrypts the pre-master secret with the server's RSA public key. Whoever has the **server private key** can decrypt *any* recorded session: Wireshark → TLS → RSA keys list.
- **Any cipher, including (EC)DHE:** use the per-session secrets the client exports via **`SSLKEYLOGFILE`**.

### T9. Why not TLS 1.3?
TLS 1.3 removed RSA key exchange: **every** handshake uses ephemeral (EC)DHE (**forward secrecy**). The server's private key only **signs** the handshake; the session keys are never encrypted with it. So the server key is useless for decryption, and you need the per-session secrets (key log) instead.

### T10. Can a company decrypt everything?
**Yes, with TLS interception (DPI / "SSL inspection")**:
- The company installs its **own root CA** on all managed devices (GPO/MDM).
- A proxy or next-gen firewall terminates the TLS session and inspects it.
- It then opens a new TLS session to the real server, showing the client a certificate generated on the fly and signed by the company CA.
- **Limits:**
  - apps with certificate pinning break
  - devices that aren't managed show warnings
  - privacy, legal and works-council issues
  - the proxy becomes a high-value target

Alternative: endpoint agents or key logging on managed devices.

---

## Lab

### L1. Reverse proxy questions
| Question | Answer |
|---|---|
| Web server software | **Apache httpd 2.4.62** (AlmaLinux) |
| How / where is the reverse proxy defined? | `mod_proxy` + `mod_proxy_http`, with `ProxyPass`/`ProxyPassReverse` lines in **`/etc/httpd/conf/httpd.conf`** (lines 65–72). I moved them into the HTTPS vhost (`/etc/httpd/conf.d/cybersec-https.conf`); the original is saved as `httpd.conf.orig`. |
| `/cmd` service | **`insecurewebapp.service`**, **Java** (Vert.x), port **8000**, file `/opt/insecurewebapp/app.jar` |
| `/services` service | **`flaskapp.service`**, **Python** (Flask), port **9200**, files `/opt/flask/app.py` + `/opt/flask/templates/` |

### L2. CA on isprouter and the web certificate
Only `openssl`, no certbot. Scripts: [`https/01…04`](../https/).

| Step | Where | Command (short) | Why |
|---|---|---|---|
| 1. CA key | isprouter `~/ca/ca.key` | `openssl genrsa -out ca.key 4096` | The CA's **private key**: signs certificates. Never leaves isprouter. |
| 2. CA cert | isprouter `~/ca/ca.crt` | `openssl req -x509 -new -key ca.key -days 3650 -subj "/CN=Cybersec Lab Root CA" -addext basicConstraints=critical,CA:TRUE` | Self-signed **root certificate**. This is the file clients import. |
| 3. Server key + CSR | web `~/tls/www-tls1{2,3}.{key,csr}` | `openssl req -new -newkey rsa:2048 -nodes -keyout www.key -subj "/CN=www.cybersec.internal" -addext "subjectAltName=DNS:www.cybersec.internal,DNS:services.cybersec.internal" -out www.csr` | Server **private key** (stays on web) + **CSR** with the SAN. |
| 4. Sign | isprouter `~/ca/www-*.crt` | `openssl x509 -req -in www.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 397 -extfile www.ext -out www.crt` | The CA turns the CSR into a **server certificate**. The `.ext` file sets SAN, `serverAuth`, `CA:FALSE`. `ca.srl` = serial counter. |
| 5. Verify | web | `openssl verify -CAfile ca.crt www.crt` → `OK`; view: `openssl x509 -in www.crt -noout -text` | |

- **Does the CA have a key + cert?** Yes: `ca.key` + `ca.crt`. **The web server?** Yes: `www.key` + `www.crt`.
- CSRs are copied web → isprouter and certificates back with `scp -3` via the host.
- **Two sets:**
  - `www-tls12`: **RSA** key, for the decryption demo
  - `www-tls13`: **ECDSA P-256**, the final setup
- **Wildcard certificate** (`*.cybersec.internal`): valid for every subdomain one level deep. Convenient, but if its single key leaks, *every* subdomain can be impersonated, and the key ends up copied onto many servers. I used an explicit SAN list instead.
- **Trusting the CA:**
  - red: `cp cybersec-lab-ca.crt /usr/local/share/ca-certificates/ && update-ca-certificates`. curl and wget use the system store.
  - Firefox has its own store: Settings → Privacy & Security → Certificates → View Certificates → Authorities → Import.
  - Windows: `certmgr.msc` → Trusted Root Certification Authorities → Import.
  - **Retrieving it later:** yes. It's in `/etc/ssl/certs/` (Linux), Firefox's Authorities tab (export) and certmgr (export). It's a public certificate, nothing secret.

### L3. Apache HTTPS
- `dnf install mod_ssl` (adds `Listen 443`). **Yes, a config change is needed:** a `<VirtualHost *:443>` with `SSLEngine on`, `SSLCertificateFile`, `SSLCertificateKeyFile`.
- Generated by [`04-apache-https-on-web.sh`](../https/04-apache-https-on-web.sh) `tls12|tls13` → `/etc/httpd/conf.d/cybersec-https.conf`.
- Port 80 → **301 redirect** to HTTPS.
- **companyrouter firewall:** added **443** to the allowed web ports ([`segmentation.nft`](../companyrouter/segmentation.nft): `WEB_PORTS = { 80, 443 }`).

### L4. TLS 1.2: decrypt with the server key
- Mode `tls12`:
  ```
  SSLProtocol -all +TLSv1.2
  SSLCipherSuite AES256-GCM-SHA384:AES128-GCM-SHA256
  ```
  This is **RSA key exchange, no ECDHE/PFS**; negotiated: `TLSv1.2, AES256-GCM-SHA384`.
- Captured on red (`tcpdump -w`) while browsing: [`captures/tls12.pcap`](../https/captures/tls12.pcap). Without a key, only the `301` redirect and `Client/Server Hello` are visible; the rest is Application Data.
- **Wireshark needs:** the **server's RSA private key** ([`captures/www-tls12-demo.key`](../https/captures/www-tls12-demo.key)). Add it under Edit → Preferences → Protocols → TLS → RSA keys list.
- Result: `GET /`, `200 OK` and `POST /exec {"cmd":"id"}` + its root output are **all readable**.

### L5. TLS 1.3: same method fails
- Mode `tls13`: `SSLProtocol -all +TLSv1.3` → `TLSv1.3, TLS_AES_256_GCM_SHA384`. [`captures/tls13.pcap`](../https/captures/tls13.pcap).
- The final setup's ECDSA key isn't even accepted ("not RSA"). **Fair test:** TLS 1.3 with the *RSA* key ([`captures/tls13-rsa.pcap`](../https/captures/tls13-rsa.pcap)) still gives **0 decrypted HTTP frames**. The handshake shows `key_share x25519` (ephemeral ECDHE), and the RSA key is only used for the *signature* (`rsa_pss_rsae_sha256`). See [T9](#t9-why-not-tls-13).

### L6. SSLKEYLOGFILE
- The client writes its per-session secrets to a file: `export SSLKEYLOGFILE=/tmp/sslkeys.log`. Works for curl, Firefox and Chrome (start the browser from that shell).
- Copy the file once the capture is done (don't load a file that's still being written): [`captures/sslkeys.log`](../https/captures/sslkeys.log).
- Wireshark: Preferences → Protocols → TLS → **(Pre)-Master-Secret log filename**.
- Result: the TLS 1.3 capture shows `GET /`, `POST /exec`. Works for **every** TLS version, because it doesn't depend on the key exchange.

### L7. Optional: services.cybersec.internal
- DNS: `services IN CNAME www` in `/var/bind/cybersec.internal` on dns (serial 2026122601, original in `.orig`).
- Apache: an extra `*:443` vhost `ServerName services.cybersec.internal` → `ProxyPass / http://localhost:9200/`. The certificate's SAN already contains `services.cybersec.internal`.
- red: `/etc/hosts` entry (the firewall blocks DNS from outside, see lesson 2).

**Private CA / DPI:** discussion only, see [T10](#t10-can-a-company-decrypt-everything).

---

## How to test
**1. On web** (`ssh csa-web`): certificate chain + SAN
```bash
openssl verify -CAfile ~/tls/ca.crt ~/tls/www-tls13.crt               # OK
openssl x509 -in ~/tls/www-tls13.crt -noout -issuer -ext subjectAltName
```

**2. On red** (`ssh csa-red`): redirect, trusted HTTPS, protocol
```bash
curl -sI http://www.cybersec.internal/ | head -3                       # 301 -> https://
curl -s -o /dev/null -w "%{http_code}\n" https://www.cybersec.internal/cmd   # 200, no -k needed
openssl s_client -connect www.cybersec.internal:443 </dev/null 2>/dev/null | grep -E "^New|Verify return"   # TLSv1.3, Verify return code: 0 (ok)
curl -s https://services.cybersec.internal/ | grep -o "<title>.*</title>"   # Cybersec Internal Services
```

**3. On red:** an untrusted client gets the "browser warning"
```bash
mkdir -p /tmp/empty   # trust only an unrelated root, ignore the system store:
curl https://www.cybersec.internal/ --cacert /etc/ssl/certs/ISRG_Root_X1.pem --capath /tmp/empty   # curl: (60) SSL certificate problem
```

**4. On the host**, from the repo root: decryption
```bash
cd https
tshark -r captures/tls12.pcap -Y http                                  # only the 301
tshark -r captures/tls12.pcap -o "uat:rsa_keys:\"$PWD/captures/www-tls12-demo.key\",\"\"" -Y http   # GET/POST visible
tshark -r captures/tls13-rsa.pcap -o "uat:rsa_keys:\"$PWD/captures/www-tls12-demo.key\",\"\"" -Y http | wc -l   # 0
tshark -r captures/tls13.pcap -o "tls.keylog_file:$PWD/captures/sslkeys.log" -Y http   # GET/POST visible
```
- Or open the same files in the Wireshark GUI and take the screenshots the lab asks for.
- Switch modes on web: `sudo ./04-apache-https-on-web.sh tls12` / `tls13`.
- **Host browser:** add `172.30.0.10 www.cybersec.internal services.cybersec.internal` to `/etc/hosts`, `sudo ip route add 172.30.0.0/16 via 192.168.62.253`, and import `https/cybersec-lab-ca.crt` into Firefox.
