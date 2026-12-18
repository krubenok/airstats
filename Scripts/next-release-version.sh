#!/bin/bash
# The release job runs serially with a complete tag checkout.
set -euo pipefail
day="$(date -u +%Y.%m%d)"
tags="$(git tag --list "v$day.*" --sort=-version:refname)"
next=0
while IFS= read -r tag; do
  revision="${tag#"v$day."}"
  if [[ "$revision" =~ ^[0-9]+$ ]]; then
    next=$((10#$revision + 1))
    break
  fi
done <<< "$tags"
printf '%s.%d\n' "$day" "$next"
