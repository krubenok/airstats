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
trap 'startI || true; startA' EXIT
trap 'exit 1' INT TERM
stopA
sleep 8
python3 "$scripts/observe.py" istat > istat.csv
launchctl bootout "$domain/$job"
AIRSTAT_WINDOW_LOG=1 "$APP/Contents/MacOS/AirStats" 2>windows.log &
own=$!
sleep 15
python3 "$scripts/observe.py" air > air.csv
test "$(pgrep -x AirStats)" = "$own"
xcrun xctrace record --template 'Metal System Trace' --attach $$ --time-limit 110s --output grouped.trace > grouped.log 2>&1 &
tracer=$!
for i in $(seq 1 40); do
 if rg -q 'Ctrl-C' grouped.log; then break; fi
 sleep 0.25
done
stamp(){ python3 -c 'import time;print(time.time())'; }
interval(){
 echo "$1,$(stamp)" >> times.csv
 sleep 24
 echo "end,$(stamp)" >> times.csv
}
sleep 4
interval air
stopA
sleep 5
interval neither
startI
sleep 12
interval istat
sleep 16
startA
trap - EXIT
wait "$tracer"
xcrun xctrace export --input grouped.trace --toc --output toc.xml
xcrun xctrace export --input grouped.trace --xpath '/trace-toc/run[@number="1"]/data/table[@schema="metal-gpu-intervals"]' --output grouped.xml
python3 "$scripts/gpu_windows.py" .
