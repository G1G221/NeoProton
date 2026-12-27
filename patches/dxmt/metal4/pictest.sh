#!/bin/bash
# pictest.sh <32|64> <variant> [ENV=...]: runs the picture test with one DXMT build.
D=$(cd "$(dirname "$0")"; pwd); N=$D/../../neogamectl; T=/private/tmp/neotest; mkdir -p $T/$2-$1; cp $D/pictest$1.exe $T/neotest.exe; R=$T/$2-$1/r.txt; rm -f $R
P="$HOME/Library/Application Support/NeoGameRunner/profiles/1925309124.json"; V=\"$2\"; [ "$2" = stock ] && V=""
E=""; for e in "${@:3}"; do E="$E${E:+,}\"${e%%=*}\":\"${e#*=}\""; done
echo "{\"backend\":\"dxmt\",\"variants\":[$V],\"env\":{$E}}" > "$P"
python3 -u $N run $T/neotest.exe "Z:$R" > $T/log 2>&1 & J=$!
for i in $(seq 1 100); do sleep 1; grep -qE '^(done|CRASH)' $R 2>/dev/null && break; kill -0 $J 2>/dev/null || break; done
sleep 1; pkill -TERM -f "run waitforexitandrun $T/neotest.exe"; wait $J 2>/dev/null; echo "== $2 $1 ${*:3}"; cat $R 2>/dev/null || tail -5 $T/log
grep -ahiE 'Metal 4|assert|abort|Exception|validation' "$HOME/Library/Application Support/notproton/launchers/1925309124/notproton-wine.log" | cut -c1-260 | head -8
