#!/bin/zsh
# Removes Twixt from this Mac: the app, its settings and its history.
#   zsh uninstall.sh          keeps the DeepL keys, the ChatGPT sign-in and the signing certificate, for a reinstall
#   zsh uninstall.sh --all    removes those too
set -eu
say(){ print -r -- "Twixt: $*" }
app="$HOME/Applications/Twixt.app"
support="$HOME/Library/Application Support/Twixt"
if pgrep -x Twixt >/dev/null; then
  killall -TERM Twixt 2>/dev/null || true
  for i in {1..50}; do pgrep -x Twixt >/dev/null || break; sleep 0.1; done
fi
if [[ -d $app ]]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$app" 2>/dev/null || true
  rm -rf "$app"
fi
defaults delete io.github.bytescaleb.twixt 2>/dev/null || true
rm -rf "$support/History" "$support/mine" "$support/target" "$support/resting" "${TMPDIR:-/tmp}/Twixt" \
  "$HOME/Library/Logs/Twixt.log" "$HOME/Library/Logs/Twixt.log.old"
if [[ ${1:-} == --all ]]; then
  if [[ -f "$support/Signing/cert.pem" ]]; then security remove-trusted-cert "$support/Signing/cert.pem" 2>/dev/null || true; fi
  if [[ -f "$support/Signing/signing.keychain-db" ]]; then security delete-keychain "$support/Signing/signing.keychain-db" 2>/dev/null || true; fi
  rm -rf "$support"
  say "removed Twixt with its settings, history, DeepL keys, ChatGPT sign-in and signing certificate"
else
  say "removed Twixt with its settings and history; the DeepL keys, the ChatGPT sign-in and the signing certificate stay for a reinstall"
fi
say "System Settings may still list Twixt under Privacy & Security and under Login Items; select it there and click − to remove it"
