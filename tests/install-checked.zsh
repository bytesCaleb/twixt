set -eu
# Installs a checked build of Twixt. The previous app stays in place until every check has passed and is put
# back if one fails; after a good install it is kept in build/replaced until the next one.
cd "${0:A:h:h}"
app="$HOME/Applications/Twixt.app"
bin=Contents/MacOS/Twixt
reg=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
# Only the offline checks run for this build need to have passed: build/tested lists them.
while read -r s; do [[ -z $s ]] || grep -qx "PASS scenario $s" build/test-result; done < build/tested
zsh scripts/build-snipsnap.zsh
zsh scripts/build.zsh
stage=$(mktemp -d "$HOME/Applications/.twixt-stage.XXXXXXXX")
ditto build/Twixt.app "$stage/update"
stop(){
  if pgrep -x "$1" >/dev/null; then killall -TERM "$1"
    for i in {1..80}; do pgrep -x "$1" >/dev/null || return 0; sleep .1; done; return 1
  fi
}
swap(){
  python3 -c 'import ctypes,os,sys
f=ctypes.CDLL(None,use_errno=True).renamex_np
if f(os.fsencode(sys.argv[1]),os.fsencode(sys.argv[2]),2): raise OSError(ctypes.get_errno(),"bundle exchange")' "$stage/update" "$app"
}
start(){
  "$reg" -f "$app"
  open -g "$app"
  for i in {1..40}; do pgrep -x Twixt >/dev/null && return 0; sleep .2; done
  return 1
}
swapped=no
rollback(){
  stop Twixt || true
  if [[ $swapped == yes ]]; then swap; fi
  start || true
  rm -rf "$stage"
}
stop Twixt
trap rollback ZERR
swap
swapped=yes
start
codesign --verify --strict "$app"
cmp build/Twixt.app/"$bin" "$app/$bin"
idle(){ ioreg -c IOHIDSystem | awk -F'= ' '/HIDIdleTime/{print int($2/1000000000);exit}'; }
: > build/installed-shortcut
for attempt in 1 2; do
  for i in {1..30}; do test "$(idle)" -ge 4 && break; sleep 1; done
  build/check --production | tee -a build/installed-shortcut
  grep -qx 'PASS installed windows open' build/installed-shortcut && break
done
grep -qx 'PASS installed windows open' build/installed-shortcut
trap - ZERR
rm -rf build/replaced
mv "$stage/update" build/replaced
rmdir "$stage"
echo "PASS installed"
