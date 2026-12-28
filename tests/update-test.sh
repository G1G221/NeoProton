#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Self-update test with two tiny signed apps, a local web server and a pretend home folder. Needs NEO_SIGN_ID.
set -u
here=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d "${TMPDIR:-/tmp}/npup.XXXXXX"); bin=$here/.build-test/release/NeoProton; port=8797; fail=0
trap 'kill $web $game 2>/dev/null; rm -rf "$T"' EXIT; game=""
export NEOPROTON_ROOT=$T/home NEOPROTON_STEAM_APP=$T/Steam.app NEOPROTON_UPDATE_URL=http://localhost:$port
S="$T/home/Library/Application Support"; N="$S/NeoProton"; app=$T/home/Applications/NeoProton.app
make() {   # <folder> <build> <text> <identity>
  local a=$1/NeoProton.app p; p=$a/Contents/Resources/payload
  mkdir -p "$a/Contents/MacOS" "$p"/NeoWine/runners/neoproton-11/bin "$p"/NeoProton/{bin,conf,steam,dll} "$p"/tools/neoproton
  cp "$bin" "$a/Contents/MacOS/NeoProton"; cp "$bin" "$p/NeoProton/bin/neoproton"; echo m > "$p/neoproton.dylib"
  echo "$3" > "$p/NeoProton/dll/d3d9.dll"; echo "$3" > "$p/NeoProton/conf/graphics"; echo t > "$p/NeoProton/steam/tools"; echo "$3" > "$p/tools/neoproton/run"; chmod +x "$p/tools/neoproton/run"
  head -c 3000000 /dev/urandom > "$T/same" 2>/dev/null; [ -f "$T/big" ] || mv "$T/same" "$T/big"; cp "$T/big" "$p/NeoWine/runners/neoproton-11/bin/big"
  [ "$2" = 100 ] && echo x > "$p/NeoProton/dll/old.dll" || { echo y > "$p/NeoProton/dll/new.dll"; ln -s new.dll "$p/NeoProton/dll/link.dll"; }
  (cd "$a" && find . -type f -perm +111 | sed 's|^\./||' | LC_ALL=C sort > Contents/Resources/modes.txt)
  plutil -create xml1 "$a/Contents/Info.plist"
  for kv in CFBundleIdentifier=com.neoproton.app CFBundleExecutable=NeoProton CFBundlePackageType=APPL CFBundleShortVersionString=0.$2 CFBundleVersion=$2 LSMinimumSystemVersion=15.0; do plutil -insert "${kv%%=*}" -string "${kv#*=}" "$a/Contents/Info.plist"; done
  codesign -f -s "$4" -o runtime "$p/NeoProton/bin/neoproton" 2>/dev/null; codesign -f -s "$4" -o runtime "$a" 2>/dev/null || { echo "cannot sign"; exit 1; }
}
dmg() { hdiutil create -quiet -volname NP -srcfolder "$1/NeoProton.app" -fs APFS -format ULFO -ov "$2"; }
reset() {
  rm -rf "$T/home"; mkdir -p "$T/home/Applications"; cp -Rc "$T/a/NeoProton.app" "$app"
  NEOPROTON_UPDATE_URL= "$app/Contents/MacOS/NeoProton" install --runtime-only >/dev/null 2>&1
  echo mine > "$N/conf/defaults"; mkdir -p "$N/steam/backup"; echo mine > "$N/steam/backup/Info.plist"; cp "$T/up/good/"* "$T/web/"
}
up() { "$N/bin/neoproton" update "$@" 2>/dev/null; }
state() { echo "$(cat "$N/build" 2>/dev/null)/$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")/$(cat "$N/dll/d3d9.dll")"; }
want() { local got; got=$(state); if [ "$got" = "$2" ]; then echo "ok    $1"; else echo "FAIL  $1: $got, wanted $2"; fail=1; fi; }
(cd "$here" && swift build -c release --build-path .build-test -Xswiftc -DNEOTEST 2>&1 | tail -1) || exit 1
mkdir -p "$T/web" "$T/up/good" "$T/Steam.app"
make "$T/a" 100 old "$NEO_SIGN_ID"; make "$T/b" 200 new "$NEO_SIGN_ID"; make "$T/evil" 200 evil -
dmg "$T/b" "$T/up/good/NeoProton.dmg"; mkdir "$T/up/evil"; dmg "$T/evil" "$T/up/evil/NeoProton.dmg"
python3 "$here/make-update.py" "$T/b/NeoProton.app" "$T/up/good/NeoProton.dmg" "$T/up/good" "$T/a/NeoProton.app" || exit 1
python3 "$here/make-update.py" "$T/evil/NeoProton.app" "$T/up/evil/NeoProton.dmg" "$T/up/evil" "$T/a/NeoProton.app" >/dev/null || exit 1
(cd "$T/web" && exec python3 -m http.server $port --bind 127.0.0.1 > "$T/web.log" 2>&1) & web=$!
sleep 1

reset; up >/dev/null; want "small patch" 200/200/new
[ "$(cat "$N/conf/defaults" "$N/steam/backup/Info.plist" | tr -d '\n')" = minemine ] && echo "ok    own settings kept" || { echo "FAIL  settings lost"; fail=1; }
[ ! -e "$N/dll/old.dll" ] && [ -L "$N/dll/link.dll" ] && echo "ok    old files gone, links right" || { echo "FAIL  files"; fail=1; }
grep -q 'NeoProton.dmg' "$T/web.log" && { echo "FAIL  the whole DMG was downloaded"; fail=1; }
codesign --verify --strict --deep "$app" && [ ! -e "$S/NeoProton Updates/NeoProton.app" ] && echo "ok    app replaced and valid" || { echo "FAIL  app"; fail=1; }
up >/dev/null; want "second check changes nothing" 200/200/new
reset; echo broken >> "$(ls "$T"/web/*.tar.xz)"; up >/dev/null; want "damaged patch: whole DMG instead" 200/200/new
reset; rm "$T"/web/*.tar.xz; echo broken >> "$T/web/NeoProton.dmg"; up >/dev/null; want "damaged DMG refused" 100/100/old
reset; cp "$T/up/evil/"* "$T/web/"; up >/dev/null; want "app signed by someone else refused" 100/100/old
reset; up > /dev/null & u=$!; wait $u; want "again after a refused one" 200/200/new
reset; bash -c "exec -a '$S/NeoWine/runners/neoproton-11/bin/wineserver' sleep 60" & game=$!; sleep 0.3
up >/dev/null; want "game running: downloaded, not installed" 100/100/old
kill $game; wait $game 2>/dev/null; up --auto >/dev/null; want "installed after the game" 200/200/new
reset; NEOPROTON_UPDATE_URL=http://localhost:1 up > "$T/o"; want "no internet" 100/100/old; grep -q "could not be reached" "$T/o" && echo "ok    says so in plain words" || fail=1
reset; python3 -I -c "import json,sys; f=sys.argv[1]; m=json.load(open(f)); m['support']=dict(goal='Test goal',target=99,raised=7,supporters=['Ann']); json.dump(m,open(f,'w'))" "$T/web/update.json"; up >/dev/null; NEOPROTON_UPDATE_URL=http://localhost:1 up >/dev/null; grep -q '"raised":7' "$S/NeoProton Updates/support.json" 2>/dev/null && echo "ok    donation goal comes with the update check and is kept offline" || { echo "FAIL  goal"; fail=1; }
reset; rm "$T/web/update.json"; up >/dev/null; want "no release yet" 100/100/old
reset; mkdir -p "$S/NeoProton Updates"; echo '{"automatic":"no"}' > "$S/NeoProton Updates/state.json"
up --auto >/dev/null; want "automatic updates turned off" 100/100/old
reset; up >/dev/null; sed -i '' 's/"200"/"150"/' "$T/web/update.json"; up >/dev/null; want "older build ignored" 200/200/new

# what a signature does not cover: file modes. A repacked DMG with everything world-writable and the tool not executable
reset; rm "$T"/web/*; cp -R "$T/b/NeoProton.app" "$T/loose.app"; chmod -R 777 "$T/loose.app"; chmod -x "$T/loose.app/Contents/Resources/payload/tools/neoproton/run"
mkdir "$T/l"; mv "$T/loose.app" "$T/l/NeoProton.app"; dmg "$T/l" "$T/web/NeoProton.dmg"; python3 "$here/make-update.py" "$T/b/NeoProton.app" "$T/web/NeoProton.dmg" "$T/web" >/dev/null
up >/dev/null; want "repacked DMG with wrong file modes" 200/200/new
[ -x "$S/Steam/compatibilitytools.d/neoproton/run" ] && [ -z "$(find "$app" "$N" -perm +022 ! -type l | head -1)" ] && echo "ok    modes set from the signed list" || { echo "FAIL  modes"; fail=1; }
# a patch whose "files" is a link to the whole disk must not be followed
reset; mkdir "$T/trap"; : > "$T/trap/removed.txt"; ln -s / "$T/trap/files"; pn=$(basename "$T"/web/*.tar.xz); tar -cJf "$T/web/$pn" -C "$T/trap" removed.txt files
python3 - "$T/web" "$pn" <<'PY'
import json,hashlib,os,sys
d,n=sys.argv[1:]; m=json.load(open(d+'/update.json')); b=open(d+'/'+n,'rb').read()
m['patches'][0].update(size=len(b),sha256=hashlib.sha256(b).hexdigest()); json.dump(m,open(d+'/update.json','w'))
PY
up >/dev/null; want "patch with a link to the disk: refused, DMG instead" 200/200/new
[ -z "$(ls "$S/NeoProton Updates" | grep work)" ] && echo "ok    nothing left behind" || { echo "FAIL  leftovers"; fail=1; }
# a new app dragged into Applications over a runtime from before this feature
reset; rm "$N/build" "$T"/web/*; rm -rf "$app"; cp -Rc "$T/b/NeoProton.app" "$app"; up --auto >/dev/null; want "new app over an old runtime" 200/200/new
# a game that is still starting (no Wine yet)
reset; mkdir -p "$S/NeoProton Updates/starting"; bash -c "exec -a neoproton-run sleep 60" & game=$!; sleep 0.3; : > "$S/NeoProton Updates/starting/$game"
up >/dev/null; want "game starting: not installed" 100/100/old
kill $game; wait $game 2>/dev/null; up --auto >/dev/null; want "installed once it is gone" 200/200/new
# an older app never goes over a newer runtime
"$T/a/NeoProton.app/Contents/MacOS/NeoProton" install --runtime-only >/dev/null 2>&1; want "older app refused" 200/200/new
exit $fail
