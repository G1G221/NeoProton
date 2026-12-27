#!/bin/zsh
# Builds NeoHUD.app (RivaTuner-style overlay). Default: into ~/Applications, signed ad hoc for this Mac.
# For the NeoProton disk image: APP=<path>/NeoHUD.app NEO_SIGN_ID="Developer ID Application: ..." zsh build.sh
set -e
cd "${0:A:h}"
APP="${APP:-$HOME/Applications/NeoHUD.app}"
ID="${NEO_SIGN_ID:--}"
B=build; mkdir -p $B
clang -O2 -c src/sensors.c -o $B/sensors.o
swiftc -O -import-objc-header src/sensors.h src/main.swift $B/sensors.o \
  -lIOReport -framework IOKit -framework AppKit -framework Carbon -o $B/NeoHUD
# An app that is already there is kept as .bak, never deleted
[ -e "$APP" ] && { rm -rf "$APP.bak"; mv "$APP" "$APP.bak"; }
mkdir -p "$APP/Contents/MacOS"
cp $B/NeoHUD "$APP/Contents/MacOS/NeoHUD"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.neoproton.neohud</string>
<key>CFBundleName</key><string>NeoHUD</string>
<key>CFBundleExecutable</key><string>NeoHUD</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PL
if [[ $ID == - ]]; then codesign --force -s - "$APP"
else codesign --force -s "$ID" --timestamp -o runtime "$APP"; fi
echo "built $APP"
