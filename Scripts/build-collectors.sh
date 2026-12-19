#!/bin/bash
# A tiny universal archive. Link only Darwin system calls and core arithmetic.
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0
mkdir -p .build-local
tmp="$(mktemp -d .build-local/objects.XXXXXX)"
trap 'rm -rf "$tmp"' EXIT
for arch in arm64 x86_64; do
    target="$arch-apple-darwin"
    if [[ $arch == arm64 ]]; then target=aarch64-apple-darwin; fi
    rustc --edition=2021 --crate-type=lib --emit=obj -C opt-level=s -C panic=abort \
        --target "$target" Agent/src/local.rs -o "$tmp/local-$arch.o"
    clang -arch "$arch" -Os -DAIR_LOCAL -ISources/LocalMetrics -c Agent/src/mach.c -o "$tmp/mach-$arch.o"
    libtool -static -o "$tmp/$arch.a" "$tmp/local-$arch.o" "$tmp/mach-$arch.o"
done
lipo -create "$tmp"/{arm64,x86_64}.a -output "$tmp/libLocalMetrics.a"
mv "$tmp/libLocalMetrics.a" .build-local/
