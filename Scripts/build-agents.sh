#!/bin/bash
# Build both CPU architectures for the selected platform. Windows uses MSVC
# on Windows runners. On other hosts provide LLVM-MinGW linkers for gnullvm.
set -euo pipefail
cd "$(dirname "$0")/../Agent"
out="../dist/agents"
mkdir -p "$out"
export CARGO_TARGET_DIR="$PWD/target"
case "${1:-$(uname -s)}" in
  Darwin|macos)
    MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --locked --release \
      --target aarch64-apple-darwin --target x86_64-apple-darwin
    mac="$out/airstats-agent-macos-universal"
    lipo -create target/{aarch64,x86_64}-apple-darwin/release/airstats-agent -output "$mac"
    chmod +x "$mac"
    codesign --force --sign - --timestamp=none "$mac"
    exit 0
    ;;
  Linux|linux)
    platform=linux
    suffix=unknown-linux-musl
    export CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER=rust-lld
    export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_MUSL_LINKER=rust-lld
    ext=""
    ;;
  MINGW*|MSYS*|windows)
    platform=windows
    suffix="pc-windows-${WINDOWS_ABI:-msvc}"
    ext=".exe"
    ;;
  *) echo "Expected linux, windows or macos" >&2; exit 1 ;;
esac

cargo build --locked --release --target "x86_64-$suffix" --target "aarch64-$suffix"
for arch in x86_64 aarch64; do
  cpu=amd64
  if [ "$arch" = aarch64 ]; then cpu=arm64; fi
  cp "target/$arch-$suffix/release/airstats-agent$ext" "$out/airstats-agent-$platform-$cpu$ext"
done
