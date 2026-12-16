#!/bin/sh
# Disable SSH password authentication (key-only login).
# Run ON each machine as root (or `sudo sh 02-harden-sshd.sh`) AFTER you have
# verified that key login as `csa` works. Uses `reload`, which keeps existing
# sessions alive, so you cannot lock yourself out of the current connection.
#
# Revert with 99-unharden-sshd.sh.
set -e

if grep -rqs '^Include /etc/ssh/sshd_config.d/\*.conf' /etc/ssh/sshd_config && [ -d /etc/ssh/sshd_config.d ]; then
    # glibc distros with a drop-in dir (AlmaLinux, Debian)
    printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' \
        > /etc/ssh/sshd_config.d/99-csa-hardening.conf
    # neutralise any EARLIER drop-in that re-enables passwords (first value wins),
    # e.g. AlmaLinux's 50-cloud-init.conf
    for f in /etc/ssh/sshd_config.d/*.conf; do
        [ "$f" = /etc/ssh/sshd_config.d/99-csa-hardening.conf ] && continue
        sed -i 's/^[[:space:]]*PasswordAuthentication[[:space:]]\{1,\}yes/PasswordAuthentication no/I' "$f"
    done
else
    # Alpine: edit the main config
    sed -i 's/^#\{0,1\}[[:space:]]*PasswordAuthentication.*/PasswordAuthentication no/I' /etc/ssh/sshd_config
    grep -qi '^PasswordAuthentication no' /etc/ssh/sshd_config || \
        echo 'PasswordAuthentication no' >> /etc/ssh/sshd_config
fi

sshd -t    # validate before reloading
if   command -v systemctl >/dev/null 2>&1; then systemctl reload sshd 2>/dev/null || systemctl reload ssh
elif command -v rc-service >/dev/null 2>&1; then rc-service sshd reload
else service sshd reload; fi

echo "$(hostname): $(sshd -T 2>/dev/null | grep -i '^passwordauthentication')"
