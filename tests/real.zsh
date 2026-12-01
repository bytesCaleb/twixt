#!/bin/zsh
# Real checks of the installed Twixt (tests/RealCheck.swift), one scenario at a time, all of them or
# those named on the command line; output in build/real-result. For the TextEdit check a DeepL key that
# cannot work goes first in the key list, to see it set aside and the next key translate; the list is put
# back right after. Records the checks leave in History, and their images, are removed at the end.
setopt pipefail
cd "${0:A:h:h}"
mkdir -p build /tmp/twixt-real
xcrun swiftc -suppress-warnings -parse-as-library tests/RealCheck.swift -o build/realcheck || { echo "FAIL build"; exit 4; }
cfg="$HOME/Library/Application Support/Twixt"
started=$(date +%s)
backup=$(mktemp -d /tmp/twixt-real/keys.XXXXXXXX)
chmod 700 $backup
cp -p $cfg/keys $backup/keys
had_resting=no
if [[ -f $cfg/resting ]]; then cp -p $cfg/resting $backup/resting; had_resting=yes; fi
put_back(){
  [[ -d $backup ]] || return 0
  cp -p $backup/keys $cfg/keys
  if [[ $had_resting == yes ]]; then cp -p $backup/resting $cfg/resting; else rm -f $cfg/resting; fi
  rm -rf $backup
}
trap put_back EXIT INT TERM HUP
: > build/real-result
idle(){ ioreg -c IOHIDSystem | awk -F'= ' '/HIDIdleTime/{print int($2/1000000000);exit}'; }
# The editors these checks bring forward are hidden again, so a closing window cannot hand them the focus.
tuck(){ osascript -e "tell application \"System Events\" to set visible of every process whose name is \"$1\" to false" >/dev/null 2>&1; open -a Finder; sleep 1; }
# One check; if someone using the Mac interrupted it, once more after the Mac has been left alone 20 seconds.
check(){
  local out
  for attempt in 1 2; do
    out=$(build/realcheck --scenario $1)
    print -r -- "$out"
    [[ $attempt == 1 ]] && print -r -- "$out" | grep -q "another app came to the front" || break
    echo "NOTE $1 was interrupted; it runs again once the Mac is left alone"
    for i in {1..600}; do test "$(idle)" -ge 20 && break; sleep 1; done
  done
}
fake=00000000-0000-4000-8000-000000000000:fx
fake_id=$(printf %s $fake | shasum -a 256 | cut -c1-16)
# fallback runs before textedit: both set the user's keys aside, and textedit's put_back ends the backup.
scenarios=(fallback textedit chrome language annotate save pin scroll)
(( $# )) && scenarios=("$@")
for s in $scenarios; do
  if [[ $s == fallback ]]; then
    # Only a key that cannot work: DeepL refuses it, and Apple's translation on this Mac answers instead.
    if [[ ! -d $backup ]]; then echo "FAIL fallback: the key list's backup is gone; run it before textedit" | tee -a build/real-result; continue; fi
    print -r -- $fake > $cfg/keys.next && chmod 600 $cfg/keys.next && mv $cfg/keys.next $cfg/keys
    check fallback | tee -a build/real-result
    cp -p $backup/keys $cfg/keys
    if [[ $had_resting == yes ]]; then cp -p $backup/resting $cfg/resting; else rm -f $cfg/resting; fi
    cmp -s $backup/keys $cfg/keys || echo "FAIL the key list was not put back after fallback" | tee -a build/real-result
    continue
  fi
  if [[ $s == textedit ]]; then
    { print -r -- $fake; cat $backup/keys } > $cfg/keys.next && chmod 600 $cfg/keys.next && mv $cfg/keys.next $cfg/keys
    check textedit | tee -a build/real-result
    tuck TextEdit
    # The first translation of the run went through: the key ahead of the user's ones must have been set aside.
    if grep -q "^$fake_id"$'\t' $cfg/resting 2>/dev/null && grep -q "^PASS TextEdit: double-tapping" build/real-result; then
      echo "PASS the unusable key was set aside and the next key translated" | tee -a build/real-result
    else
      echo "FAIL key rotation: the unusable key was not set aside" | tee -a build/real-result
    fi
    put_back
    [[ -s $cfg/keys ]] || echo "FAIL the key list is empty after putting it back" | tee -a build/real-result
    continue
  fi
  sleep 1
  check $s | tee -a build/real-result
  [[ $s == chrome ]] && tuck "Google Chrome"
  # A language check that stopped halfway leaves its choice behind; the app goes back to the system's.
  if [[ $s == language ]] && defaults read io.github.bytescaleb.twixt AppleLanguages >/dev/null 2>&1; then
    killall -TERM Twixt 2>/dev/null
    for i in {1..50}; do pgrep -x Twixt >/dev/null || break; sleep .1; done
    defaults delete io.github.bytescaleb.twixt AppleLanguages
    open -g "$HOME/Applications/Twixt.app"
    sleep 2
    echo "NOTE the interface language was put back to the system's" | tee -a build/real-result
  fi
done
# The app is quit while its record list is edited, then opened again.
if pgrep -x Twixt >/dev/null; then killall -TERM Twixt; fi
for i in {1..50}; do pgrep -x Twixt >/dev/null || break; sleep .1; done
python3 - "$started" <<'PY' | tee -a build/real-result
import json, os, sys
start = float(sys.argv[1]) - 978307200  # the app's dates count seconds from 2001
folder = os.path.expanduser('~/Library/Application Support/Twixt/History')
path = os.path.join(folder, 'entries.json')
entries = json.load(open(path))
keep = [e for e in entries if e['date'] < start]
for e in entries:
    if e['date'] >= start:
        for suffix in ('.png', '-thumb.jpg'):
            image = os.path.join(folder, e['id'] + suffix)
            if os.path.exists(image):
                os.remove(image)
with open(path + '.next', 'w') as f:
    json.dump(keep, f)
os.replace(path + '.next', path)
print(f"NOTE removed {len(entries) - len(keep)} records the checks made")
PY
open -g "$HOME/Applications/Twixt.app"
rm -rf /tmp/twixt-real
echo "DONE"
