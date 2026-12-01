#!/bin/zsh
# Builds, checks and installs Twixt (tests/check-and-install.zsh), then runs real checks of the installed app
# (tests/real.zsh).
#   CHECKS   offline checks before installing: all when unset, "none" for none, else the names given
#   REAL     real checks after installing: none when unset, "all" for every one, else the names given
#   NO_INSTALL=1   real checks alone, without building or installing
#   CHECK_ONLY=1   the offline checks alone, on a fresh check build, without installing
#   NOW=1    start at once instead of waiting for the Mac to be left alone
# Which checks a change needs:
#   Twixt/Writing.swift: double-tap left Control, Restore Original ...... write writesel writeundo
#   Twixt/Selection.swift, the selection button in Twixt/Map.swift ..... select optclick
#   screenshot translation and text: the overlay in Twixt/Map.swift, OCR  translate extract auto
#   SnipSnap's capture view and toolbar .................................. copy cancel escape
#   Settings, keys, History, the status menu ............................. settings keys history menu
#   twixt:// links, the dictionary entry, the speaker, the system's backup translation ... link
#     (and REAL: fallback, the backup with the user's keys set aside)
#   SnipSnap's scrolling capture, pins, saving ........................... REAL: scroll pin save
#   drafts in other apps, key rotation ................................... REAL: textedit chrome
#   interface languages .................................................. REAL: language
#   the icon and other looks with no behaviour ........................... CHECKS=none
# While checks run, every other app is hidden: a window that closes hands the focus back to the app shown
# above the rest, which would take it from the next check. They are shown again at the end.
cd "${0:A:h:h}"
idle(){ ioreg -c IOHIDSystem | awk -F'= ' '/HIDIdleTime/{print int($2/1000000000);exit}'; }
# Another remote session working the Mac's apps (another conversation driving Chrome, say) would fight these
# checks for the front window; unless NOW is set they wait until this session has been the only one for two
# minutes, and the Mac has been left alone for a minute.
others(){ echo $(( $(pgrep -f "sshd-session: .*@notty" | wc -l) - 1 )); }
if [[ -z ${NOW:-} ]]; then
  alone=0
  for i in {1..2700}; do
    if (( $(others) <= 0 )); then (( alone += 1 )); else alone=0; fi
    (( alone >= 120 )) && break
    sleep 1
  done
  echo "other sessions: $(others), alone for $alone s at $(date +%H:%M:%S)"
  for i in {1..3600}; do test "$(idle)" -ge 60 && break; sleep 1; done
fi
echo "idle=$(idle) $(date +%H:%M:%S)"
checks=(${=CHECKS:-})
real=(${=REAL:-})
[[ $real == all ]] && real=()
shown=("${(@s:, :)$(osascript -e 'tell application "System Events" to get name of every process whose visible is true and background only is false and name is not "Finder"')}")
show_again(){
  for name in $shown; do
    [[ -n $name ]] && osascript -e "tell application \"System Events\" to set visible of process \"$name\" to true" >/dev/null 2>&1
  done
}
# Nothing on screen is needed to build and install without offline checks.
if [[ $checks != none || -n ${REAL:-} ]]; then
  trap show_again EXIT INT TERM HUP
  osascript -e 'tell application "System Events" to set visible of every process whose visible is true and background only is false and name is not "Finder" to false' >/dev/null
  open -a Finder
  echo "hidden while checking: ${(j:, :)shown}"
  # Every change of the app in front goes to build/front.log, to see what takes the focus from a check.
  xcrun swiftc -suppress-warnings tests/frontwatch.swift -o build/frontwatch && (build/frontwatch 1500 > build/front.log 2>&1 &)
fi
if [[ -n ${CHECK_ONLY:-} ]]; then
  zsh tests/offline.zsh $checks > build/offline-log 2>&1
  echo "tests-exit=$?"
  grep -E "^(PASS scenario|FAIL)" build/test-result
  exit 0
elif [[ -z ${NO_INSTALL:-} ]]; then
  rm -f build/install-log
  zsh tests/check-and-install.zsh $checks > build/check-and-install.log 2>&1
  cat build/check-and-install.log
  grep NOTE build/offline-log 2>/dev/null
  grep -qx "PASS installed" build/install-log 2>/dev/null || { echo "NOT INSTALLED: no real checks"; exit 3; }
fi
if [[ -n ${REAL:-} ]]; then
  zsh tests/real.zsh $real > build/real.log 2>&1
  cat build/real.log
fi
