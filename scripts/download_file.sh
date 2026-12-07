#!/usr/bin/env bash
# download_file.sh <url> <dest> [prefer-ext]
# Supports gofile.io/d/<code> share links (resolved via resolve_gofile.py)
# and any direct URL.
set -u

URL="${1:?usage: download_file.sh <url> <dest> [prefer-ext]}"
DEST="${2:?usage: download_file.sh <url> <dest> [prefer-ext]}"
PREFER_EXT="${3:-}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "$(dirname "$DEST")"

if [[ "$URL" =~ gofile\.io/d/ ]]; then
  echo "[download] gofile link detected, resolving..."
  RESOLVED="$(python3 "$SCRIPT_DIR/resolve_gofile.py" "$URL" --prefer-ext "$PREFER_EXT")" || {
    echo "[download] gofile resolution failed" >&2
    exit 1
  }
  LINK="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["link"])' <<<"$RESOLVED")"
  TOKEN="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])' <<<"$RESOLVED")"
  NAME="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["name"])' <<<"$RESOLVED")"
  echo "[download] resolved: $NAME"
  curl -L --fail --retry 3 --retry-delay 5 \
    -A "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36" \
    -H "Cookie: accountToken=$TOKEN" \
    -o "$DEST" "$LINK"
else
  echo "[download] direct link"
  curl -L --fail --retry 3 --retry-delay 5 -o "$DEST" "$URL"
fi

ls -lh "$DEST"
