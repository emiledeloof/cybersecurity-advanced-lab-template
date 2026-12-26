#!/bin/sh
# Run on isprouter (as csa). Creates the lab root CA in ~/ca.
set -eu
command -v openssl >/dev/null || sudo apk add -q openssl
mkdir -p ~/ca && cd ~/ca && umask 077
[ -f ca.key ] && { echo "CA already exists"; exit 0; }
# 1. CA private key (RSA 4096). Never leaves isprouter.
openssl genrsa -out ca.key 4096
# 2. Self-signed CA certificate, valid 10 years, marked as CA.
openssl req -x509 -new -key ca.key -sha256 -days 3650 \
    -subj "/C=BE/O=Cybersec Lab/CN=Cybersec Lab Root CA" \
    -addext "basicConstraints=critical,CA:TRUE" \
    -addext "keyUsage=critical,keyCertSign,cRLSign" \
    -out ca.crt
chmod 644 ca.crt
openssl x509 -in ca.crt -noout -subject -issuer -dates
