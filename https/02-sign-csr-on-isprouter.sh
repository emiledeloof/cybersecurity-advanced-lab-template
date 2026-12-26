#!/bin/sh
# Run on isprouter: ./02-sign-csr-on-isprouter.sh <name>  (expects ~/ca/<name>.csr, writes ~/ca/<name>.crt)
set -eu
cd ~/ca; n=$1
cat > "$n.ext" <<EOT
basicConstraints=CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:www.cybersec.internal,DNS:services.cybersec.internal
EOT
# Sign: the CSR's public key + subject, with our extensions (incl. SAN), signed by the CA key.
openssl x509 -req -in "$n.csr" -CA ca.crt -CAkey ca.key -CAcreateserial \
    -days 397 -sha256 -extfile "$n.ext" -out "$n.crt"
openssl x509 -in "$n.crt" -noout -subject -issuer -ext subjectAltName
