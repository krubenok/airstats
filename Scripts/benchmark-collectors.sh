#!/bin/bash
# Run from the repository root on macOS with port 9473 free.
set -euo pipefail
work="$(mktemp -d)"
echo "Build directory: $work"
git archive 2623394 | tar -xf - -C "$work"
export MACOSX_DEPLOYMENT_TARGET=14.0
Scripts/build-collectors.sh
for source in "$work" "$PWD"; do
    (cd "$source"
     swift build --scratch-path "$source/.build-collectors" --target AirStatKit -c release -Xswiftc -Osize
     cd Agent
     for arch in aarch64 x86_64; do
         cargo rustc --target-dir "$source/Agent/target" --release --locked --lib --crate-type cdylib --target "$arch-apple-darwin"
     done)
done

driver() {
    local sourceDir="$1" build="$1/.build-collectors/out" app="$work/$2.app/Contents"
    shift 2
    mkdir -p "$app/MacOS" "$app/Frameworks"
    local library="$app/Frameworks/libairstats_agent.dylib"
    lipo -create "$sourceDir/Agent/target"/{aarch64,x86_64}-apple-darwin/release/libairstats_agent.dylib -output "$library"
    codesign --force --sign - --timestamp=none "$library"
    swiftc "$@" -Osize -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
        -I "$build/Products/Release" -Xcc -fmodule-map-file="$build/Intermediates.noindex/GeneratedModuleMaps/CTomlPlusPlus.modulemap" \
        Scripts/CollectorBench.swift "$build/Products/Release"/{AirStatKit,TOML,CTomlPlusPlus}.o -lc++ -o "$app/MacOS/bench"
}
driver "$work" baseline -D SHARED
driver "$PWD" shared -I Sources/LocalMetrics .build-local/libLocalMetrics.a
python3 Scripts/compare-collectors.py "$work"/{baseline,shared}.app/Contents/MacOS/bench
python3 Scripts/compare-collectors.py "$work"/{baseline,shared}.app/Contents/MacOS/bench 12 --realtime
