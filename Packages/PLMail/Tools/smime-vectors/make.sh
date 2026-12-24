#!/bin/bash
# Makes the fixtures in Tests/SMIMEKitTests/Fixtures with OpenSSL 3, which
# stands for every other mail program. Run it in an empty directory; it needs
# OpenSSL 3 (macOS ships LibreSSL, which has no AES-GCM envelopes). The app
# container of a plMail test stack has it.
set -eu

DAYS=36500

extensions() {
    cat > "$1.cnf" <<EOT
[ext]
basicConstraints = CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = emailProtection
subjectKeyIdentifier = hash
subjectAltName = email:$2
EOT
}

issue() {
    extensions "$1" "$2"
    openssl req -newkey "$3" ${4:+-pkeyopt "$4"} -nodes -keyout "$1.key" -out "$1.csr" -subj "/CN=$1/emailAddress=$2"
    openssl x509 -req -in "$1.csr" -CA ca.pem -CAkey ca.key -CAcreateserial -out "$1.pem" -days "$DAYS" -extfile "$1.cnf" -extensions ext
}

openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -days "$DAYS" -subj "/CN=plMail Test CA"
issue own mailbox@e2e.test rsa:2048
issue contact sender@e2e.test rsa:2048
issue curve curve@e2e.test ec ec_paramgen_curve:P-256
openssl pkcs8 -topk8 -nocrypt -in own.key -outform DER -out own.pkcs8

printf 'Content-Type: text/plain; charset=utf-8\r\n\r\nThe plan is in the cellar.\r\n' > plain.txt

seal() { openssl cms -encrypt -binary -in plain.txt -outform DER "$@"; }

seal -aes-256-cbc -out aes256.der -recip contact.pem -recip own.pem
seal -aes-128-cbc -stream -out streamed.der -recip own.pem
seal -aes-192-cbc -keyid -out keyid.der -recip own.pem
seal -aes-256-gcm -out gcm.der -recip own.pem
seal -des3 -out des3.der -recip own.pem
seal -provider default -provider legacy -rc2-cbc -out rc2.der -recip own.pem
seal -aes-256-cbc -out oaep.der -recip own.pem -keyopt rsa_padding_mode:oaep
seal -aes-256-cbc -out oaep-mixed.der -recip own.pem -keyopt rsa_padding_mode:oaep \
    -keyopt rsa_oaep_md:sha256 -keyopt rsa_mgf1_md:sha1
seal -camellia-256-cbc -out camellia.der -recip own.pem
seal -aes-256-cbc -out other.der -recip contact.pem

sign() { openssl cms -sign -binary -in plain.txt -outform DER "$@"; }

sign -signer contact.pem -inkey contact.key -certfile ca.pem -out detached.der
sign -signer contact.pem -inkey contact.key -nodetach -stream -out opaque.der
sign -signer contact.pem -inkey contact.key -keyopt rsa_padding_mode:pss -md sha384 -out pss.der
sign -signer contact.pem -inkey contact.key -noattr -keyid -md sha512 -out noattr.der
sign -signer curve.pem -inkey curve.key -out ecdsa.der
sign -signer contact.pem -inkey contact.key -nocerts -out nocerts.der

rm -f ./*.csr ./*.cnf ./*.srl ca.key contact.key curve.key own.key
