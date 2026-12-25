#!/bin/bash
set -euo pipefail
umask 077
cd "$1"
cat > cert.conf <<'CONFIG'
[req]
distinguished_name = dn
prompt = no
[dn]
CN = solidMailer local test CA
[root]
basicConstraints = critical,CA:true
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
[leaf]
basicConstraints = critical,CA:false
subjectAltName = IP:127.0.0.1,DNS:localhost
extendedKeyUsage = serverAuth
keyUsage = critical,digitalSignature,keyEncipherment
CONFIG
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -sha256 -keyout ca.key -out ca.pem -config cert.conf -extensions root 2>/dev/null
openssl x509 -in ca.pem -outform DER -out ca.cer
openssl req -new -newkey rsa:2048 -nodes -subj '/CN=localhost' -keyout server.key -out leaf.csr -config cert.conf 2>/dev/null
openssl x509 -req -in leaf.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out server.pem -days 1 -sha256 -extfile cert.conf -extensions leaf
