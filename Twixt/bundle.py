import plistlib
import shutil
import sys
from pathlib import Path

bundle = Path(sys.argv[1])
fixture = len(sys.argv) > 2
name = "TwixtCheck" if fixture else "Twixt"
title = "Twixt Check" if fixture else "Twixt"
action = "Translate with Twixt (Check)" if fixture else "Translate with Twixt"
info = dict(CFBundleName=name, CFBundleDisplayName=title,
            CFBundleIdentifier="io.github.bytescaleb.twixt.check" if fixture else "io.github.bytescaleb.twixt",
            CFBundleExecutable=name, CFBundlePackageType="APPL", CFBundleInfoDictionaryVersion="6.0",
            CFBundleVersion="21", CFBundleShortVersionString="1.6.5", CFBundleIconFile="AppIcon",
            CFBundleDevelopmentRegion="en", CFBundleLocalizations=["en", "zh-Hans"],
            NSHumanReadableCopyright="Copyright © 2026 bytesCaleb. MIT License.",
            CFBundleURLTypes=[dict(CFBundleURLName="io.github.bytescaleb.twixt", CFBundleURLSchemes=[
                "twixt-check" if fixture else "twixt"])], LSUIElement=True, LSMinimumSystemVersion="14.0",
            NSServices=[dict(NSMenuItem={"default":action}, NSMessage="readSelection", NSPortName=name,
                             NSSendTypes=["public.utf8-plain-text","NSStringPboardType"], NSRequiredContext={})])
(bundle / "Contents/MacOS").mkdir(parents=True, exist_ok=True)
(bundle / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
# The interface text: English is the key, each .lproj beside this script holds a translation.
resources = bundle / "Contents/Resources"
for language in Path(__file__).parent.glob("*.lproj"):
    shutil.copytree(language, resources / language.name, dirs_exist_ok=True)
