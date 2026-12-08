#!/bin/bash
# Make a fixed local signing certificate for ReviewPing, once per Mac.
#
# macOS remembers Accessibility access per app signature. An ad hoc
# signature changes on every build, so access would be lost after each
# update. Signing every build with this one certificate keeps it.
#
# The certificate lives in its own keychain, unlocked with a random password
# kept in your login keychain, so building never shows a password prompt.
# Prints the keychain path. Safe to run again.
set -euo pipefail

name="ReviewPing Local Signing"
keychain="$HOME/Library/Keychains/reviewping-signing.keychain-db"
service="reviewping-signing-keychain"

if ! security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
  echo "Creating the local signing certificate (once)..." >&2
  rm -f "$keychain"
  password="$(/usr/bin/openssl rand -hex 24)"
  security add-generic-password -U -a "$USER" -s "$service" -w "$password"
  security create-keychain -p "$password" "$keychain"
  security set-keychain-settings "$keychain"

  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -subj "/CN=$name" \
    -addext "basicConstraints=critical,CA:false" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" \
    -out "$work/id.p12" -passout "pass:$password" 2>/dev/null
  security import "$work/id.p12" -k "$keychain" -P "$password" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
fi

password="$(security find-generic-password -a "$USER" -s "$service" -w)"
security unlock-keychain -p "$password" "$keychain"

# codesign only finds identities in keychains on the search list.
if ! security list-keychains -d user | grep -q "reviewping-signing"; then
  current=()
  while IFS= read -r line; do
    line="${line//\"/}"
    line="$(echo "$line" | xargs)"
    [[ -n "$line" ]] && current+=("$line")
  done < <(security list-keychains -d user)
  security list-keychains -d user -s "${current[@]}" "$keychain"
fi

# codesign only uses a trusted certificate. Trusting it for code signing
# shows one macOS password dialog, the first time only.
if ! security find-identity -v -p codesigning "$keychain" | grep -q "$name"; then
  echo "Trusting the certificate for code signing. macOS asks for your password once..." >&2
  pem="$(mktemp)"
  security find-certificate -c "$name" -p "$keychain" > "$pem"
  security add-trusted-cert -r trustRoot -p codeSign -k "$keychain" "$pem"
  rm -f "$pem"
fi
echo "$keychain"
