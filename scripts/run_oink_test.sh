#!/usr/bin/env bash
# Oink (nx2android loader) smoke test (runs inside the emulator step).
# Env: APK_URL (required), APK_MD5, DATA_URL (optional zip with files/ contents),
#      ENV_CONTENT (optional; overrides default env.txt), LABEL,
#      WAIT_SECONDS=25, ARTIFACTS_DIR=artifacts
# NOTE: cloud emulator GPUs are SwiftShader/gfxstream, NOT Mali-G77.
# This proves loader start / dlopen / log / Vulkan-init logic only.
set -u
set -o pipefail

PKG="org.nx2a.t01001a8015506000"
FILES_DIR="/sdcard/Android/data/$PKG/files"
ART="${ARTIFACTS_DIR:-artifacts}"
WAIT_SECONDS="${WAIT_SECONDS:-25}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$ART"

INSTALLED="no"
ALIVE="no"
LOG_TXT="missing"
MD5_OK="not-checked"
APK_MD5_ACTUAL=""

log() { echo "[oink-test] $*"; }

finish() {
  local rc="$1"
  {
    echo "label: ${LABEL:-}"
    echo "apk_url: ${APK_URL:-}"
    echo "installed: $INSTALLED"
    echo "process_alive_after_${WAIT_SECONDS}s: $ALIVE"
    echo "log_txt: $LOG_TXT"
    echo "apk_md5_actual: $APK_MD5_ACTUAL"
    echo "md5_ok: $MD5_OK"
    echo "signatures in log.txt:"
    if [ -f "$ART/log.txt" ]; then
      grep -E "classic render pass|imageless|passes:|device lost|vkCreateShaderModule|audio #0 Stop|BC|FATAL|panic" "$ART/log.txt" || echo "  (none matched)"
      echo "log.txt (last 40 lines):"
      tail -n 40 "$ART/log.txt"
    else
      echo "  (no log.txt — died before log open, or data missing)"
    fi
  } > "$ART/summary.txt"
  cat "$ART/summary.txt"
  exit "$rc"
}

[ -n "${APK_URL:-}" ] || { log "APK_URL empty"; finish 1; }

bash "$SCRIPT_DIR/download_file.sh" "$APK_URL" /tmp/oink.apk ".apk" || { log "download failed"; finish 1; }
APK_MD5_ACTUAL="$(md5sum /tmp/oink.apk | awk '{print $1}')"
if [ -n "${APK_MD5:-}" ]; then
  if [ "$(echo "$APK_MD5_ACTUAL" | tr 'A-F' 'a-f')" = "$(echo "$APK_MD5" | tr 'A-F' 'a-f')" ]; then
    MD5_OK="yes"
  else
    MD5_OK="NO"; log "MD5 mismatch"; finish 1
  fi
fi

adb wait-for-device
if adb install -r -g /tmp/oink.apk 2>&1 | tee "$ART/install.txt" | grep -q "Success"; then
  INSTALLED="yes"
elif adb install -r /tmp/oink.apk 2>&1 | tee -a "$ART/install.txt" | grep -q "Success"; then
  INSTALLED="yes"
else
  log "install failed"; finish 1
fi

# Launch once to create the data dir, then stop and push data/env.
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
sleep 8
adb shell am force-stop "$PKG" || true
adb shell mkdir -p "$FILES_DIR" || true

if [ -n "${DATA_URL:-}" ]; then
  if bash "$SCRIPT_DIR/download_file.sh" "$DATA_URL" /tmp/oink-data.zip ".zip"; then
    rm -rf /tmp/oink-data && mkdir -p /tmp/oink-data
    unzip -q -o /tmp/oink-data.zip -d /tmp/oink-data || true
    # Locate the files/ payload: dir containing nx2a-data.json or RomFS.
    SRC="$(dirname "$(find /tmp/oink-data -name nx2a-data.json -print -quit)" 2>/dev/null)"
    [ -n "$SRC" ] && [ "$SRC" != "." ] || SRC="$(dirname "$(find /tmp/oink-data -type d -name RomFS -print -quit)")"
    if [ -n "$SRC" ] && [ -d "$SRC" ]; then
      log "pushing data from $SRC"
      for entry in "$SRC"/*; do
        adb push "$entry" "$FILES_DIR/" || true
      done
    else
      log "data payload not located in zip"
    fi
  fi
fi

# env.txt
if [ -n "${ENV_CONTENT:-}" ]; then
  printf '%s\n' "$ENV_CONTENT" > /tmp/env.txt
else
  cat > /tmp/env.txt <<'EOF'
DM_LANG=zh-Hans
DM_AOC_DIR=aoc
DM_SHARED_FONT_EXT=1
DM_VK_X_FENCES=1
DM_VK_NOPCACHE=1
DM_VK_CRUMBS=1
DM_DBG=1
EOF
fi
adb push /tmp/env.txt "$FILES_DIR/env.txt" || true

# Real launch
adb logcat -c || true
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 || true
log "launched, waiting ${WAIT_SECONDS}s..."
sleep "$WAIT_SECONDS"

adb shell pidof "$PKG" >/dev/null 2>&1 && ALIVE="yes" || ALIVE="no"
log "process alive: $ALIVE"

adb exec-out screencap -p > "$ART/screenshot.png" 2>/dev/null || true
if adb pull "$FILES_DIR/log.txt" "$ART/log.txt" 2>/dev/null; then
  LOG_TXT="present ($(wc -c < "$ART/log.txt") bytes)"
fi
adb logcat -d -v time > "$ART/logcat-full.txt" 2>/dev/null || true
grep -E "AndroidRuntime|FATAL|dmhost|nx2a|vulkan|Vulkan|signal" "$ART/logcat-full.txt" > "$ART/logcat-filtered.txt" 2>/dev/null || true

# Alive OR produced a log = loader started; both missing = early death.
if [ "$ALIVE" = "yes" ] || [ -f "$ART/log.txt" ]; then finish 0; else finish 1; fi
