#!/bin/bash
set -euo pipefail
# Inspect installed bundles instead of assuming a runner's Xcode version or default.
XCODE_APP=$(python3 - <<'PY'
import pathlib
import plistlib
import re
import sys

candidates = []
for app in pathlib.Path('/Applications').glob('Xcode*.app'):
    if re.search(r'beta|preview|(?:^|[ _.-])rc(?:[ _.-]|\d|$)', app.resolve().name, re.I):
        continue
    try:
        with (app / 'Contents/version.plist').open('rb') as handle:
            info = plistlib.load(handle)
        version = info.get('CFBundleShortVersionString', '')
        if not re.fullmatch(r'\d+(?:\.\d+)*', version):
            continue
        candidates.append((tuple(map(int, version.split('.'))), str(app)))
    except (OSError, plistlib.InvalidFileException):
        continue
if not candidates:
    sys.exit('No stable Xcode installation was found in /Applications.')
print(max(candidates)[1])
PY
)
sudo xcode-select --switch "$XCODE_APP/Contents/Developer"
xcodebuild -version
