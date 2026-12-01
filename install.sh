#!/bin/zsh
# Installs or updates Twixt: builds it from its source on this Mac, signs it with this Mac's own certificate
# and puts it in ~/Applications. Run it again to update; the permissions Twixt was given stay.
#   /bin/zsh -c "$(curl -fsSL https://raw.githubusercontent.com/bytesCaleb/twixt/main/install.sh)"
#   zsh install.sh            from a copy of the source
#   zsh install.sh --check    what is installed, and what is missing (from the web: add "twixt --check")
#   zsh install.sh --build    build into ./build without installing
# Needs macOS 14 or later and Apple's Command Line Tools (free; macOS offers to install them).
set -eu
setopt pipefail
repo=${TWIXT_REPO:-https://github.com/bytesCaleb/twixt}
app="$HOME/Applications/Twixt.app"
support="$HOME/Library/Application Support/Twixt"
mode=${1:-install}
say(){ print -r -- "Twixt: $*" }
fail(){ print -r -- "Twixt: $*" >&2; exit 1 }
macos=$(sw_vers -productVersion)
tools=$(xcrun --find swiftc 2>/dev/null || true)
# Signed with this Mac's certificate rather than ad hoc (the output is read whole: grep -q could cut codesign off).
signed(){ local req; req=$(codesign -d -r- "$app" 2>&1 || true); [[ $req == *'certificate leaf'* ]] }

if [[ $mode == --check ]]; then
  if (( ${macos%%.*} >= 14 )); then say "macOS $macos: supported"; else say "macOS $macos: Twixt needs macOS 14 or later"; fi
  if [[ -n $tools ]]; then say "Command Line Tools: installed"; else say "Command Line Tools: missing (xcode-select --install)"; fi
  if [[ -d $app ]]; then
    running=$(pgrep -x Twixt >/dev/null && echo running || echo "not running")
    say "installed: $(defaults read "$app/Contents/Info.plist" CFBundleShortVersionString) in ~/Applications, $running"
    if signed; then say "signed with this Mac's certificate"
    else say "signed ad hoc: macOS asks for its permissions again after each update"; fi
  else
    say "not installed"
  fi
  keys=0
  [[ -f $support/keys ]] && keys=$(grep -c '[^[:space:]]' "$support/keys" || true)
  say "DeepL keys: ${keys:-0} (optional; on macOS 26 Apple's own translation works without one)"
  exit 0
fi

(( ${macos%%.*} >= 14 )) || fail "Twixt needs macOS 14 or later; this Mac has $macos."
if [[ -z $tools ]]; then
  xcode-select --install >/dev/null 2>&1 || true
  fail "Apple's Command Line Tools are needed to build Twixt. Finish the installer macOS has opened, then run this again."
fi

# The source: this copy, or the latest from GitHub when the script came straight from the web.
src=${0:A:h}
if [[ ! -f $src/scripts/build.zsh || ! -d $src/Twixt ]]; then
  src=$(mktemp -d /tmp/twixt-install.XXXXXX)
  # Removed when done; kept when the build fails, for its log.
  trap 'rm -rf "$src"' EXIT
  say "downloading the source"
  curl -fsSL "$repo/archive/refs/heads/main.tar.gz" | tar -xz -C "$src" --strip-components 1 || fail "couldn't download $repo"
fi
built(){ zsh scripts/$1.zsh > build/$1.log 2>&1 && return; trap - EXIT; tail -20 build/$1.log >&2; fail "the build failed; see $src/build/$1.log"; }
cd "$src"
version=$(grep -o 'CFBundleShortVersionString="[^"]*"' Twixt/bundle.py | cut -d'"' -f2)
mkdir -p build
# Signing is set up first, where its one question (the login password, the first time) can be seen.
if ! zsh scripts/sign-setup.zsh; then
  say "signing will be ad hoc this time"
  export TWIXT_NO_TRUST_PROMPT=1
fi
say "building Twixt $version (a minute or two the first time)"
built build-snipsnap
built build
if [[ $mode == --build ]]; then
  # A downloaded copy is kept, since the build is what was asked for.
  trap - EXIT
  say "built $src/build/Twixt.app"
  exit 0
fi

first=$([[ -d $app ]] && echo no || echo yes)
if pgrep -x Twixt >/dev/null; then
  killall -TERM Twixt 2>/dev/null || true
  for i in {1..50}; do pgrep -x Twixt >/dev/null || break; sleep 0.1; done
fi
mkdir -p "$HOME/Applications"
rm -rf "$app.new"
ditto build/Twixt.app "$app.new"
rm -rf "$app"
mv "$app.new" "$app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
open "$app"
say "installed Twixt $version in ~/Applications, and started it"
if ! signed; then
  say "it is signed ad hoc, so macOS will ask for its permissions again after each update; run this again in Terminal and enter your password when asked to keep them"
fi
if [[ $first == yes ]]; then
  say "last step: turn Twixt on in the two pages of System Settings opening now, Accessibility and Screen & System Audio Recording"
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
  sleep 1
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
fi
