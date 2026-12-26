#!/bin/bash
# Run on web (as csa): creates two key+CSR sets in ~/tls.
#   www-tls12: RSA 2048  (needed for the TLS 1.2 RSA-key-exchange decryption demo)
#   www-tls13: ECDSA P-256 (modern)
set -euo pipefail
mkdir -p ~/tls && cd ~/tls && umask 077
SUBJ="/C=BE/O=Cybersec Lab/CN=www.cybersec.internal"
SAN="subjectAltName=DNS:www.cybersec.internal,DNS:services.cybersec.internal"
openssl req -new -newkey rsa:2048 -nodes -keyout www-tls12.key -subj "$SUBJ" -addext "$SAN" -out www-tls12.csr
openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout www-tls13.key -subj "$SUBJ" -addext "$SAN" -out www-tls13.csr
openssl req -in www-tls12.csr -noout -subject -verify
