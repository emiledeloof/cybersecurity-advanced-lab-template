# Lesson 5: Backups with BorgBackup

**[→ How to test](#how-to-test)**

Answers to [lesson 5 theory](https://hogenttin.github.io/cybersecurity-advanced/lesson-5/theory/) and [lab](https://hogenttin.github.io/cybersecurity-advanced/lesson-5/lab/). Lab done on 2026-12-21: **web** (AlmaLinux, client) backs up to **database** (Alpine, 172.30.0.15, repository) as user `csa`. Files: [`backup/`](../backup/).

**Theory:** [Backup rules](#t1-backup-rules) · [Full vs incremental](#t2-full-vs-incremental) · [Sync ≠ backup](#t3-sync-is-not-backup) · [Trusting one cloud](#t4-why-not-trust-one-cloud-provider)
**Lab:** [1 Files](#1-files-on-web) · [2–3 Install](#2-3-backup-folder-and-installing-borg) · [4 Init + SSH key](#4-ssh-key--repository-init) · [5 Key export](#5-export-the-key) · [6–8 Backups & sizes](#6-8-backups-first-and-second-sizes-chunks) · [9 Check](#9-integrity-check) · [10–11 Restore](#10-11-delete-and-restore) · [12 Automation](#12-automation-retention-compact) · [Brain teasers](#brain-teasers) · [How to test](#how-to-test)

---

## Theory

### T1. Backup rules
- **3-2-1:** **3** copies of the data (the original + 2 backups), on **2** different media/types, **1** copy off-site.
- **3-2-1-1-0:** the same, plus **1** copy offline/immutable (air-gapped, so ransomware can't reach it) and **0** errors (restores are verified).
- **4-3-2:** 4 copies, 3 locations, 2 of them off-site (used by backup providers).
- **What to take into account:**
  - RPO (how much data you can afford to lose, which sets the frequency)
  - RTO (how fast you must be able to restore)
  - retention (how long, e.g. GFS)
  - encryption, immutability, automation
  - **testing restores**
  - what to back up (data, config, databases consistently)
  - cost and capacity

### T2. Full vs incremental
| | Full | Incremental |
|---|---|---|
| What | Copies everything every time | Copies only what changed since the previous backup |
| + | Simplest and fastest restore (one set); every backup is independent | Fast, small, cheap; can run often |
| − | Slow, uses a lot of storage and bandwidth | Restore needs the last full + *every* increment; one broken link in the chain = data loss |

Borg combines both: thanks to **deduplication**, each archive *looks like* a full backup (restore any one directly) but only stores new chunks, like an incremental.

### T3. Sync is not backup
Sync mirrors the current state, **including mistakes**: delete, overwrite or ransomware-encrypt a file locally and the "copy" in OneDrive/Dropbox is deleted or encrypted too. There is no independent history of versions over a long time, no offline/immutable copy, and the same account credentials control both copies.

### T4. Why not trust one cloud provider
- **One place = a single point of failure:**
  - account lockout or ban
  - compromised credentials or ransomware that also wipes the cloud copy
  - provider outage, bankruptcy, data-centre fire (OVH 2021)
  - accidental deletion, or retention that's shorter than you think
  - legal or jurisdiction issues
- The provider's backups protect **their** service, not your data from **your** mistakes. Their SLA is not a guarantee you get your files back.
- So 3-2-1 still applies: keep another copy elsewhere, under your control, encrypted.

---

## Lab

> Differences from the lab text: the repository is on `database` (Alpine; the lab calls it `db`) and the user is `csa` instead of `vagrant`. The course's Blender video URL is dead (it returns an HTML page of 25 KB), so I used `BigBuckBunny_640x360.m4v` (121 MB, also a Blender movie), and the sizes differ a bit from the lab's examples.

### 1. Files on web
```bash
mkdir ~/important-files && cd ~/important-files
curl --location --remote-name-all <url1> <url2> <url3> <url4>
mv 100.txt.utf-8 100.txt; mv 996.txt.utf-8 996.txt
```
- **`--remote-name-all`:** save *every* URL to a file named after the URL, like `-O` for each URL. Without it, curl writes everything to **stdout**.
- **`--location` (`-L`):** follow redirects. **Needed:** gutenberg answers `302 Found` → `/cache/epub/100/pg100.txt`. Without `-L` you save the 301-byte "302 Found" HTML page instead of the book. It's not needed for URLs that don't redirect, but harmless.

### 2-3. Backup folder and installing borg
- database: `mkdir ~/backups`. borg is in Alpine's community repository: `sudo apk add borgbackup` (1.2.7).
- web: `dnf search borgbackup` finds nothing. Enable **EPEL** as the [AlmaLinux docs](https://wiki.almalinux.org/repos/Extras.html) describe:
  ```bash
  sudo dnf install epel-release
  sudo dnf config-manager --set-enabled crb
  sudo dnf install borgbackup     # 1.2.9
  ```
- **web had 938 MB RAM, so dnf was `Killed` (exit 137)**, as the lab warns. Fix: raise web to 2 GB:
  ```bash
  ssh csa-web sudo poweroff
  VBoxManage modifyvm web --memory 2048
  VBoxManage startvm web --type headless
  ```

### 4. SSH key + repository init
- **Key on web:** `ssh-keygen -t ed25519`. The easy way to install it is **`ssh-copy-id csa@172.30.0.15`**. Here password login is disabled, so I added the public key via my own access. I also **locked the key down** in `~/.ssh/authorized_keys` on database, so a hacked web can't get a shell on database with it:
  ```
  command="borg serve --restrict-to-path /home/csa/backups",restrict ssh-ed25519 AAAA… csa@web-borg
  ```
- **Initialise the repository** (from web):
  ```bash
  export BORG_REPO=ssh://csa@172.30.0.15/~/backups
  export BORG_PASSCOMMAND="cat ~/.borg-passphrase"   # chmod 600, random passphrase
  borg init --encryption=repokey
  ```
- **repokey:** the encrypted key is stored *in the repository*, protected by the passphrase.
- The **SSH key** protects the transport and login. The **borg passphrase/key** encrypts the data at rest, so database can't read the backups.

### 5. Export the key
```bash
borg key export --paper :: ~/borg-key-paper.txt   # human-readable, printable
borg key export :: ~/borg-key.txt
```
- Store these **outside the repository**, e.g. in a password manager or on paper. If the repository's key gets corrupted or deleted, the backups are unreadable without this copy and the passphrase.
- Copies are in the repo: [`backup/borg-key.txt`](../backup/borg-key.txt), [`borg-key-paper.txt`](../backup/borg-key-paper.txt) and [`borg-passphrase`](../backup/borg-passphrase). They're committed on purpose for this lab; never do this with real backups.
- To restore access on a new client: `borg key import ssh://csa@172.30.0.15/~/backups backup/borg-key.txt`, then use the passphrase.

### 6-8. Backups `first` and `second`; sizes, chunks
```bash
borg create --stats ::first ~/important-files
echo "Hello world" > ~/important-files/test.txt
borg create ::second ~/important-files
borg list            # first, second
borg list ::second   # + home/csa/important-files/test.txt
borg info
```
| After | Original | Compressed | Deduplicated | Chunks unique / total |
|---|---|---|---|---|
| `first` | 131.02 MB | 127.90 MB | 127.90 MB | 43 / 43 |
| `second` | 262.03 MB | 255.80 MB | **127.90 MB** | 46 / 87 |

- **Folder size on web:**
  - `du -sh ~/important-files` = 125M, in MiB (powers of 1024)
  - `du -sh --si` = 132M, decimal but counting disk blocks
  - `du -sb` = 131,016,366 bytes = **131.02 MB**, which matches borg's *Original size*

  borg uses **decimal (SI) units** (1 MB = 1000² bytes; borg docs: *General → Units*). So `du --si --apparent-size` is the matching command.
- **Repository on database:** `du -sh ~/backups` = 122.1M (MiB) ≈ 128 MB, i.e. the **Deduplicated size** + a little index overhead.
- **Original:** the size of the files as they are on web, summed over all archives (so it doubles with `second`).
- **Compressed:** after compression (default lz4). It's barely smaller because video, ogg and similar files are already compressed.
- **Deduplicated:** what is **actually stored** on database: unique chunks only. `second` added only 1 new file of 12 bytes, so it hardly grows.
- **Chunks:** borg splits files into variable-size pieces (content-defined chunking) and stores each unique piece once, identified by its hash. Identical data, in another archive or another file, is never stored twice.

### 9. Integrity check
```bash
borg check --verbose                 # repository + archive metadata consistency (fast)
borg check --verify-data --verbose   # also decrypt + verify every data chunk (slow, reads everything)
```
- Run `check` regularly, e.g. weekly.
- Use `--verify-data` periodically (e.g. monthly) or when you suspect corruption or tampering. It's the only check that proves the data itself is readable and authentic.
- Result: "no problems found" for both.

### 10-11. Delete and restore
```bash
rm --recursive --verbose ~/important-files/
cd ~ && borg extract --list --strip-components 2 ::first home/csa/important-files
```
- borg stores paths without the leading `/` (`home/csa/important-files/…`) and extracts into the **current directory**.
- `--strip-components 2` drops `home/csa`, so the files land in `~/important-files` again.
- Restored: 4 files, **no `test.txt`** (it's only in `second`). `sha256sum -c` against the pre-delete checksums: all **OK**.

### 12. Automation, retention, compact
- **Files:**
  - [`backup/borg-backup.sh`](../backup/borg-backup.sh) → `/usr/local/bin/`
  - [`borg-backup.service`](../backup/borg-backup.service) (`Type=oneshot`, `User=csa`)
  - [`borg-backup.timer`](../backup/borg-backup.timer) (`OnCalendar=*:0/5` = every 5 minutes, `Persistent=true`)
  ```bash
  sudo systemctl enable --now borg-backup.timer
  systemctl list-timers borg-backup.timer
  journalctl -u borg-backup.service      # output of each run
  ```
- **Script:**
  1. `borg create ::auto-{now}`
  2. `borg prune`
  3. `borg compact`

  The passphrase comes from `BORG_PASSCOMMAND`.
- **Retention policy:** the rules for which backups to keep and for how long. Mine (`prune --glob-archives 'auto-*'`): keep the last 12 five-minute backups, 24 hourly, 7 daily, 4 weekly and 6 monthly. `first`/`second` aren't touched.
- **Grandfather-Father-Son (GFS):** rotate daily (son), weekly (father) and monthly (grandfather) backups. Many recent restore points, fewer and fewer older ones. My `--keep-*` flags are exactly that.
- **`borg compact`:** `prune`/`delete` only remove archives from the index. `compact` (borg ≥ 1.2) rewrites the segment files and **actually frees the disk space** of chunks no archive uses anymore.

### Brain teasers
- **Back up an active database with borg?**
  - **Not by just copying its files.** borg reads the files while MariaDB keeps writing, so you get an inconsistent, possibly corrupt copy: different files, and parts of one file, from different moments (borg docs: "files changing during the backup").
  - **Extra measures:**
    - a dump first: `mysqldump --single-transaction` / `mariadb-dump`, then back up the dump, or pipe it straight in with `borg create ::db-{now} -`
    - or `mariabackup`
    - or stop/lock the DB, or use a filesystem snapshot (LVM/ZFS/btrfs)
- **borgmatic:** a wrapper around borg driven by one YAML config file:
  - create + prune + compact + check
  - retention, database dump hooks (MySQL/PostgreSQL)
  - monitoring and alerts (healthchecks, ntfy…)
  - a ready-made systemd timer

  **Useful:** it replaces the hand-written script, is less error-prone, and handles DB dumps properly. **Downside:** one more tool and abstraction to trust and learn. For one directory, a 10-line script is enough.

---

**Security notes:**
- The passphrase is stored in plaintext in `~/.borg-passphrase` on web (needed for automation). Root on web can read it and therefore decrypt the backups.
- An attacker on web can also run `borg delete`. Add `--append-only` to the `borg serve` command in `authorized_keys` to make the backups immutable from the client side; prune then has to run on the server.
- Backups are on one machine in the same LAN, so this is not 3-2-1 (no off-site or offline copy).

## How to test
All commands run on **web** (`ssh csa-web`), in the same shell:
```bash
export BORG_REPO=ssh://csa@172.30.0.15/~/backups BORG_PASSCOMMAND="cat $HOME/.borg-passphrase"
systemctl list-timers borg-backup.timer        # next run within 5 min
borg list --last 3                             # auto-<timestamp> archives (+ first, second)
borg check && echo OK                          # repository consistent

# restore test
rm -rf /tmp/restore && mkdir /tmp/restore && cd /tmp/restore
borg extract ::$(borg list --last 1 --short) && diff -r home/csa/important-files ~/important-files && echo identical

# log of the last backup run
journalctl -u borg-backup.service -n 5 --no-pager
```
The key backup is in the git repo: `backup/borg-key.txt`, passphrase `backup/borg-passphrase`.
