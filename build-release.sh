#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds build/NeoProton.app and build/NeoProton.dmg for everyone: NeoProton 11 with DXVK, DXMT and KosmicKrisp.
# Large folders are APFS clones of the copies installed on this Mac.
#   NEO_SIGN_ID   "Developer ID Application: ..." for a release; without it the build is ad hoc (test only)
#   WINE_APP      a wine.app signed for every Mac (Developer ID + provisioning profile)
#   DXVK_BUILD    folder prefix of the DXVK builds WITHOUT the unlicensed async patch
set -euo pipefail
here=${0:A:h}; cd "$here"
AS="$HOME/Library/Application Support"
SRC="${NEO_SRC:-$AS}"      # where the large folders are copied from (a backup has the same NeoProton and NeoWine folders)
RUNNER=neoproton-11
MOD="${MOD:-/Applications/Steam.app/Contents/MacOS/neoproton.dylib}"
ID="${NEO_SIGN_ID:--}"
DXVK_BUILD="${DXVK_BUILD:-$HOME/src/dxvk-build}"
STRIP="$HOME/.local/opt/llvm-mingw/bin/llvm-strip"
VERSION=$(sed -n 's/.*appVersion = "\(.*\)".*/\1/p' Sources/NeoProton/Reports.swift)
die() { print -r -- "$*"; exit 1; }
[ -d "${WINE_APP:-}" ] || die "WINE_APP is not set: the loader installed here only runs on this Mac"
for f in $DXVK_BUILD-{i686,arm64ec}/src/d3d9/d3d9.dll; do
  [ -f "$f" ] || die "missing $f"
  if LC_ALL=C grep -aqi 'enableAsync\|DXVK_ASYNC' "$f"; then die "$f contains the unlicensed async patch"; fi
done

swift build -c release || die "the app does not compile"
app=build/NeoProton.app; P=$app/Contents/Resources/payload
mkdir -p build; rm -rf "$app"; mkdir -p $app/Contents/MacOS $P/NeoWine/runners $P/NeoProton/{bin,conf,dll,steam/variants,conf/variants} $P/tools
cp .build/release/NeoProton $app/Contents/MacOS/NeoProton
cat > $app/Contents/Info.plist <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.neoproton.app</string>
<key>CFBundleName</key><string>NeoProton</string>
<key>CFBundleExecutable</key><string>NeoProton</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>GNU GPL v3</string>
<key>LSMinimumSystemVersion</key><string>27.3</string>
</dict></plist>
PL
cp LICENSE THIRD_PARTY.md $app/Contents/Resources/

# Steam module and runner
cp "$MOD" $P/neoproton.dylib
# neoproton-vac: Wine 11.23, the one Windows Steam (VAC games) runs on
cp -Rc "${RUNNER_SRC:-$SRC/NeoWine/runners/$RUNNER}" $P/NeoWine/runners/$RUNNER
cp -Rc "${VAC_RUNNER:-$SRC/NeoWine/runners/neoproton-vac}" $P/NeoWine/runners/neoproton-vac
for r in $P/NeoWine/runners/$RUNNER $P/NeoWine/runners/neoproton-vac; do
rm -rf "$r/include"; find "$r/lib/wine" -name '*.a' -delete
find "$r/lib/wine/aarch64-windows" "$r/lib/wine/i386-windows" -type f \( -name '*.dll' -o -name '*.exe' -o -name '*.sys' -o -name '*.drv' -o -name '*.ocx' -o -name '*.cpl' -o -name '*.acm' -o -name '*.ax' -o -name '*.ds' \) -print0 \
  | xargs -0 -n 60 -P 3 $STRIP --strip-debug 2>/dev/null || true
W=$r/lib/wine/aarch64-unix/wine.app
rm -rf "$W"; cp -Rc "$WINE_APP" "$W"
done

# Graphics: DXVK (clean build) for DX9, DXMT for DX10/11, KosmicKrisp for Vulkan, small helpers for older games
N="$SRC/NeoProton"; NL="$AS/NeoProton"      # NL: the path written inside the settings files
mkdir -p $P/NeoProton/dll/dxvk/i386-windows $P/NeoProton/dll/dxvk-a64ec/aarch64-windows $P/NeoProton/dll/neogame
cp $DXVK_BUILD-i686/src/d3d9/d3d9.dll $P/NeoProton/dll/dxvk/i386-windows/
cp $DXVK_BUILD-arm64ec/src/d3d9/d3d9.dll $P/NeoProton/dll/dxvk-a64ec/aarch64-windows/
$STRIP --strip-debug $P/NeoProton/dll/dxvk/i386-windows/d3d9.dll $P/NeoProton/dll/dxvk-a64ec/aarch64-windows/d3d9.dll
for d in dxmt metal4 audio-stereo; do cp -Rc "$N/dll/$d" $P/NeoProton/dll/; done
rm -rf $P/NeoProton/dll/metal4/dxvk; find $P/NeoProton/dll/metal4 -name d3d9.dll -delete   # old DXVK builds with the async patch
for d in neo-ddraw neo-d3d8; do cp -Rc "$N/dll/neogame/$d" $P/NeoProton/dll/neogame/; done
# DirectX 12: vkd3d-proton with DXVK's DXGI behind our bridge, so one program can use DirectX 11 (DXMT) and 12
V=$P/NeoProton/dll/vkd3d/x86_64-windows; mkdir -p $V; VK="$N/dll/neogame/NOTPROTON_NEO_VKD3D"
cp "$VK"/{d3d12,d3d12core}.dll $V/; cp "$VK/dxgi.dll" $V/dxgi_vk.dll
"${STRIP%llvm-strip}x86_64-w64-mingw32-clang" -shared -O2 -Wall -s -o $V/dxgi.dll dxgi-bridge/dxgi.c dxgi-bridge/dxgi.def -luuid
for d in fex vulkan; do cp -Rc "$N/$d" $P/NeoProton/; done
mkdir -p $P/NeoProton/legacy; cp legacy/graphics.sh payload-src/legacy/* $P/NeoProton/legacy/
mkdir -p $P/NeoProton/neovac; cp payload-src/neovac/{neovac,appdefaults.reg} $P/NeoProton/neovac/; chmod +x $P/NeoProton/neovac/neovac
cp "$N/conf/neogame.conf" $P/NeoProton/conf/
print NEO_LEGACY=1 > $P/NeoProton/conf/graphics
[ -n "${REPORT_SERVER:-}" ] && print -r -- "$REPORT_SERVER" > $P/NeoProton/conf/report-server
for t in conf steam; do
  for f in "$N/$t"/variants/*.conf(N); do
    src=$(sed -n 's/^src = //p' "$f" | head -1)
    [[ -n $src && -e "$P/NeoProton${src#$NL}" ]] && cp "$f" $P/NeoProton/$t/variants/
  done
done
for f in appinfo iconmaker ownlaunch plugins signatures; do cp -Rc "$N/steam/$f" $P/NeoProton/steam/; done
printf 'neoproton\t%s\tfex\tNeoProton 11\nneoproton-vac\tneoproton-vac\tfex\tNeoProton 11 VAC\n' $RUNNER > $P/NeoProton/steam/tools
cp .build/release/NeoProton $P/NeoProton/bin/neoproton
# NeoHUD travels inside NeoProton, so it is installed and updated with it
NEO_SIGN_ID=- APP="$PWD/$P/NeoProton/NeoHUD.app" zsh "${HUD_SRC:-$here/hud}/build.sh"

# The Steam tool, on NeoProton 11
cp -R payload-src/tools/{neoproton,neoproton-vac} $P/tools/
clang -O2 -mmacosx-version-min=14.0 payload-src/tools/neoproton/make-room.c -o $P/tools/neoproton/make-room
rm -f $P/tools/neoproton/make-room.c
sed -i '' "s|runners/neowine-11.23-3|runners/$RUNNER|" $P/tools/neoproton/run
chmod +x $P/tools/neoproton/{run,quiet-apps,make-room} $P/tools/neoproton-vac/run

find $P \( -name '*.bak' -o -name '*.bak-*' -o -name '*.pre-*' -o -name '*.orig' -o -name '*.adhoc' -o -name '.DS_Store' \) -prune -exec rm -rf {} +
# neogamectl entries whose files are not in the app
python3 - "$P/NeoProton" "$NL" <<'PY'
import sys,re,os
p,n=sys.argv[1:]; f=p+'/conf/neogame.conf'; t=open(f).read()
parts=re.split(r'(?m)^(?=\[)',t); out=[parts[0]]
for s in parts[1:]:
    st=re.search(r'(?m)^stage = (.*)$',s); va=re.search(r'(?m)^variants = (.*)$',s)
    ok=(not st or os.path.exists(st[1].replace(n,p))) and (not va or all(os.path.exists(f'{p}/conf/variants/{v}.conf') for v in va[1].split('+')))
    if ok: out.append(s)
open(f,'w').write(''.join(out))
PY
grep -rIl "$NL" $P/NeoProton $P/tools | while IFS= read -r f; do sed -i '' "s|$NL|@NEOHOME@|g" "$f"; done
bad=$(find $P \( -iname '*dgvoodoo*' -o -iname '*crossover*' -o -iname '*d3dmetal*' -o -iname 'NEO_DXVK64' \) -print); [ -z "$bad" ] || die "must not ship: $bad"
bad=$(find $P/NeoProton -type f \( -name '*.dll' -o -name '*.so' -o -name '*.dylib' \) -print0 | LC_ALL=C xargs -0 grep -laiE 'enableAsync|DXVK_ASYNC' || true); [ -z "$bad" ] || die "contains the unlicensed async patch: $bad"
bad=$(grep -rIl "$HOME" $P || true); [ -z "$bad" ] || die "still names $HOME: $bad"

# Sign everything inside, innermost first; the Wine loader keeps the signature it came with
OPT=(); [[ $ID == "Developer ID"* ]] && OPT=(--timestamp -o runtime)
n=0; kept=0; CACHE=${NEO_SIGN_CACHE:-$HOME/src/sign-cache}; mkdir -p "$CACHE"
find $P -type f ! -name '*.dll' ! -name '*.exe' ! -name '*.drv' ! -name '*.sys' -exec file -h {} + | grep 'Mach-O' | grep -v '(for architecture' | sed 's/: .*Mach-O/|Mach-O/' > build/macho.txt
while IFS='|' read -r f t; do
  [[ $f == */wine.app/* ]] && continue
  E=(); [[ $t == *executable* && $f == $P/NeoWine/runners/* ]] && E=(--entitlements signing/runner-tools.entitlements)
  # Apple's timestamp server sometimes refuses one request in a hundred: try again before giving up
  # A file that did not change keeps the signature it got last time. Signing it again would stamp a new time into
  # it, and every update would then carry all 290 programs instead of only what really changed.
  key=$CACHE/$( { shasum -a 256 < "$f"; echo "$ID|${OPT[*]-}|${E[*]-}"; } | shasum -a 256 | cut -c1-64)
  if [ -f "$key" ] && codesign --verify --strict "$key" 2>/dev/null; then
    mode=$(stat -f %Lp "$f"); cp -f "$key" "$f"; chmod "$mode" "$f"; kept=$((kept+1)); n=$((n+1)); continue
  fi
  ok=; for try in 1 2 3 4 5; do
    if err=$(codesign -f -s "$ID" $OPT $E "$f" 2>&1); then ok=1; break; fi
    sleep $((try * 2))
  done
  [ -n "$ok" ] || die "sign failed: $f: $err"; n=$((n+1))
  cp -f "$f" "$key.new" && mv -f "$key.new" "$key"
done < build/macho.txt
echo "signatures kept from earlier builds: $kept of $n"
find "$CACHE" -type f -atime +60 -delete 2>/dev/null || true
codesign -f -s "$ID" $OPT $P/NeoProton/NeoHUD.app
# The programs in the app, under the app's signature: an update takes its file modes from this list
(cd $app && find . -type f -perm +111 | sed 's|^\./||' | LC_ALL=C sort > Contents/Resources/modes.txt)
codesign -f -s "$ID" $OPT $app
codesign --verify --strict --deep $app || die "signature check failed"
print "signed $n files as ${ID}"; du -sh $app

dmg=build/NeoProton.dmg; stage=build/.dmg-stage
rm -rf "$stage"; mkdir "$stage"; cp -Rc $app "$stage/"
cp LICENSE "$stage/LICENSE.txt"; ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname NeoProton -srcfolder "$stage" -fs APFS -format ULFO -ov $dmg
rm -rf "$stage"; [ "$ID" = - ] || codesign -f -s "$ID" $OPT $dmg
du -sh $dmg; shasum -a 256 $dmg
