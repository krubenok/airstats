#!/bin/bash
set -euo pipefail
scripts="$(cd "$(dirname "$0")"; pwd)"
source "$scripts/menu-session.sh"
stop_air
sleep 10
python3 "$scripts/observe.py" istat > istat.csv
launchctl bootout "$domain/$job"
AIRSTAT_WINDOW_LOG=1 "$APP/Contents/MacOS/AirStats" 2>windows.log &
own=$!
sleep 15
python3 "$scripts/observe.py" air > air.csv
test "$(pgrep -x AirStats)" = "$own"
stop_air
sleep 1
restore_istat
restore_air
