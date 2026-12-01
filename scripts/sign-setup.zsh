# Creates (once) this Mac's own code-signing identity for Twixt, so a rebuilt Twixt keeps the same designated
# requirement, and with it the privacy permissions it was given. The keychain lives in Twixt's support folder
# and stays out of the keychain search list. macOS only signs with a certificate it trusts, so the first run
# asks it to trust this one for code signing, for this user only: it asks for the login password once.
set -eu
support="$HOME/Library/Application Support/Twixt"
dir="$support/Signing"
kc="$dir/signing.keychain-db"
mkdir -p "$dir"
chmod 700 "$support" "$dir"
name="Twixt Local Signing"
[[ -s "$dir/identity-name" ]] && name=$(<"$dir/identity-name")
if [[ ! -f "$kc" ]]; then
  cd "$dir"
  print -r -- "$name" > identity-name
  before=("${(@f)$(security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//')}")
  pw=$(/usr/bin/openssl rand -hex 24)
  print -r -- "$pw" > keychain-password
  chmod 600 keychain-password
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 3650 \
    -subj "/CN=$name" -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey key.pem -in cert.pem -out identity.p12 -passout "pass:$pw"
  security create-keychain -p "$pw" "$kc"
  security list-keychains -d user -s "${before[@]}"
  security set-keychain-settings "$kc"
  security unlock-keychain -p "$pw" "$kc"
  security import identity.p12 -k "$kc" -P "$pw" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pw" "$kc" >/dev/null
  rm -f key.pem identity.p12
fi
security unlock-keychain -p "$(<"$dir/keychain-password")" "$kc"
if ! security find-identity -v -p codesigning "$kc" | grep -q "\"$name\""; then
  # The installer asks once; when that was declined, the build doesn't ask again.
  [[ -n ${TWIXT_NO_TRUST_PROMPT:-} ]] && exit 5
  print -r -- "Twixt: macOS will now ask for your login password, once, to trust Twixt's signing certificate on this Mac."
  security add-trusted-cert -r trustRoot -p codeSign -k "$kc" "$dir/cert.pem"
fi
security find-identity -v -p codesigning "$kc" | grep -q "\"$name\"" || {
  print -r -- "Twixt: the signing certificate is not trusted, so Twixt can't be signed. Run the installer again and enter your password when macOS asks." >&2
  exit 5
}
