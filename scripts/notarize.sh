#!/bin/bash
# Signs build/Mural.app with a Developer ID certificate, has Apple notarize it, and
# writes build/Mural.zip. CI only: it reads the secrets described in the README.
set -euo pipefail
cd "$(dirname "$0")/.."

for name in DEVELOPER_ID_P12 DEVELOPER_ID_PASSWORD APPLE_ID APPLE_APP_PASSWORD; do
  if [[ -z "${!name:-}" ]]; then
    echo "::error::The repository secret $name is missing. See \"Signed releases\" in the README."
    exit 1
  fi
done

app=build/Mural.app
tmp=$(mktemp -d)
keychain="$tmp/signing.keychain-db"
trap 'security delete-keychain "$keychain" 2>/dev/null || true; rm -rf "$tmp"' EXIT

# Put the certificate in a temporary keychain that codesign may use without asking.
password=$(uuidgen)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
base64 -D <<<"$DEVELOPER_ID_P12" >"$tmp/cert.p12"
security import "$tmp/cert.p12" -k "$keychain" -P "$DEVELOPER_ID_PASSWORD" -T /usr/bin/codesign
# Apple's intermediate certificate, which an exported .p12 usually leaves out.
curl -fsSL --retry 3 -o "$tmp/ca.cer" https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer
security import "$tmp/ca.cer" -k "$keychain"
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" login.keychain-db

identity=$(security find-identity -v -p codesigning "$keychain" |
  sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)
if [[ -z "$identity" ]]; then
  echo "::error::DEVELOPER_ID_P12 has no valid \"Developer ID Application\" certificate with its private key."
  exit 1
fi
team=$(sed 's/.*(\(.*\))$/\1/' <<<"$identity")

codesign --force --options runtime --timestamp --keychain "$keychain" --sign "$identity" "$app"
codesign --verify --strict --verbose=2 "$app"

login=(--apple-id "$APPLE_ID" --password "$APPLE_APP_PASSWORD" --team-id "$team")
ditto -c -k --keepParent "$app" "$tmp/upload.zip"
xcrun notarytool submit "$tmp/upload.zip" "${login[@]}" --wait --timeout 20m \
  --output-format json >"$tmp/result.json" || { cat "$tmp/result.json"; exit 1; }
status=$(plutil -extract status raw "$tmp/result.json")
echo "Notarization: $status"
if [[ "$status" != Accepted ]]; then
  xcrun notarytool log "$(plutil -extract id raw "$tmp/result.json")" "${login[@]}"
  exit 1
fi

# Attach Apple's ticket so the first launch works offline, then check as Gatekeeper would.
xcrun stapler staple "$app"
spctl --assess --type execute --verbose=2 "$app"
rm -f build/Mural.zip
ditto -c -k --keepParent "$app" build/Mural.zip
