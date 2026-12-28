#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Every new version must pass this before it goes out. Tests build/NeoProton.app in a pretend home folder:
# the installed NeoProton, the games' own Windows folders and Steam's files are not touched.
#   tests/release-test.sh sound            sound output in both Wine versions (about 1 minute)
#   tests/release-test.sh cpu              x87 math leaves the other CPU registers alone (a FEX fault, seconds)
#   tests/release-test.sh graphics         a tiny game for every graphics system, DirectX 7 to 12, OpenGL, Vulkan (about 1 minute)
#   tests/release-test.sh game <appid>     one installed game: opens a window, draws a picture, does not crash (about 1 minute)
# Games need Steam to be running. Pictures and logs: $NEO_TEST_DIR (default /tmp/neoproton-test)
set -u
here=$(cd "$(dirname "$0")" && pwd); app=${NEO_TEST_APP:-$here/../build/NeoProton.app}
T=${NEO_TEST_DIR:-/tmp/neoproton-test}; ST="$HOME/Library/Application Support/Steam"; H="$T/home/Library/Application Support"
mkdir -p "$T/home/Library/Application Support/Steam"; fail() { echo "FAIL: $*"; exit 1; }
if [ "$(cat "$T/version" 2>/dev/null)" != "$(stat -f %m "$app/Contents/Info.plist")" ]; then
  rm -rf "$T/home" "$T/tpl" "$T/data" "$T/Steam.app"; mkdir -p "$H/Steam"; cp -cR /Applications/Steam.app "$T/Steam.app"
  NEOPROTON_ROOT="$T/home" NEOPROTON_STEAM_APP="$T/Steam.app" "$app/Contents/MacOS/NeoProton" install > "$T/install.log" 2>&1 || { tail -5 "$T/install.log"; fail install; }
  stat -f %m "$app/Contents/Info.plist" > "$T/version"
fi
RUN="$H/NeoWine/runners"; wine() { "$1/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine" "${@:2}"; }
template() {   # <runner name>
  [ -f "$T/tpl/$1/system.reg" ] && return; mkdir -p "$T/tpl"
  WINEPREFIX="$T/tpl/$1" WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml=" wine "$RUN/$1" wineboot -i >/dev/null 2>&1; WINEPREFIX="$T/tpl/$1" "$RUN/$1/bin/wineserver" -w
}
case "${1:-}" in
sound)
  for a in i686 x86_64; do "${CC_DIR:-$HOME/.local/opt/llvm-mingw/bin}/$a-w64-mingw32-clang" -O1 -o "$T/xaudio-$a.exe" "$here/xaudio.c" -lole32 || fail compile; done
  for r in neoproton-11 neoproton-vac; do template $r
    for a in i686 x86_64; do for s in 0 1; do
      WINEPREFIX="$T/tpl/$r" WINEDEBUG=-all NEO_XAUDIO_STEREO=$s wine "$RUN/$r" "$T/xaudio-$a.exe" > "$T/sound.log" 2>/dev/null || { cat "$T/sound.log"; fail "sound, $r $a, stereo option $s"; }
    done; done; WINEPREFIX="$T/tpl/$r" "$RUN/$r/bin/wineserver" -k; echo "sound ok: $r"
  done ;;
cpu)
  "${CC_DIR:-$HOME/.local/opt/llvm-mingw/bin}/x86_64-w64-mingw32-clang" -O1 -o "$T/x87.exe" "$here/x87.c" || fail compile
  for r in neoproton-11 neoproton-vac; do template $r
    WINEPREFIX="$T/tpl/$r" WINEDEBUG=-all wine "$RUN/$r" "$T/x87.exe" > "$T/cpu.log" 2>/dev/null || { grep -v ' ok' "$T/cpu.log"; fail "x87 math, $r"; }
    WINEPREFIX="$T/tpl/$r" "$RUN/$r/bin/wineserver" -k; echo "cpu ok: $r"
  done ;;
graphics)
  r=neoproton-11; template $r; G="$T/lib/steamapps/common/gfx"; mkdir -p "$G"; rm -f "$G"/*; B="${CC_DIR:-$HOME/.local/opt/llvm-mingw/bin}"
  cc() { a=$1; n=$2; shift 2; "$B/$a-w64-mingw32-clang" -w -O1 -o "$G/$n-$a.exe" "$here/gfx.c" "$@" -lgdi32 -luser32 || fail "compile $n $a"; }
  for a in i686 x86_64; do cc $a d3d9 -DAPI=9 -ld3d9; cc $a d3d10 -DAPI=10 -ld3d10; cc $a d3d11 -DAPI=11 -ld3d11; cc $a opengl -DAPI=1 -lopengl32; cc $a vulkan -DAPI=2; done
  cc i686 ddraw -DAPI=7 -lddraw -ldxguid; cc i686 d3d8 -DAPI=8 -ld3d8
  cc x86_64 d3d12 -DAPI=12 -ld3d12 -ldxgi -ld3dcompiler; cc x86_64 d3d11and12 -DAPI=12 -DBOTH -ld3d11 -ld3d12 -ldxgi -ld3dcompiler
  lane() {   # each lane has its own Windows folder, so three can run side by side
    P="$T/data/gfx-$1"; shift; mkdir -p "$P/neowine"; [ -d "$P/neowine/pfx" ] || cp -cR "$T/tpl/$r" "$P/neowine/pfx"; cd "$G" || exit 1
    for n in "$@"; do
      env SteamAppId=0 SteamGameId=999001 STEAM_COMPAT_DATA_PATH="$P" STEAM_COMPAT_INSTALL_PATH="$G" STEAM_COMPAT_LIBRARY_PATHS="$T/lib/steamapps" STEAM_COMPAT_CLIENT_INSTALL_PATH="$ST" \
        NEOPROTON_HOME="$H/NeoProton" NEOWINE_RUNNER="$RUN/$r" NEOPROTON_LOG="$T/gfx-$n.log" NEO_VAC=0 /bin/sh "$H/Steam/compatibilitytools.d/neoproton/run" waitforexitandrun "$G/$n.exe" >/dev/null 2>&1 & p=$!
      i=0; while kill -0 $p 2>/dev/null && [ $i -lt 60 ]; do sleep 0.5; i=$((i+1)); done
      kill -0 $p 2>/dev/null && WINEPREFIX="$P/neowine/pfx" "$RUN/$r/bin/wineserver" -k; wait $p 2>/dev/null
      printf '%-20s %s\n' "$n" "$(tail -1 "$G/$n.exe.txt" 2>/dev/null | tr -d '\r')"
    done
  }
  lane a ddraw-i686 d3d8-i686 d3d9-i686 d3d10-i686 d3d11-i686 > "$T/a.out" & lane b d3d9-x86_64 d3d10-x86_64 d3d11-x86_64 d3d12-x86_64 d3d11and12-x86_64 > "$T/b.out" &
  lane c opengl-x86_64 vulkan-x86_64 opengl-i686 vulkan-i686 > "$T/c.out" & wait
  cat "$T"/[abc].out; [ "$(cat "$T"/[abc].out | grep -c PASS)" = 14 ] || fail graphics; echo "graphics ok" ;;
game)
  id=$2; r=neoproton-11; args=(); t=35
  case $id in
    202970) d="Call of Duty Black Ops II"; x=t6sp.exe; m=t6sp.exe ;;
    4000) d=GarrysMod; x=gmod.exe; m=gmod_win64.exe; args=(-steam); t=42 ;;
    4500) d="STALKER Shadow of Chernobyl"; x=bin/XR_3DA.exe; m=XR_3DA.exe; t=28 ;;
    *) fail "no test for game $id yet" ;;
  esac
  G="$ST/steamapps/common/$d"; [ -f "$G/$x" ] || fail "$d is not installed"; pgrep -x steam_osx >/dev/null || fail "Steam is not running"
  pgrep -f "^S:.*$m" >/dev/null && fail "$d is already running"
  template $r; P="$T/data/$id"; mkdir -p "$P/neowine"; [ -d "$P/neowine/pfx" ] || cp -cR "$T/tpl/$r" "$P/neowine/pfx"
  touch "$T/start"; cd "$G" || fail folder
  env SteamAppId=$id SteamGameId=$id STEAM_COMPAT_APP_ID=$id STEAM_COMPAT_DATA_PATH="$P" STEAM_COMPAT_INSTALL_PATH="$G" STEAM_COMPAT_LIBRARY_PATHS="$ST/steamapps" \
    STEAM_COMPAT_CLIENT_INSTALL_PATH="$ST" NEOPROTON_HOME="$H/NeoProton" NEOWINE_RUNNER="$RUN/$r" NEOPROTON_LOG="$T/$id.log" NEO_VAC=0 \
    /bin/sh "$H/Steam/compatibilitytools.d/neoproton/run" waitforexitandrun "$G/$x" ${args[@]+"${args[@]}"} >/dev/null 2>&1 &
  sp=$!; sleep $t; [ -x "$T/windows" ] || swiftc -O "$here/windows.swift" -o "$T/windows"
  w=""; for p in $(pgrep -f "^S:.*$m"); do w=$("$T/windows" $p); [ -n "$w" ] && break; done
  n=$(printf '%s\n' "$w" | grep -c .); id0=$(printf '%s\n' "$w" | awk '{print $1; exit}'); rm -f "$T/$id.png"
  # the window with the most picture in it; a slow start (Mac in use) gets two more looks
  for look in 1 2 3; do
    for wid in $(printf '%s\n' "$w" | awk '{print $1}'); do
      screencapture -x -o -l"$wid" "$T/$id.try.png" 2>/dev/null || continue
      [ "$(stat -f %z "$T/$id.try.png" 2>/dev/null || echo 0)" -gt "$(stat -f %z "$T/$id.png" 2>/dev/null || echo 0)" ] && mv "$T/$id.try.png" "$T/$id.png"
    done
    [ "$(stat -f %z "$T/$id.png" 2>/dev/null || echo 0)" -gt 60000 ] && break; sleep 12
    w=""; for p in $(pgrep -f "^S:.*$m"); do w=$("$T/windows" $p); [ -n "$w" ] && break; done
  done; rm -f "$T/$id.try.png"
  # Stop in Steam: its module sends the script SIGTERM, and the script must end the game
  kill -TERM $sp 2>/dev/null; for i in 1 2 3 4 5 6 7 8; do pgrep -f "^S:.*$m" >/dev/null || break; sleep 1; done
  left=$(pgrep -f "^S:.*$m" | wc -l | tr -d ' '); WINEPREFIX="$P/neowine/pfx" "$RUN/$r/bin/wineserver" -k 2>/dev/null
  [ "$left" = 0 ] || fail "$d: still running after Stop"
  [ -n "$id0" ] || fail "$d: no window after $t s"
  dump=$(find "$G" -newer "$T/start" \( -name '*.dmp' -o -name '*.mdmp' \) | head -1); [ -z "$dump" ] || fail "$d: crash file $dump"
  s=$(stat -f %z "$T/$id.png" 2>/dev/null || echo 0); [ "$s" -gt 60000 ] || fail "$d: the picture is black or empty ($s bytes, $n windows)"
  echo "game ok: $d ($s bytes, $T/$id.png)" ;;
*) sed -n '2,10p' "$0"; exit 2 ;;
esac
