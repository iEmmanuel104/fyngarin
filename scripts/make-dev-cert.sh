#!/usr/bin/env bash
# One-time: creates a self-signed code-signing identity "Fyngarin Dev" in your login keychain.
# Why: macOS ties Camera + Accessibility permissions to the app's signature. Ad-hoc
# signatures change on every build, so you'd have to re-grant after each rebuild.
# A stable self-signed identity keeps the grants.
#
# macOS will ask for your login password to trust the certificate for code signing.
set -euo pipefail

NAME="Fyngarin Dev"
if security find-identity -p codesigning | grep -q "\"$NAME\""; then
  echo "'$NAME' already exists."
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
OPENSSL=/usr/bin/openssl  # LibreSSL: produces a PKCS#12 that `security import` accepts

cat > "$WORK/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" >/dev/null 2>&1
PASS="fyngarin-$(date +%s)"
"$OPENSSL" pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -name "$NAME" -out "$WORK/id.p12" -passout "pass:$PASS" >/dev/null 2>&1

KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
security import "$WORK/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$WORK/cert.pem"

echo "Created '$NAME'. Rebuild with scripts/bundle.sh, then grant Camera + Accessibility once."
