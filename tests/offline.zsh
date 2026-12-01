# The offline checks (tests/ScreenCheck.swift): a check build of Twixt that translates only agreed sample
# texts, never reaches DeepL and keeps its keys, settings and history apart. Every scenario, or those named.
set -eu
setopt pipefail
cd "${0:A:h:h}"
zsh scripts/build-snipsnap.zsh
app=build/TwixtCheck.app
python3 Twixt/bundle.py "$app" fixture
arch=$([[ $(sysctl -n hw.optional.arm64 2>/dev/null) == 1 ]] && echo arm64 || echo x86_64)
xcrun swiftc -D FIXTURE -suppress-warnings -target $arch-apple-macos14.0 -parse-as-library -I build -L build -lSnipSnapKit Twixt/*.swift -o "$app/Contents/MacOS/TwixtCheck"
codesign --force -s - "$app"
xcrun swiftc -suppress-warnings -parse-as-library tests/ScreenCheck.swift -o build/check
# A check build started directly by the checker does not always end on a plain kill.
cleanup(){ pkill -f "$PWD/$app/Contents/MacOS/TwixtCheck" || true; sleep 0.3; pkill -9 -f "$PWD/$app/Contents/MacOS/TwixtCheck" || true; }
# The installed Twixt watches the same mouse and keys as the check build; it waits out the checks.
pkill -x Twixt || true
reopen(){ cleanup; open -g "$HOME/Applications/Twixt.app" >/dev/null 2>&1 || true; }
trap reopen EXIT
: > build/test-result
idle(){ ioreg -c IOHIDSystem | awk -F'= ' '/HIDIdleTime/{print int($2/1000000000);exit}'; }
scenarios=(translate extract copy auto cancel escape history settings keys menu select optclick write writesel writeundo link)
(( $# )) && scenarios=("$@")
print -l $scenarios > build/tested
for scenario in $scenarios; do
  # Every scenario starts a fresh app: the shortcut and other settings are read at launch. One that someone
  # interrupted by using the Mac runs once more after the Mac has been left alone for 20 seconds.
  for attempt in 1 2; do
    cleanup; sleep 0.5
    build/check "$PWD/$app" --scenario $scenario > build/scenario-result
    cat build/scenario-result
    grep -qx "PASS scenario $scenario" build/scenario-result && break
    # The app named as being in front when the check stopped, unless it is the check build.
    intruder=$(grep -oE "(another app came to the front: |in front )[A-Za-z0-9.-]+" build/scenario-result | head -1 | awk '{print $NF}' || true)
    [[ $intruder == (none|io.github.bytescaleb.twixt.check) ]] && intruder=""
    if [[ $attempt == 1 && -n $intruder ]]; then
      echo "NOTE $scenario was interrupted by $intruder; it is hidden and the check runs again once the Mac is left alone"
      osascript -e "tell application \"System Events\" to set visible of (every process whose bundle identifier is \"$intruder\") to false" >/dev/null 2>&1 || true
      open -a Finder || true
      for i in {1..600}; do test "$(idle)" -ge 20 && break; sleep 1; done
      continue
    fi
    break
  done
  cat build/scenario-result >> build/test-result
  grep -qx "PASS scenario $scenario" build/test-result
done
