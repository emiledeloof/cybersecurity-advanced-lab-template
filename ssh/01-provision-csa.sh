#!/bin/sh
# Create the dedicated admin user `csa` with key-only login + passwordless sudo.
# Run this ON each lab machine as root (or via `sudo sh 01-provision-csa.sh`).
# Works on AlmaLinux, Debian and Alpine. Idempotent.
#
# The PUBLIC key below is the only secret material placed on the host; the
# matching PRIVATE key never leaves your laptop.
set -e

PUB='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKXthSnaaxU8sMTHNN2+29PfAsRKErwcJLPqzzDFaIsZ csa-lab-20261126'

# 1. create the user (useradd on glibc distros, adduser -D on Alpine/busybox)
if ! id csa >/dev/null 2>&1; then
    if command -v useradd >/dev/null 2>&1; then useradd -m -s /bin/bash csa
    else adduser -D csa; fi
fi

# 2. make sure sudo exists and give csa passwordless sudo
command -v sudo >/dev/null 2>&1 || { command -v apk >/dev/null 2>&1 && apk add --no-cache sudo >/dev/null; }
getent group wheel >/dev/null 2>&1 && G=wheel || G=sudo
if command -v usermod >/dev/null 2>&1; then usermod -aG "$G" csa; else addgroup csa "$G" 2>/dev/null || true; fi
echo 'csa ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/csa
chmod 440 /etc/sudoers.d/csa

# 3. install the public key
install -d -m 700 /home/csa/.ssh
printf '%s\n' "$PUB" > /home/csa/.ssh/authorized_keys
chmod 600 /home/csa/.ssh/authorized_keys
chown -R csa:csa /home/csa/.ssh

# 4. Alpine only: `adduser -D` leaves the account password-LOCKED ("!" in
#    /etc/shadow). Alpine's PAM-less OpenSSH then refuses *even pubkey* login to
#    a locked account, so switch "!" to "*" (no password, but not locked).
if [ -f /etc/alpine-release ]; then
    sed -i 's/^csa:!:/csa:*:/' /etc/shadow
fi

echo "csa ready on $(hostname): $(id csa)"
