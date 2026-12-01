# Builds the parts of SnipSnap that Twixt uses (the capture view, annotations, pins, the scrolling capture) into
# build/libSnipSnapKit.a. SnipSnap's own app shell is left out: its menu bar item, settings window, global
# hotkeys and update check, its input translation and its screenshot history.
set -eu
cd "${0:A:h:h}"
mkdir -p build
lib=build/libSnipSnapKit.a
# Built again only when SnipSnap's sources or this script changed.
if [[ -f $lib && ! scripts/build-snipsnap.zsh -nt $lib && -z $(find SnipSnap -name '*.swift' -newer $lib | head -1) ]]; then exit 0; fi
# This Mac's own architecture, also from a Terminal running under Rosetta.
arch=$([[ $(sysctl -n hw.optional.arm64 2>/dev/null) == 1 ]] && echo arm64 || echo x86_64)
sources=(SnipSnap/Sources/SnipSnap/**/*.swift)
sources=(${sources:#*/(App/*|Hotkeys/*|Models/HistoryManager.swift|Views/(MainControlWindow|PreferencesView|HotkeyRecorderView).swift|Translation/InputTranslate*)})
xcrun swiftc -suppress-warnings -swift-version 5 -target $arch-apple-macos13.0 -parse-as-library -O -whole-module-optimization -emit-library -static -emit-module -module-name SnipSnapKit -emit-module-path build/SnipSnapKit.swiftmodule -o $lib "${sources[@]}"
