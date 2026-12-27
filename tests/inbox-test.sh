#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Problem reports from the app to a local copy of the inbox and into the weekly list. Needs node and wrangler in PATH.
here=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d "${TMPDIR:-/tmp}/npin.XXXXXX"); B=$here/.build/release/NeoProton; port=8799; fail=0; U=http://localhost:$port
export WRANGLER_SEND_METRICS=false CI=1 NEOPROTON_ROOT=$T/home
trap 'kill $W 2>/dev/null; rm -rf "$T"' EXIT
ok() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: $2, wanted $3"; fail=1; fi; }
mkdir -p "$T/s" "$T/home"; cp "$here"/server/{worker.mjs,weekly.mjs,schema.sql,wrangler.toml} "$T/s/"; cd "$T/s"
wrangler d1 execute neoproton-reports --local --file schema.sql >/dev/null 2>&1 || { echo "no wrangler"; exit 1; }
wrangler dev --local --port $port --test-scheduled > "$T/dev.log" 2>&1 & W=$!
for i in $(seq 60); do curl -s -o /dev/null $U && break; sleep 0.5; done
N="$T/home/Library/Application Support/NeoProton"; R="$N/reports"; mkdir -p "$N/conf"; echo "$U" > "$N/conf/report-server"
printf 'start\nwine: Unhandled page fault at 0x123456 /Users/someone/x 76561198000000001 access_token=tokA1\n' > "$T/a.log"; printf 'quiet\n' > "$T/b.log"
$B reports no >/dev/null; $B report 4000 'S:\g\hl2.exe' 5 40 neoproton-11 dxvk "$T/a.log" 0
$B reports yes >/dev/null; ok "written while the answer was no: never sent" "$($B send-reports)" "sent 0"
$B report 4000 'S:\g\hl2.exe' 5 40 neoproton-11 dxvk "$T/a.log" 0; sleep 0.01; $B report 4000 'S:\g\hl2.exe' 5 41 neoproton-11 dxvk "$T/a.log" 0
$B report 202970 'S:\g\игра [x].exe' 0 6 neoproton-11 dxmt "$T/b.log" 0; $B report 1 a.exe 0 600 r g "$T/b.log" 0; $B problem update "Download failed: x"
ok "four reports wait" "$(ls "$R" | grep -c ^report-)" 4
ok "all four accepted" "$($B send-reports)" "sent 4"
ok "none sent twice" "$($B send-reports)" "sent 0"
post() { curl -s -o /dev/null -w '%{http_code}' -H 'content-type: application/json' --data-binary "$1" $U; }
f="$R/$(ls "$R" | grep ^sent- | head -1)"
ok "no content type" "$(curl -s -o /dev/null -w '%{http_code}' -H 'content-type: text/plain' --data-binary @"$f" $U)" 400
ok "not a report" "$(post '{"a":1}')" 400
ok "link in a field" "$(post "$(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); d['exe']='[x](https://e.test)'; print(json.dumps(d))" "$f")")" 400
ok "too large" "$(head -c 70000 /dev/zero | tr '\0' a | curl -s -o /dev/null -w '%{http_code}' -H 'content-type: application/json' --data-binary @- $U)" 413
ok "reading is not possible" "$(curl -s -o /dev/null -w '%{http_code}' $U)" 405
codes=$(for i in $(seq 14); do post x; echo; done | sort | uniq -c | tr -s ' \n' ' '); case "$codes" in *429*) echo "ok    rate limit ($codes)" ;; *) echo "FAIL  no rate limit: $codes"; fail=1 ;; esac
curl -s -o /dev/null "$U/__scheduled?cron=17+3+*+*+*"
WRANGLER=wrangler node weekly.mjs --local > "$T/w.md" 2>/dev/null; cat "$T/w.md" | tail -5
ok "three problems in the weekly list" "$(grep -c '^| [0-9]' "$T/w.md")" 3
ok "same crash counted twice" "$(grep -c '^| 2 | `crash`' "$T/w.md")" 1
grep -q 'tokA1\|someone\|7656119' weekly/*.json && { echo "FAIL  private data in the list"; fail=1; } || echo "ok    no private data in the list"
exit $fail
