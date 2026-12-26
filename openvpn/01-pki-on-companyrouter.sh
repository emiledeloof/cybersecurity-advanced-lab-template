#!/bin/bash
# Run on companyrouter: sudo ./01-pki-on-companyrouter.sh   -> PKI in /home/csa/pki (root-owned)
set -euo pipefail
EASYRSA=/usr/share/easy-rsa/3/easyrsa          # dnf doesn't put it in $PATH
export EASYRSA_PKI=/home/csa/pki EASYRSA_BATCH=1
"$EASYRSA" --version | sed -n 2p
[ -d "$EASYRSA_PKI" ] || "$EASYRSA" init-pki                          # empty pki/ dir structure
[ -f "$EASYRSA_PKI/ca.crt" ] || EASYRSA_REQ_CN="Cybersec VPN CA" "$EASYRSA" build-ca nopass   # ca.key + ca.crt
for n in server client; do
    [ -f "$EASYRSA_PKI/issued/$n.crt" ] && continue
    "$EASYRSA" gen-req "$n" nopass                                    # private/$n.key + reqs/$n.req (CSR)
    "$EASYRSA" sign-req "$n" "$n"                                     # issued/$n.crt (type server/client = EKU)
done
[ -f "$EASYRSA_PKI/dh.pem" ] || "$EASYRSA" gen-dh                      # dh.pem, 2048 bit
for n in server client; do openssl verify -CAfile "$EASYRSA_PKI/ca.crt" "$EASYRSA_PKI/issued/$n.crt"; done
find "$EASYRSA_PKI" -name '*.crt' -o -name '*.key' -o -name '*.req' -o -name dh.pem | sort
