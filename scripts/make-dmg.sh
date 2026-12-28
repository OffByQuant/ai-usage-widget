#!/bin/sh
# Builds build/AI-Usage-Widget.dmg, signed with a self-signed certificate that is made on the first run.
# Keep that certificate: a build signed with a different one can't read the OpenAI keys people have saved.
set -eu
cd "$(dirname "$0")/.."
NAME=ai-usage-widget-signing
SIGN_KEYCHAIN="$HOME/Library/Keychains/$NAME.keychain-db"
DMG=build/AI-Usage-Widget.dmg
TEMP=$(mktemp -d)
trap 'rm -rf "$TEMP"' EXIT

if [ ! -e "$SIGN_KEYCHAIN" ]; then
  pass=$(/usr/bin/openssl rand -hex 24)
  cat > "$TEMP/cert.cnf" <<CNF
[req]
distinguished_name=name
x509_extensions=ext
prompt=no
[name]
CN=AI Usage Widget (self-signed)
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CNF
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$TEMP/cert.cnf" \
    -keyout "$TEMP/key.pem" -out "$TEMP/cert.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$TEMP/key.pem" -in "$TEMP/cert.pem" -out "$TEMP/cert.p12" -passout "pass:$pass"
  # The new keychain's password is kept in the login keychain.
  security add-generic-password -U -s "$NAME" -a "$NAME" -w "$pass"
  security create-keychain -p "$pass" "$SIGN_KEYCHAIN"
  security import "$TEMP/cert.p12" -k "$SIGN_KEYCHAIN" -P "$pass" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$SIGN_KEYCHAIN" >/dev/null
fi
security unlock-keychain -p "$(security find-generic-password -s "$NAME" -a "$NAME" -w)" "$SIGN_KEYCHAIN"
SIGN_ID=$(security find-certificate -Z "$SIGN_KEYCHAIN" | sed -n 's/^SHA-1 hash: //p')
export SIGN_ID SIGN_KEYCHAIN

scripts/build.sh
mkdir "$TEMP/dmg"
mv build/UsageWidget.app "$TEMP/dmg/"  # Moved, not copied: links must have only one app to open.
ln -s /Applications "$TEMP/dmg/Applications"
hdiutil create -quiet -volname "AI Usage Widget" -srcfolder "$TEMP/dmg" -format UDZO -fs HFS+ "$DMG"
hdiutil verify -quiet "$DMG"
echo "Built $DMG"
shasum -a 256 "$DMG"
