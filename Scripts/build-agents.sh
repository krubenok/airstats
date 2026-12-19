#!/bin/bash
# Produce standalone Linux and Windows agents without a cross C toolchain.
set -euo pipefail
cd "$(dirname "$0")/../Agent"
out="../dist/agents"
mkdir -p "$out"
for platform in linux windows; do
  ext=""
  if [ "$platform" = windows ]; then ext=".exe"; fi
  for cpu in amd64 arm64; do
    GOOS="$platform" GOARCH="$cpu" CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" \
      -o "$out/airstats-agent-$platform-$cpu$ext" .
  done
done
