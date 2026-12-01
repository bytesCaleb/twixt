# Builds build/Twixt.app from Twixt/ and the SnipSnap library (scripts/build-snipsnap.zsh), and signs it.
set -eu
cd "${0:A:h:h}"
bundle=build/Twixt.app
python3 Twixt/bundle.py "$bundle"
arch=$([[ $(sysctl -n hw.optional.arm64 2>/dev/null) == 1 ]] && echo arm64 || echo x86_64)
xcrun swiftc -swift-version 5 -target $arch-apple-macos14.0 -O -parse-as-library -I build -L build -lSnipSnapKit Twixt/*.swift -o "$bundle/Contents/MacOS/Twixt"
mkdir -p "$bundle/Contents/Resources"
cp LICENSE "$bundle/Contents/Resources/LICENSE"
cp SnipSnap/LICENSE "$bundle/Contents/Resources/SnipSnap-LICENSE"
# The app icon is drawn by icon/AppIcon.swift; it is drawn again only when that file changes.
if [[ ! -f build/AppIcon.icns || icon/AppIcon.swift -nt build/AppIcon.icns ]]; then
  xcrun swiftc -suppress-warnings -swift-version 5 icon/AppIcon.swift -o build/appicon
  rm -rf build/AppIcon.iconset
  build/appicon build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
# A stable signature keeps the app's privacy permissions across rebuilds.
zsh scripts/sign.zsh "$bundle"
