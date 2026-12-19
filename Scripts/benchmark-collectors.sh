#!/bin/bash
# Run from the repository root on macOS with port 9473 free.
set -euo pipefail
work="$(mktemp -d)"
echo "Build directory: $work"
git archive dbac12a | tar -xf - -C "$work"
export MACOSX_DEPLOYMENT_TARGET=14.0
for source in "$work" "$PWD"; do
    (cd "$source"
     swift build --scratch-path "$source/.build-collectors" --target AirStatKit -c release -Xswiftc -Osize
     cd Agent
     cargo rustc --target-dir "$source/Agent/target" --release --locked --lib --crate-type cdylib)
done

driver() {
    local sourceDir="$1" build="$1/.build-collectors/out" app="$work/$2.app/Contents"
    shift 2
    mkdir -p "$app/MacOS" "$app/Frameworks"
    cp "$sourceDir/Agent/target/release/libairstats_agent.dylib" "$app/Frameworks/"
    swiftc "$@" -Osize -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
        -I "$build/Products/Release" -Xcc -fmodule-map-file="$build/Intermediates.noindex/GeneratedModuleMaps/CTomlPlusPlus.modulemap" \
        Scripts/CollectorBench.swift "$build/Products/Release"/{AirStatKit,TOML,CTomlPlusPlus}.o -lc++ -o "$app/MacOS/bench"
}
driver "$work" baseline
driver "$PWD" shared -D SHARED
python3 Scripts/compare-collectors.py "$work"/{baseline,shared}.app/Contents/MacOS/bench
python3 Scripts/compare-collectors.py independent "$work"/shared.app/Contents/MacOS/bench 8 --sharing
python3 Scripts/compare-collectors.py "$work"/{baseline,shared}.app/Contents/MacOS/bench 4 --realtime
