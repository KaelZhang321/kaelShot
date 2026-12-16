#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="${1:-kaelShot Local Signing}"

if security find-identity -v -p codesigning 2>/dev/null | grep -q "$CERT_NAME"; then
    echo "Signing identity '$CERT_NAME' already exists in Keychain:"
    security find-identity -v -p codesigning | grep "$CERT_NAME"
    exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/cert.cfg" <<EOF
[ req ]
distinguished_name = req_dn
x509_extensions = codesign_ext
prompt = no

[ req_dn ]
CN = $CERT_NAME

[ codesign_ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

echo "==> Generating self-signed code signing certificate '$CERT_NAME'..."
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMP_DIR/key.pem" \
    -out "$TMP_DIR/cert.pem" \
    -days 3650 \
    -config "$TMP_DIR/cert.cfg"

/usr/bin/openssl pkcs12 -export \
    -out "$TMP_DIR/cert.p12" \
    -inkey "$TMP_DIR/key.pem" \
    -in "$TMP_DIR/cert.pem" \
    -passout pass:kaelshot-local

echo "==> Importing certificate into login keychain (macOS may prompt for your login password)..."
security import "$TMP_DIR/cert.p12" \
    -k "$HOME/Library/Keychains/login.keychain-db" \
    -P kaelshot-local \
    -T /usr/bin/codesign

echo "==> Setting code signing trust (macOS will prompt to approve trust)..."
security add-trusted-cert -p codeSign -k "$HOME/Library/Keychains/login.keychain-db" "$TMP_DIR/cert.pem"

echo "==> Done! Available signing identities:"
security find-identity -v -p codesigning
echo ""
echo "Now run ./scripts/package.sh to sign kaelShot with '$CERT_NAME'."
