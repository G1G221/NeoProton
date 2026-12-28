#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# The rules of the "Support NeoProton" request (see Sources/NeoProton/Support.swift), checked in a pretend home.
set -u
here=$(cd "$(dirname "$0")" && pwd); cd "$here/.."
swift build -c release -Xswiftc -DNEOTEST --build-path .build-test 2>&1 | grep -E 'error' ; B=.build-test/release/NeoProton
T=$(mktemp -d); export NEOPROTON_ROOT=$T NEOPROTON_SUPPORT_PAGE=https://example.com/x NEOPROTON_SUPPORT_AUTHOR=Test; fail=0
N="$T/Library/Application Support/NeoProton"; U="$T/Library/Application Support/NeoProton Updates"; mkdir -p "$N/conf" "$U"; : > "$T/log"
s() { "$B" support "$@" | tr ' ' '\n' | grep "^${want_key:-ask}=" ; }
is() { local got; got=$(s "${@:3}"); [ "$got" = "$2" ] && echo "ok    $1" || { echo "FAIL  $1: $got, wanted $2"; fail=1; }; }
game() { "$B" report 4500 game.exe "$1" "$2" neoproton-11 dxvk "$T/log" 0 >/dev/null; }   # <exit code> <seconds>
is "nothing before any game" ask=no
game 0 600; game 0 600; is "two good sessions are not enough" ask=no
game 0 600; is "three good sessions: ask" ask=yes
game 1 600; is "never after a crash" ask=no
game 0 600; game 0 600; game 0 5; is "a game that closed at once counts as a problem" ask=no
game 0 600; game 0 600; game 0 600; "$B" problem install "it failed" ; is "never after a failed installation" ask=no
game 0 600; game 0 600; game 0 600; is "asks again after three more good sessions" ask=yes
is "once shown, quiet" ask=no asked
"$B" support days-later 29 >/dev/null; is "still quiet after 29 days" ask=no
"$B" support days-later 2 >/dev/null; is "asks again after 30 days" ask=yes
is "Don't show again is for good" ask=no never
"$B" support days-later 400 >/dev/null; for i in 1 2 3 4; do game 0 600; done; is "also a year later" ask=no
want_key=goal; is "no goal before the first update check" goal=none
echo '{"version":"1","support":{"goal":"Apple signing","target":99,"raised":12,"supporters":["Ann","Bo\nb"]}}' > "$U/support.json"; is "goal read from the update file" "goal=Apple"
echo '{"version":"1","support":{"goal":"x","target":0,"raised":-5}}' > "$U/support.json"; is "nonsense numbers are not shown" goal=none
echo '{"version":"1"}' > "$U/support.json"; is "an update file without a goal is fine" goal=none
want_key=enabled; NEOPROTON_SUPPORT_PAGE=http://example.com is "only an https page" enabled=false
[ -z "$(find "$T" -newer "$T/log" -type f ! -path '*/conf/support.json' ! -path '*/reports/*' ! -name support.json | head -1)" ] && echo "ok    writes only its own small file" || { echo "FAIL  other files written"; fail=1; }
rm -rf "$T"; [ $fail = 0 ] && echo "support test: all ok" || exit 1
