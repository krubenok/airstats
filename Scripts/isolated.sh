#!/bin/bash
set -euo pipefail
scripts="$(cd "$(dirname "$0")"; pwd)"
APP="${1:?Provide the absolute path to the running test bundle}"
test -x "$APP/Contents/MacOS/AirStats"
test -n "${2:?Provide a fresh results directory}"
job=com.bjango.istatmenus.status
domain=gui/$(id -u)
plist="$HOME/Library/LaunchAgents/$job.plist"
startI() {
 if ! launchctl print "$domain/$job" >/dev/null 2>&1; then launchctl bootstrap "$domain" "$plist"; fi
 if ! pgrep -x 'iStat Menus Menubar' >/dev/null; then launchctl kickstart "$domain/$job"; fi
}
startA(){ if ! pgrep -x AirStats >/dev/null; then open "$APP"; fi; }
stopA(){
 local pid
 pid=$(pgrep -x AirStats)
 test "$(ps -p "$pid" -o comm=)" = "$APP/Contents/MacOS/AirStats"
 kill -TERM "$pid"
}
launchctl print "$domain/$job" >/dev/null
test "$(ps -p "$(pgrep -x AirStats)" -o comm=)" = "$APP/Contents/MacOS/AirStats"
mkdir "$2"
cd "$2"
take(){
 local phase="$1"
 sleep 12
 echo "$phase"
 ps -axo pid,comm|rg 'AirStats$|iStat Menus Menubar$|WindowServer$'
 python3 "$scripts/observe.py" "$phase" > "$phase.csv"
 xcrun xctrace record --template 'Metal System Trace' --attach $$ --time-limit 18s --output "$phase.trace" > "$phase.log" 2>&1
}
trap 'startI || true; startA' EXIT
trap 'exit 1' INT TERM
launchctl bootout "$domain/$job"
take air
stopA
take neither
startI
take istat
startA
trap - EXIT
for x in istat neither air; do
 xcrun xctrace export --input "$x.trace" --xpath '/trace-toc/run[@number="1"]/data/table[@schema="metal-gpu-intervals"]' --output "$x.xml"
 python3 "$scripts/metal.py" "$x.xml" | rg '^(process,|AirStats |WindowServer |com.bjango|iStat )' > "$x-gpu.csv"
 cat "$x-gpu.csv"
done
