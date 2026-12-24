#!/bin/bash
# Delivers the mails SMIMEMailSmokeTests reads to a plMail test server's user,
# made from the files in Tests/SMIMEKitTests/Fixtures. The user must have
# signed in on the web and imported own.pem with own.pkcs8 as a .p12 there.
#
#     CONSOLE="docker exec app php bin/console" ./deliver.sh smime@plmail.test
set -eu

FIXTURES=$(cd "$(dirname "$0")/../../Tests/SMIMEKitTests/Fixtures" && pwd)
EMAIL=$1
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

lines() { base64 < "$1" | fold -w 76; }

crlf() { awk '{ sub(/\r$/, ""); printf "%s\r\n", $0 }'; }

# The fixture's content, with the signature openssl made over exactly it.
signed() {
    printf 'Content-Type: multipart/signed; protocol="application/pkcs7-signature"; micalg=sha-256; boundary=cut\r\n\r\n--cut\r\n'
    cat "$FIXTURES/plain.txt"
    printf '\r\n--cut\r\nContent-Type: application/pkcs7-signature; name=smime.p7s\r\nContent-Transfer-Encoding: base64\r\n\r\n'
    lines "$FIXTURES/detached.der" | crlf
    printf -- '--cut--\r\n'
}

headers() { printf 'From: Contact <sender@e2e.test>\r\nTo: mailbox@e2e.test\r\nSubject: %s\r\nMIME-Version: 1.0\r\n' "$1"; }

enveloped() {
    headers "$1"
    printf 'Content-Type: application/pkcs7-mime; smime-type=enveloped-data; name=smime.p7m\r\nContent-Transfer-Encoding: base64\r\n\r\n'
    lines "$2" | crlf
}

deliver() {
    # shellcheck disable=SC2086
    $CONSOLE app:test:seed-crypto-mail --email="$EMAIL" --subject="$1" --raw-base64="$(base64 < "$2" | tr -d '\n')" < /dev/null
}

{ headers "Signed by the contact"; signed; } > "$WORK/signed.eml"
{ headers "Signed, then changed"; signed | sed 's/cellar/garden/'; } > "$WORK/broken.eml"
{
    headers "Signed all in one"
    printf 'Content-Type: application/pkcs7-mime; smime-type=signed-data; name=smime.p7m\r\nContent-Transfer-Encoding: base64\r\n\r\n'
    lines "$FIXTURES/opaque.der" | crlf
} > "$WORK/opaque.eml"
signed | openssl smime -encrypt -binary -aes256 -outform DER -out "$WORK/sealed.der" "$FIXTURES/own.pem"
enveloped "Sealed by the contact" "$WORK/sealed.der" > "$WORK/sealed.eml"
signed | sed 's/cellar/garden/' | openssl smime -encrypt -binary -aes256 -outform DER -out "$WORK/changed.der" "$FIXTURES/own.pem"
enveloped "Changed on the way" "$WORK/changed.der" > "$WORK/changed.eml"
enveloped "Sealed for somebody else" "$FIXTURES/other.der" > "$WORK/other.eml"
enveloped "Sealed with Camellia" "$FIXTURES/camellia.der" > "$WORK/camellia.eml"

deliver "Signed by the contact" "$WORK/signed.eml"
deliver "Signed, then changed" "$WORK/broken.eml"
deliver "Signed all in one" "$WORK/opaque.eml"
deliver "Sealed by the contact" "$WORK/sealed.eml"
deliver "Changed on the way" "$WORK/changed.eml"
deliver "Sealed for somebody else" "$WORK/other.eml"
deliver "Sealed with Camellia" "$WORK/camellia.eml"
