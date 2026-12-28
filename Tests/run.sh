#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h:h}"
OUTPUT="$(mktemp -d "${TMPDIR:-/tmp}/display-pilot-tests.XXXXXX")"
trap 'rm -rf "$OUTPUT"' EXIT
mkdir -p "$ROOT/.module-cache"
xcrun clang -fobjc-arc -target "$(uname -m)-apple-macosx13.0" \
  -c "$ROOT/NativeDisplayRotation.m" -o "$OUTPUT/NativeDisplayRotation.o"
# Use the release language declarations for the test executables.
APP="$OUTPUT/DisplayPilotTests.app/Contents"
mkdir -p "$APP/MacOS"
cp "$ROOT/Info.plist" "$APP/Info.plist"
plutil -replace CFBundleIdentifier -string local.displaypilot.tests "$APP/Info.plist"
for test in "$ROOT"/Tests/*Tests.swift; do
  name="${test:t:r}"
  xcrun swiftc -D TESTING -target "$(uname -m)-apple-macosx13.0" \
    -module-cache-path "$ROOT/.module-cache" \
    -framework AppKit -framework CoreGraphics -framework ServiceManagement \
    "$OUTPUT/NativeDisplayRotation.o" "$ROOT/NativeDisplayRotation.swift" \
    "$ROOT/DisplayCore.swift" "$ROOT/BetterDisplayBridge.swift" \
    "$ROOT/PresetApplication.swift" "$ROOT/DisplayPilot.swift" "$test" -o "$APP/MacOS/DisplayPilot"
  EXPECTED_TITLE="编辑显示器预设" "$APP/MacOS/DisplayPilot" -AppleLanguages '(zh-Hans)'
  if [[ "$name" == InterfaceTests ]]; then
    EXPECTED_TITLE="Edit Display Presets" "$APP/MacOS/DisplayPilot" -AppleLanguages '(en-US)'
    EXPECTED_TITLE="Edit Display Presets" "$APP/MacOS/DisplayPilot" -AppleLanguages '(fr-FR)'
  fi
done
