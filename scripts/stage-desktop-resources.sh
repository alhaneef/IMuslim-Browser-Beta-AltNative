#!/usr/bin/env bash
#
# stage-desktop-resources.sh — stage the AltNative desktop shell resources.
#
# BismiLLAH Ar-Rahman Ar-Raheem.
#
# The desktop shell runs the SAME two JS bundles the Android APK carries:
# this script copies them (plus the real corpora and the bundle descriptor)
# from android/app/src/main/assets into desktop/resources verbatim, then
# regenerates desktop/resources/integrity-manifest.json over those exact
# bytes with scripts/make-desktop-integrity-manifest.py.
#
# Re-run after any asset change; the Gradle build fails honestly when the
# manifest is missing, and the shell refuses to boot when bytes drift.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

ASSETS="${REPO_ROOT}/android/app/src/main/assets"
RESOURCES="${REPO_ROOT}/desktop/resources"

mkdir -p "${RESOURCES}/quran" "${RESOURCES}/hadith" "${RESOURCES}/adhkar" "${RESOURCES}/alt"

cp "${ASSETS}/birr-engine.js" "${RESOURCES}/birr-engine.js"
cp "${ASSETS}/alt-app.js" "${RESOURCES}/alt-app.js"
cp "${ASSETS}/quran/chapters.json" "${RESOURCES}/quran/chapters.json"
cp "${ASSETS}/quran/uthmani.json" "${RESOURCES}/quran/uthmani.json"
cp "${ASSETS}/hadith/bukhari.json" "${RESOURCES}/hadith/bukhari.json"
cp "${ASSETS}/hadith/muslim.json" "${RESOURCES}/hadith/muslim.json"
cp "${ASSETS}/adhkar/morning.json" "${RESOURCES}/adhkar/morning.json"
cp "${ASSETS}/adhkar/evening.json" "${RESOURCES}/adhkar/evening.json"
cp "${ASSETS}/alt/app.json" "${RESOURCES}/alt/app.json"

python3 "${SCRIPT_DIR}/make-desktop-integrity-manifest.py" "${RESOURCES}" \
  "${RESOURCES}/integrity-manifest.json"

printf 'Desktop resources staged into %s\n' "${RESOURCES}"
