#!/bin/bash
set -euo pipefail
scripts="$(cd "$(dirname "$0")"; pwd)"
source "$scripts/menu-session.sh"
launchctl bootout "$domain/$job"
sleep 4
xcrun xctrace record --template 'Metal System Trace' --attach $$ --time-limit 142s --output pulses.trace > record.log 2>&1 &
tracer=$!
for i in $(seq 1 80); do
 if rg -q 'Ctrl-C' record.log; then break; fi
 sleep 0.25
done
rg -q 'Ctrl-C' record.log
sleep 3
python3 "$scripts/pulses.py" air 48 > air.csv
stop_air
sleep 4
python3 "$scripts/pulses.py" neither 24 > neither.csv
restore_istat
sleep 9
python3 "$scripts/pulses.py" istat 48 > istat.csv
sleep 8
restore_air
wait "$tracer"
xcrun xctrace export --input pulses.trace --toc --output toc.xml
for schema in displayed-surfaces-interval metal-gpu-intervals display-surface-swap metal-io-surface-access; do
 xcrun xctrace export --input pulses.trace --xpath "/trace-toc/run[@number='1']/data/table[@schema='$schema']" --output "$schema.xml" || echo "No $schema"
done
python3 -B "$scripts/attribution.py" .
