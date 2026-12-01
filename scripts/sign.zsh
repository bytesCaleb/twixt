# Usage: zsh sign.zsh APP_BUNDLE
# Signs Twixt with this Mac's own identity (sign-setup.zsh), the same one every time. When that identity
# can't be set up or trusted (the password was not given, or no one is at the Mac to give it), the app is
# signed ad hoc, and macOS asks for its permissions again after each update.
set -eu
if ! zsh "${0:A:h}/sign-setup.zsh"; then
  print -r -- "Twixt: signed ad hoc" >&2
  codesign --force --sign - "$1"
  codesign --verify --strict "$1"
  exit 0
fi
dir="$HOME/Library/Application Support/Twixt/Signing"
kc="$dir/signing.keychain-db"
name=$(<"$dir/identity-name")
# codesign finds an identity only through the search list, so the private keychain joins it while it signs.
before=("${(@f)$(security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//')}")
restore(){ security list-keychains -d user -s "${before[@]}" }
trap restore EXIT
security list-keychains -d user -s "${before[@]}" "$kc"
codesign --force --sign "$name" "$1"
restore
trap - EXIT
codesign --verify --strict "$1"
