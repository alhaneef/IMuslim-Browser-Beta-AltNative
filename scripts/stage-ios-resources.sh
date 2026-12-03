#!/usr/bin/env bash
# stage-ios-resources.sh — stage the AltNative iOS shell resources and write
# the pinned integrity manifest. BismiLLAH Ar-Rahman Ar-Raheem.
#
# Stages from the SAME staged Android assets (single source of truth for this
# edition: one bundle, one corpus, byte-identical across shells):
#   birr-engine.js, alt/app.json, alt-app.js, quran/*.json, hadith/*.json,
#   adhkar/*.json  ->  ios/Resources/
# and writes ios/Resources/integrity-manifest.json (path -> sha256 + bytes,
# deterministic, self-verified).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SRC="${REPO_ROOT}/android/app/src/main/assets"
DST="${REPO_ROOT}/ios/Resources"

log() { printf '%s\n' "$*"; }
fail() { printf 'stage-ios-resources.sh: ERROR: %s\n' "$*" >&2; exit 1; }

[ -f "${SRC}/birr-engine.js" ] || fail "missing ${SRC}/birr-engine.js (staged android assets)"
[ -f "${SRC}/alt-app.js" ] || fail "missing ${SRC}/alt-app.js (staged android assets)"

log "BismiLLAH Ar-Rahman Ar-Raheem — staging AltNative iOS resources"
mkdir -p "${DST}/quran" "${DST}/hadith" "${DST}/adhkar" "${DST}/alt"
install -m 0644 "${SRC}/birr-engine.js" "${DST}/birr-engine.js"
install -m 0644 "${SRC}/alt-app.js" "${DST}/alt-app.js"
install -m 0644 "${SRC}/alt/app.json" "${DST}/alt/app.json"
for f in chapters uthmani; do
    install -m 0644 "${SRC}/quran/${f}.json" "${DST}/quran/${f}.json"
done
for f in bukhari muslim; do
    install -m 0644 "${SRC}/hadith/${f}.json" "${DST}/hadith/${f}.json"
done
for f in morning evening; do
    install -m 0644 "${SRC}/adhkar/${f}.json" "${DST}/adhkar/${f}.json"
done

python3 - "${DST}" <<'PYWRITE'
import hashlib, json, os, sys

dst = sys.argv[1]
paths = sorted(
    os.path.relpath(os.path.join(root, name), dst)
    for root, _dirs, files in os.walk(dst)
    for name in files
    if name != 'integrity-manifest.json'
)
entries = []
for p in paths:
    data = open(os.path.join(dst, p), 'rb').read()
    entries.append({
        'path': p,
        'bytes': len(data),
        'sha256': hashlib.sha256(data).hexdigest(),
    })
manifest = {
    'format': 'imuslim-alt-ios-assets-integrity',
    'formatVersion': 1,
    'entries': entries,
}
with open(os.path.join(dst, 'integrity-manifest.json'), 'w', encoding='utf-8') as out:
    json.dump(manifest, out, indent=2)
    out.write('\n')
print('manifest entries:', len(entries))
PYWRITE

python3 - "${DST}" <<'PYVERIFY'
import hashlib, json, os, sys
dst = sys.argv[1]
m = json.load(open(os.path.join(dst, 'integrity-manifest.json')))
for e in m['entries']:
    data = open(os.path.join(dst, e['path']), 'rb').read()
    assert len(data) == e['bytes'], e['path']
    assert hashlib.sha256(data).hexdigest() == e['sha256'], e['path']
print('integrity manifest self-verified:', len(m['entries']), 'entries')
PYVERIFY

log "Staging complete. Commit ios/Resources/."
