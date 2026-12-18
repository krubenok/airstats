#!/bin/bash
# Usage from repo root: bash Scripts/compare.sh <new output directory> [seconds]
set -eu
dir="$1"
mkdir "$dir"
air=$(pgrep -x AirStats)
menu=$(pgrep -x 'iStat Menus Menubar')
helper=$(pgrep -x 'iStat Menus Helper')
daemon=$(pgrep -f '^/Library/Application Support/iStat Menus 7/com.bjango.istatmenus.daemon$')
printf 'AirStats %s, iStat menu %s, helper %s, daemon %s\n' "$air" "$menu" "$helper" "$daemon"
ps -p "$daemon" -o time= > "$dir/daemon-start.txt"
python3 Scripts/paired.py "${2:-90}" "$air" "$menu" "$helper" > "$dir/cpu.csv"
ps -p "$daemon" -o time= > "$dir/daemon-end.txt"
xcrun xctrace record --template 'Metal System Trace' --all-processes --time-limit 30s --output "$dir/gpu.trace"
xcrun xctrace export --input "$dir/gpu.trace" --xpath '/trace-toc/run[@number="1"]/data/table[@schema="metal-gpu-intervals"]' --output "$dir/gpu.xml"
python3 Scripts/metal.py "$dir/gpu.xml" | rg '^(process,|AirStats |WindowServer |com.bjango|iStat )' > "$dir/gpu.csv"
cat "$dir/gpu.csv"
