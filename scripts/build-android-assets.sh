#!/usr/bin/env bash
#
# build-android-assets.sh — stage the AltNative Android runtime assets.
#
# BismiLLAH Ar-Rahman Ar-Raheem.
#
# Stages into android/app/src/main/assets/:
#   birr-engine.js          BirrBrowserEngine bundle (real engine, never a stub)
#   alt-app.js              the AltNative app bundle (jsapp/ TypeScript, bun build)
#   quran/chapters.json     real Qur'an corpus (114 surah index)
#   quran/uthmani.json      real Qur'an corpus (6236 ayat, Uthmani script)
#   hadith/bukhari.json     real Sahih al-Bukhari corpus
#   hadith/muslim.json      real Sahih Muslim corpus
#   adhkar/morning.json     morning remembrances (per-item source citations)
#   adhkar/evening.json     evening remembrances (per-item source citations)
#   alt/app.json            bundle descriptor (deny-by-default capabilities)
#   integrity-manifest.json generated: path -> sha256 + bytes per entry
#
# Fail-fast honesty rules:
#   - any missing source file aborts staging (no placeholders, ever);
#   - every staged file's byte size and sha256 are printed;
#   - the manifest is regenerated deterministically every run.
#
# Usage: scripts/build-android-assets.sh
# Env:
#   ALT_ENGINE_BUNDLE  path to dist/birr-engine.js (default: sibling engine repo)
#   ALT_APP_BUNDLE     path to the built alt-app.js (default: build it from jsapp/)
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
ASSETS_DIR="${REPO_ROOT}/android/app/src/main/assets"
CORPORA_DIR="${REPO_ROOT}/corpora"

log() { printf '%s\n' "$*"; }
fail() { printf 'build-android-assets.sh: ERROR: %s\n' "$*" >&2; exit 1; }

require_file() {
    local path="$1" what="$2"
    [ -f "$path" ] || fail "missing required $what: $path"
}

# ---------------- inputs ----------------

ENGINE_BUNDLE="${ALT_ENGINE_BUNDLE:-}"
if [ -z "$ENGINE_BUNDLE" ]; then
    for candidate in \
        "${REPO_ROOT}/../BirrBrowserEngine-Modern-Lightweight-Browser-Engine-Beta/dist/birr-engine.js" \
        "${REPO_ROOT}/BirrBrowserEngine-Modern-Lightweight-Browser-Engine-Beta/dist/birr-engine.js"; do
        if [ -f "$candidate" ]; then ENGINE_BUNDLE="$candidate"; break; fi
    done
fi
[ -n "$ENGINE_BUNDLE" ] || fail "engine bundle not found. Set ALT_ENGINE_BUNDLE to dist/birr-engine.js of BirrBrowserEngine-Modern-Lightweight-Browser-Engine-Beta."
require_file "$ENGINE_BUNDLE" "engine bundle"

APP_BUNDLE="${ALT_APP_BUNDLE:-}"
if [ -z "$APP_BUNDLE" ]; then
    APP_BUNDLE="${REPO_ROOT}/android/app/src/main/assets/alt-app.js"
    log "ALT_APP_BUNDLE unset — building the app bundle from jsapp/ ..."
    "${SCRIPT_DIR}/build-alt-app.sh"
fi
require_file "$APP_BUNDLE" "app bundle"

require_file "${CORPORA_DIR}/quran/chapters.json"   "Qur'an corpus (chapters index)"
require_file "${CORPORA_DIR}/quran/uthmani.json"    "Qur'an corpus (Uthmani script)"
require_file "${CORPORA_DIR}/hadith/bukhari.json"   "Hadith corpus (Sahih al-Bukhari)"
require_file "${CORPORA_DIR}/hadith/muslim.json"    "Hadith corpus (Sahih Muslim)"
require_file "${CORPORA_DIR}/adhkar/morning.json"   "Adhkar corpus (morning)"
require_file "${CORPORA_DIR}/adhkar/evening.json"   "Adhkar corpus (evening)"

# ---------------- staging ----------------

mkdir -p "${ASSETS_DIR}/quran" "${ASSETS_DIR}/hadith" "${ASSETS_DIR}/adhkar" "${ASSETS_DIR}/alt"

stage() {
    local src="$1" dst_rel="$2"
    if [ "$(cd "$(dirname "$src")" && pwd)/$(basename "$src")" = "${ASSETS_DIR}/${dst_rel}" ]; then
        printf '  %-22s %9s bytes  %s (built in place)\n' "$dst_rel" \
            "$(stat -c%s "${ASSETS_DIR}/${dst_rel}")" \
            "$(sha256sum "${ASSETS_DIR}/${dst_rel}" | cut -d' ' -f1)"
        return
    fi
    cp "$src" "${ASSETS_DIR}/${dst_rel}"
    printf '  %-22s %9s bytes  %s\n' "$dst_rel" \
        "$(stat -c%s "${ASSETS_DIR}/${dst_rel}")" \
        "$(sha256sum "${ASSETS_DIR}/${dst_rel}" | cut -d' ' -f1)"
}

log "Staging assets into ${ASSETS_DIR}:"
stage "$ENGINE_BUNDLE"                      "birr-engine.js"
stage "$APP_BUNDLE"                         "alt-app.js"
stage "${CORPORA_DIR}/quran/chapters.json"  "quran/chapters.json"
stage "${CORPORA_DIR}/quran/uthmani.json"   "quran/uthmani.json"
stage "${CORPORA_DIR}/hadith/bukhari.json"  "hadith/bukhari.json"
stage "${CORPORA_DIR}/hadith/muslim.json"   "hadith/muslim.json"
stage "${CORPORA_DIR}/adhkar/morning.json"  "adhkar/morning.json"
stage "${CORPORA_DIR}/adhkar/evening.json"  "adhkar/evening.json"
stage "${REPO_ROOT}/android/app/src/main/assets/alt/app.json" "alt/app.json"

# ---------------- integrity manifest ----------------

python3 "${SCRIPT_DIR}/make-integrity-manifest.py" "${ASSETS_DIR}" "${ASSETS_DIR}/integrity-manifest.json"

log "Asset staging complete."
