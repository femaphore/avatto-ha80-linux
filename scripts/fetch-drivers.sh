#!/bin/bash
# Fetch the out-of-tree driver sources at the commits pinned in drivers/sources.txt
# into build/drivers/<name>, then apply drivers/patches/<name>/*.patch on top.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$HERE/build/drivers"
grep -v '^#' "$HERE/drivers/sources.txt" | while read -r name url commit; do
  d="$HERE/build/drivers/$name"
  [ -d "$d/.git" ] || git clone -q "$url" "$d"
  git -C "$d" fetch -q origin "$commit" 2>/dev/null || git -C "$d" fetch -q origin
  git -C "$d" checkout -q -f "$commit"
  for p in "$HERE/drivers/patches/$name"/*.patch; do
    [ -e "$p" ] && git -C "$d" apply "$p"
  done
  echo "$name @ $(git -C "$d" rev-parse --short HEAD)"
done
