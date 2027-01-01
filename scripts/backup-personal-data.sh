#!/bin/zsh
set -euo pipefail

DEVICE="${1:-}"
if [[ -z "$DEVICE" ]]; then
  echo "Usage: $0 <device-udid-or-name> [destination-dir]" >&2
  exit 1
fi

DEST_ROOT="${2:-$HOME/RunLab-Private-Data}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
mkdir -p "$DEST_ROOT"
DEST_ROOT="$(cd "$DEST_ROOT" && pwd -P)"
if [[ "$DEST_ROOT" == "$REPO_ROOT" || "$DEST_ROOT" == "$REPO_ROOT/"* ]]; then
  echo "Refusing to store personal RunLab data inside the git repository: $DEST_ROOT" >&2
  exit 1
fi

chmod 700 "$DEST_ROOT"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
SNAP="$DEST_ROOT/snapshots/$STAMP"
mkdir -p "$SNAP"
chmod 700 "$DEST_ROOT/snapshots" "$SNAP"

copy_if_present() {
  local subdir="$1"
  local target="$SNAP/$2"
  if xcrun devicectl device info files \
      --device "$DEVICE" \
      --domain-type appDataContainer \
      --domain-identifier com.ashtonchang.RunLab \
      --subdirectory "$subdir" >/dev/null 2>&1; then
    xcrun devicectl device copy from \
      --device "$DEVICE" \
      --domain-type appDataContainer \
      --domain-identifier com.ashtonchang.RunLab \
      --source "$subdir" \
      --destination "$target" >/dev/null
    local count size
    count="$(find "$target" -type f | wc -l | tr -d ' ')"
    size="$(du -sh "$target" | awk '{print $1}')"
    echo "Backed up $subdir -> $target ($count files, $size)"
  else
    echo "Skipped $subdir (not present on device yet)"
  fi
}

copy_if_present "Library/Application Support/RunLab/RealData" "RealData"
copy_if_present "Library/Application Support/Traces" "Traces"

echo "Snapshot complete: $SNAP"
