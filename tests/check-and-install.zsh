#!/bin/zsh
# Builds and installs, after the offline checks named on the command line (those the change touches, see
# tests/all.zsh), all of them when none are named, or none with "none". Output: build/check-and-install.log.
cd "${0:A:h:h}"
echo "start $(date +%H:%M:%S)"
if [[ ${1:-} == none ]]; then
  : > build/tested
  : > build/test-result
  rm -f build/offline-log
  echo "no offline checks"
else
  zsh tests/offline.zsh "$@" > build/offline-log 2>&1
  echo "tests-exit=$?"
  grep -E "^(PASS scenario|FAIL)" build/test-result
  while read -r s; do
    [[ -z $s ]] || grep -qx "PASS scenario $s" build/test-result || { tail -5 build/offline-log; echo "DONE tests failed"; exit 3; }
  done < build/tested
fi
zsh tests/install-checked.zsh > build/install-log 2>&1
echo "install-exit=$?"
grep -E "status item|NOTE|FAIL|PASS installed" build/install-log
echo "DONE $(date +%H:%M:%S)"
