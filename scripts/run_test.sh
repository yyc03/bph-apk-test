#!/usr/bin/env bash
# Backpack Hero APK smoke test (runs inside the emulator step).
# Env: APK_URL (required), APK_MD5, FARLANDS_URL, LABEL, WAIT_SECONDS=30,
#      ARTIFACTS_DIR=artifacts
# Exit 0 = process alive after wait; exit 1 = crashed / install failed.
# Artifacts are always collected before exiting.
set -u
set -o pipefail

PKG="com.BackpackHero.mtap"
FILES_DIR="/sdcard/Android/data/$PKG/files"
ART="${ARTIFACTS_DIR:-artifacts}"
WAIT_SECONDS="${WAIT_SECONDS:-30}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$ART"

INSTALLED="no"
ALIVE="no"
MD5_OK="not-checked"
FARLANDS="not-requested"
APK_MD5_ACTUAL=""

log() { echo "[bph-test] $*"; }

finish() {
  local rc="$1"
  {
    echo "label: ${LABEL:-}"
    echo "apk_url: ${APK_URL:-}"
    echo "installed: $INSTALLED"
    echo "process_alive_after_${WAIT_SECONDS}s: $ALIVE"
    echo "apk_md5_actual: $APK_MD5_ACTUAL"
    echo "apk_md5_expected: ${APK_MD5:-}"
    echo "md5_ok: $MD5_OK"
    echo "farlands: $FARLANDS"
    echo "tombstones:"
    ls "$ART" 2>/dev/null | grep -E '^tombstone' || echo "  (none)"
    echo "mods.log (last 40 lines):"
    if [ -f "$ART/mods.log" ]; then tail -n 40 "$ART/mods.log"; else echo "  (missing)"; fi
  } > "$ART/summary.txt"
  cat "$ART/summary.txt"
  exit "$rc"
}

[ -n "${APK_URL:-}" ] || { log "APK_URL empty"; finish 1; }

# --- download + verify -------------------------------------------------------
bash "$SCRIPT_DIR/download_file.sh" "$APK_URL" /tmp/bph.apk ".apk" || { log "download failed"; finish 1; }
APK_MD5_ACTUAL="$(md5sum /tmp/bph.apk | awk '{print $1}')"
if [ -n "${APK_MD5:-}" ]; then
  if [ "$(echo "$APK_MD5_ACTUAL" | tr 'A-F' 'a-f')" = "$(echo "$APK_MD5" | tr 'A-F' 'a-f')" ]; then
    MD5_OK="yes"
  else
    MD5_OK="NO"
    log "MD5 mismatch: got $APK_MD5_ACTUAL want $APK_MD5"
    finish 1
  fi
fi

# --- install -----------------------------------------------------------------
adb wait-for-device
adb devices
if adb install -r -g /tmp/bph.apk 2>&1 | tee "$ART/install.txt" | grep -q "Success"; then
  INSTALLED="yes"
elif adb install -r /tmp/bph.apk 2>&1 | tee -a "$ART/install.txt" | grep -q "Success"; then
  INSTALLED="yes"
else
  log "install failed"
  finish 1
fi

# --- optional Farlands -------------------------------------------------------
if [ -n "${FARLANDS_URL:-}" ]; then
  FARLANDS="failed"
  if bash "$SCRIPT_DIR/download_file.sh" "$FARLANDS_URL" /tmp/farlands.zip ".zip"; then
    rm -rf /tmp/farlands && mkdir -p /tmp/farlands
    unzip -q -o /tmp/farlands.zip -d /tmp/farlands || true
    MODPACK_JSON="$(find /tmp/farlands -name modpack.json -print -quit)"
    if [ -n "$MODPACK_JSON" ]; then
      MOD_DIR="$(dirname "$MODPACK_JSON")"
      # Launch once so Unity creates the persistentDataPath, then stop.
      adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
      sleep 10
      adb shell am force-stop "$PKG" || true
      adb shell mkdir -p "$FILES_DIR/Mods" || true
      if adb push "$MOD_DIR" "$FILES_DIR/Mods/"; then
        FARLANDS="pushed: $(basename "$MOD_DIR")"
        adb shell ls "$FILES_DIR/Mods" || true
      fi
    else
      log "modpack.json not found in farlands zip"
    fi
  fi
fi

# --- launch + observe --------------------------------------------------------
adb logcat -c || true
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 || true
log "launched, waiting ${WAIT_SECONDS}s..."
sleep "$WAIT_SECONDS"

if adb shell pidof "$PKG" >/dev/null 2>&1; then
  ALIVE="yes"
else
  ALIVE="no"
fi
log "process alive: $ALIVE"

adb exec-out screencap -p > "$ART/screenshot.png" 2>/dev/null || true

# --- collect evidence --------------------------------------------------------
adb pull "$FILES_DIR/mods.log" "$ART/mods.log" 2>/dev/null || log "no mods.log"
adb pull "$FILES_DIR/ModData.sav" "$ART/ModData.sav" 2>/dev/null || true
for t in $(adb shell ls "$FILES_DIR" 2>/dev/null | tr -d '\r' | grep -E '^tombstone' || true); do
  adb pull "$FILES_DIR/$t" "$ART/$t" 2>/dev/null || true
done
adb logcat -d -v time > "$ART/logcat-full.txt" 2>/dev/null || true
grep -E "Unity|AndroidRuntime|FATAL|BackpackHero|signal|tombstone" "$ART/logcat-full.txt" > "$ART/logcat-filtered.txt" 2>/dev/null || true

[ "$ALIVE" = "yes" ] && finish 0 || finish 1
