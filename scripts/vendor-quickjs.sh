#!/usr/bin/env bash
#
# vendor-quickjs.sh — stage the pinned upstream QuickJS C sources.
#
# BismiLLAH Ar-Rahman Ar-Raheem.
#
# The AltNative edition compiles bellard/quickjs UNPATCHED into
# libaltquickjs.so (Android) and libaltquickjs-desktop.so (desktop). Sources
# are NOT committed: this script clones upstream at the pinned commit, copies
# exactly the 15 files listed in android/app/src/main/cpp/ALT-QUICKJS-VENDOR.md
# (Android) and desktop/src/main/cpp/ALT-QUICKJS-VENDOR-DESKTOP.md (desktop),
# and verifies every sha256. The table is the SAME table recorded in the
# BirrStack repo's QUICKJS-BUILD.md (one QuickJS pin across the editions). A
# mismatch aborts the build loudly (the pin moved and the vendor docs must be
# re-measured deliberately — never silently).
#
# Usage: scripts/vendor-quickjs.sh [destination]
#   destination defaults to android/app/src/main/cpp/quickjs
#   the DESKTOP shell builds against: scripts/vendor-quickjs.sh desktop/src/main/cpp/quickjs
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
VENDOR_DOC="${REPO_ROOT}/android/app/src/main/cpp/ALT-QUICKJS-VENDOR.md"
DEST="${1:-${REPO_ROOT}/android/app/src/main/cpp/quickjs}"

QUICKJS_REPO="https://github.com/bellard/quickjs"
PIN="1febd3c32a91a246a452428b33020a4a5ebc2c21"

FILES=(
  quickjs.c
  quickjs.h
  quickjs-atom.h
  quickjs-opcode.h
  cutils.c
  cutils.h
  libregexp.c
  libregexp.h
  libregexp-opcode.h
  libunicode.c
  libunicode.h
  libunicode-table.h
  list.h
  dtoa.c
  dtoa.h
)

# Expected hashes, in the same order as FILES (measured at the pinned commit;
# identical to the table in ALT-QUICKJS-VENDOR.md).
HASHES=(
  a0854e116ab9a10af6e296c72ebcefb97f0f0b99d27db2229215146f95aead0e
  3f55ed069c022f8454513259852ccbb0955c44fd7edb86a3bac760890c88e711
  9dff5d3f6c91c4782fa76c42bb43fcd4afb81ad205da33d2207805e41561efc8
  a67d4798afe0a35a61c91c87e978b703791d6a7803afe610e4660c10a142140e
  b73a403a59da30726257ddbdf5e399298941c1def997782ee0d4d33f796a80a2
  d2da6d06a75b9e6c116c82b7a41df6bcc170c8b1779f374fa953ecf688eda647
  f106a5b856218550ceda995833c25f095cc25c7782466ee733e0405b975aca90
  f5c5ef1899f224dcc718422a22c789ef9d8b5b837b622818fcfaf681ae793446
  2a98d646089f3a72f25480116297c5fdb5b28fd9f815447273951f4ade4a115e
  ccfed51868dae0ee619d474d36bd2f7f084bf08220a580d4e566500473d24245
  645fd5fc7f7268da025b717653a37b1b1dfe1d917f8f2ed270397db771cbf3da
  7fb4fbeffc7bc3e12c837ce602cd9f5a7e9e2b06a9bba95e23d61cdb8b6bc409
  181c6b25d9d0e4853315d36a6e6fab3b2c3554271693d898a439384ba0f67c2b
  af5abd68fa9806d1a19bdd5f2daef00d5fd0990ae56311382dfed4700343f074
  462070f7678a894b9f3612422f280f4dce412eb360a5cc585a513f407fc23114
)

fail() { printf 'vendor-quickjs.sh: ERROR: %s\n' "$*" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Clone + checkout + IDENTITY CHECK, with one retry: a transient GitHub
# service incident once served a corrupted clone (files hashed differently
# while HEAD claimed the pin). The commit SHA is content-addressed, so
# rev-parse HEAD must equal the pin before anything is hashed — a mismatch
# is a corrupted clone, not a moved pin, and the clone is retried once.
clone_ok=0
for attempt in 1 2; do
  printf 'Cloning %s at %s (attempt %d)...\n' "$QUICKJS_REPO" "$PIN" "$attempt"
  rm -rf "$WORK/quickjs-upstream"
  if git -c core.autocrlf=false clone --quiet "$QUICKJS_REPO" "$WORK/quickjs-upstream" 2>/dev/null \
      && git -c core.autocrlf=false -C "$WORK/quickjs-upstream" checkout --quiet "$PIN" 2>/dev/null \
      && [ "$(git -C "$WORK/quickjs-upstream" rev-parse HEAD)" = "$PIN" ]; then
    clone_ok=1
    break
  fi
  sleep 10
done
[ "$clone_ok" = 1 ] || fail "could not clone and verify the pinned commit $PIN (identity check failed twice)"

mkdir -p "$DEST"
rm -f "$DEST"/*

for i in "${!FILES[@]}"; do
  f="${FILES[$i]}"
  expected="${HASHES[$i]}"
  src="$WORK/quickjs-upstream/$f"
  [ -f "$src" ] || fail "upstream file missing at pinned commit: $f"
  actual="$(sha256sum "$src" | cut -d' ' -f1)"
  if [ "$actual" != "$expected" ]; then
    fail "sha256 mismatch for $f: expected $expected, measured $actual at HEAD $PIN (identity-verified clone). The pin moved — re-measure ALT-QUICKJS-VENDOR.md deliberately."
  fi
  cp "$src" "$DEST/$f"
  printf '  %-22s %s OK\n' "$f" "$actual"
done

printf 'Vendored %d files into %s (pin %s verified).\n' "${#FILES[@]}" "$DEST" "$PIN"
