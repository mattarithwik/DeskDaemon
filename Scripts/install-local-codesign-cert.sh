#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="DeskDaemon Local Developer"
TMP_DIR="$(mktemp -d)"
KEY_PATH="$TMP_DIR/deskdaemon.key"
CERT_PATH="$TMP_DIR/deskdaemon.crt"
P12_PATH="$TMP_DIR/deskdaemon.p12"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

if /usr/bin/security find-identity -v -p codesigning 2>/dev/null | grep -q "$CERT_NAME"; then
  echo "$CERT_NAME already exists."
  exit 0
fi

/usr/bin/openssl req \
  -newkey rsa:2048 \
  -nodes \
  -x509 \
  -days 3650 \
  -subj "/CN=$CERT_NAME/" \
  -keyout "$KEY_PATH" \
  -out "$CERT_PATH"

/usr/bin/openssl pkcs12 \
  -export \
  -passout pass: \
  -inkey "$KEY_PATH" \
  -in "$CERT_PATH" \
  -name "$CERT_NAME" \
  -out "$P12_PATH"

/usr/bin/security import "$P12_PATH" \
  -k "$KEYCHAIN" \
  -P "" \
  -T /usr/bin/codesign

/usr/bin/security set-key-partition-list \
  -S apple-tool:,apple:,codesign: \
  -s \
  -k "" \
  "$KEYCHAIN" >/dev/null 2>&1 || true

echo "Installed $CERT_NAME. Rebuild with Scripts/build-app.sh, then grant Accessibility once for the rebuilt app."
