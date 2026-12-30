#!/bin/bash
# Opens each screen in the simulator and takes a picture. Uses made-up sales only.
set -uo pipefail
APP="$1"; OUT="$2"; mkdir -p "$OUT"
pick() { xcrun simctl list devices available | grep -E "$1" | head -1 | grep -oE '[0-9A-F-]{36}'; }
shoot() { # device name wait args...
  local dev="$1" name="$2" wait="$3"; shift 3
  xcrun simctl terminate "$dev" com.jzmx.lotticket >/dev/null 2>&1
  limit 60 xcrun simctl launch "$dev" com.jzmx.lotticket "$@" && sleep "$wait" && limit 60 xcrun simctl io "$dev" screenshot "$OUT/$name.png"
}
# Runs a command, but gives up after some seconds.
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
start() {
  for try in 1 2 3; do
    xcrun simctl boot "$1" 2>/dev/null
    limit 240 xcrun simctl bootstatus "$1" -b >/dev/null && limit 120 xcrun simctl install "$1" "$APP" && return
    echo "Simulator didn't start, try $try"; xcrun simctl shutdown "$1"; xcrun simctl erase "$1"
  done
}
PHONE=$(pick 'iPhone 1[67] Pro \('); PAD=$(pick 'iPad (Pro|Air) 11')
start "$PHONE"
[[ " $* " == *" pad"* ]] && start "$PAD"
# Pass names after the output folder to take only those.
shift 2; ONLY=" $* "
want() { [ "$ONLY" = "  " ] || [[ "$ONLY" == *" $1 "* ]]; }
for look in desk roll board; do
  want "$look-idle" && shoot "$PHONE" "$look-idle" 6 -LTLook $look
  want "$look-practice" && shoot "$PHONE" "$look-practice" 13 -LTLook $look -LTDemo practice
  want "$look-trouble" && shoot "$PHONE" "$look-trouble" 12 -LTLook $look -LTDemo trouble
  want "pad-$look" && shoot "$PAD" "pad-$look" 13 -LTLook $look -LTDemo practice
done
for s in start settings check sale; do want "sheet-$s" && shoot "$PHONE" "sheet-$s" 11 -LTLook desk -LTDemo $s; done
for s in history stats buyers show packing money badge; do want "$s" && shoot "$PHONE" "$s" 11 -LTLook desk -LTDemo $s; done
want stats-light && shoot "$PHONE" stats-light 11 -LTLook roll -LTDemo stats
want pad-packing && shoot "$PAD" pad-packing 13 -LTLook desk -LTDemo packing
exit 0
