#!/usr/bin/env bash
#
# build-alt-app.sh — compile the AltNative app bundle (jsapp/ TypeScript).
#
# BismiLLAH Ar-Rahman Ar-Raheem.
#
# The app source lives in jsapp/src/*.ts and is compiled with
# `bun build --target=browser` into assets alt-app.js: a self-contained
# ES2020-ish IIFE that defines globalThis.AltApp with the documented shell
# contract { mount(host), onEvent(json), navigate(url), openApp(name) }.
#
# A structural gate runs afterwards: the bundle must reference AltApp.mount
# and must NOT contain WebView/require/node builtins.
#
# Usage: scripts/build-alt-app.sh [output]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
JSAPP="${REPO_ROOT}/jsapp"
OUT="${1:-${REPO_ROOT}/android/app/src/main/assets/alt-app.js}"

fail() { printf 'build-alt-app.sh: ERROR: %s\n' "$*" >&2; exit 1; }

[ -f "${JSAPP}/src/main.ts" ] || fail "jsapp/src/main.ts missing"

# The corpora module (jsapp/src/corpora.gen.ts) is generated from the real
# corpora JSON before every build — deterministic, gitignored artifact.
python3 "${REPO_ROOT}/scripts/gen-corpora-module.py" \
    "${REPO_ROOT}/corpora" "${JSAPP}/src/corpora.gen.ts" \
    || fail "corpora module generation failed"

mkdir -p "$(dirname "$OUT")"

bun build --target=browser --format=cjs --minify --define 'process.env.NODE_ENV:"production"' \
    "${JSAPP}/src/main.ts" --outfile "$OUT" || fail "bun build failed"

# Bun cjs output assigns to module.exports; wrap so QuickJS (no require/module)
# evaluates it as a plain script. jsapp/src/main.ts ALSO assigns
# globalThis.AltApp directly inside the module body; the wrapper is
# belt-and-braces so the global exists even if bun changes its cjs shape.
{
    printf '/* BismiLLAH Ar-Rahman Ar-Raheem. IMuslim Browser AltNative app bundle (built from jsapp/src, bun target=browser). */\n'
    printf 'var AltAppModule = (function () { var exports = {}; var module = { exports: exports };\n'
    cat "$OUT"
    printf '\nreturn module.exports && module.exports.AltApp ? module.exports : {}; })();\n'
    printf 'if (AltAppModule.AltApp && typeof globalThis.AltApp === "undefined") { globalThis.AltApp = AltAppModule.AltApp; }\n'
    printf 'if (typeof globalThis.AltApp === "undefined") { throw new Error("alt-app.js: AltApp global missing after evaluation"); }\n'
} > "${OUT}.wrapped"
mv "${OUT}.wrapped" "$OUT"

# Structural gate.
if grep -q "android.webkit\|require(\"node:" "$OUT"; then
    fail "gate: forbidden reference (android.webkit / node builtin) found in alt-app.js"
fi
if ! grep -q "onEvent" "$OUT" || ! grep -q "openApp" "$OUT"; then
    fail "gate: AltApp contract surface (onEvent/openApp) missing from bundle"
fi

printf 'alt-app bundle OK: %s (%s bytes, sha256 %s)\n' "$OUT" \
    "$(stat -c%s "$OUT")" "$(sha256sum "$OUT" | cut -d' ' -f1)"
