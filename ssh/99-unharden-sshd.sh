#!/bin/sh
# Revert 02-harden-sshd.sh: re-enable SSH password authentication.
# Needed if you want to re-run the lab's stock Ansible (ansible/run-on-isprouter.sh),
# which authenticates with the vagrant/vagrant PASSWORD.
# Run ON each machine as root (or `sudo sh 99-unharden-sshd.sh`).
set -e

if [ -d /etc/ssh/sshd_config.d ]; then
    rm -f /etc/ssh/sshd_config.d/99-csa-hardening.conf
    # re-enable the cloud-init default if we had flipped it
    [ -f /etc/ssh/sshd_config.d/50-cloud-init.conf ] && \
        sed -i 's/^PasswordAuthentication no/PasswordAuthentication yes/I' /etc/ssh/sshd_config.d/50-cloud-init.conf || true
fi
if [ -f /etc/alpine-release ] || ! [ -d /etc/ssh/sshd_config.d ]; then
    sed -i 's/^PasswordAuthentication no/PasswordAuthentication yes/I' /etc/ssh/sshd_config
fi

sshd -t
if   command -v systemctl >/dev/null 2>&1; then systemctl reload sshd 2>/dev/null || systemctl reload ssh
elif command -v rc-service >/dev/null 2>&1; then rc-service sshd reload
else service sshd reload; fi

echo "$(hostname): $(sshd -T 2>/dev/null | grep -i '^passwordauthentication')"
