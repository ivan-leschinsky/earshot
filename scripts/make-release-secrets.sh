#!/usr/bin/env bash
# Makes the two release secrets once: the self-signed "Earshot Release Signing" certificate and the Sparkle EdDSA key.
# Writes the public key to scripts/sparkle-public-key.txt and the secrets to the folder you name.
# Back that folder up: installed copies accept updates signed with this EdDSA key only.
set -euo pipefail

OUT="${1:?Usage: $0 <new folder outside the repository>}"
cd "$(dirname "$0")/.."
[ ! -e scripts/sparkle-public-key.txt ] || { echo "The release key already exists: a new one would stop installed copies updating." >&2; exit 1; }
[ ! -e "$OUT" ] || { echo "$OUT already exists." >&2; exit 1; }
KEYS=build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys
[ -x "$KEYS" ] || { echo "Run make app first: it downloads Sparkle's tools." >&2; exit 1; }
umask 077
mkdir -p "$OUT"

/usr/bin/openssl rand -base64 24 | tr -d '\n' > "$OUT/certificate-password"
cat > "$OUT/openssl.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = Earshot Release Signing
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
# macOS LibreSSL writes a PKCS#12 that `security import` reads; OpenSSL 3 may not.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$OUT/openssl.cnf" \
  -keyout "$OUT/key.pem" -out "$OUT/certificate.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$OUT/key.pem" -in "$OUT/certificate.pem" -name "Earshot Release Signing" \
  -out "$OUT/certificate.p12" -passout "file:$OUT/certificate-password"
rm "$OUT/key.pem" "$OUT/openssl.cnf"

"$KEYS" --account earshot-release >&2
"$KEYS" --account earshot-release -x "$OUT/sparkle-private-key" >&2
(umask 022; "$KEYS" --account earshot-release -p > scripts/sparkle-public-key.txt)
echo "Secrets are in $OUT. Public key: $(cat scripts/sparkle-public-key.txt)"
