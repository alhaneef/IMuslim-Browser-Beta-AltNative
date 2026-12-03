# ALT-QUICKJS-VENDOR-DESKTOP.md — QuickJS pin for the AltNative DESKTOP shell

BismiLLAH Ar-Rahman Ar-Raheem.

The AltNative desktop shell executes all JavaScript (the BirrBrowserEngine
bundle + the AltNative app bundle) in a real standalone QuickJS interpreter,
compiled from the vendored UNPATCHED upstream C sources into
`libaltquickjs-desktop` (so / dylib / dll) together with this edition's own
JNI host `src/main/cpp/alt_desktop_jni.c`. quickjs-libc is deliberately NOT
vendored: the standard library's open-file/worker surface must not exist in a
browser shell, and the ONLY capability channel is the injected
`globalThis.birrHost` object.

## Upstream and pin

- Upstream repository: https://github.com/bellard/quickjs (Fabrice Bellard's
  official mirror; the quickjs-ng fork is NOT used).
- Pinned commit: `1febd3c32a91a246a452428b33020a4a5ebc2c21`.
- The 15 files below are vendored UNPATCHED by
  `scripts/vendor-quickjs.sh desktop/src/main/cpp/quickjs`, which clones
  upstream at the pin, copies exactly this file list, and verifies every
  sha256. The hash table is the SAME table recorded in the BirrStack repo's
  `QUICKJS-BUILD.md` (one QuickJS pin across the editions) — the script fails
  loudly on any mismatch so a moving pin can never be swallowed silently.
- The vendored sources are staged at build time and are NOT committed:
  `desktop/.gitignore` excludes `src/main/cpp/quickjs/` so provenance is
  always a fresh upstream clone, never a stale copy.

## Exact file list (15 files, sha256 at the pinned commit)

| File               | sha256                                                            |
|--------------------|-------------------------------------------------------------------|
| quickjs.c          | a0854e116ab9a10af6e296c72ebcefb97f0f0b99d27db2229215146f95aead0e  |
| quickjs.h          | 3f55ed069c022f8454513259852ccbb0955c44fd7edb86a3bac760890c88e711  |
| quickjs-atom.h     | 9dff5d3f6c91c4782fa76c42bb43fcd4afb81ad205da33d2207805e41561efc8  |
| quickjs-opcode.h   | a67d4798afe0a35a61c91c87e978b703791d6a7803afe610e4660c10a142140e  |
| cutils.c           | b73a403a59da30726257ddbdf5e399298941c1def997782ee0d4d33f796a80a2  |
| cutils.h           | d2da6d06a75b9e6c116c82b7a41df6bcc170c8b1779f374fa953ecf688eda647  |
| libregexp.c        | f106a5b856218550ceda995833c25f095cc25c7782466ee733e0405b975aca90  |
| libregexp.h        | f5c5ef1899f224dcc718422a22c789ef9d8b5b837b622818fcfaf681ae793446  |
| libregexp-opcode.h | 2a98d646089f3a72f25480116297c5fdb5b28fd9f815447273951f4ade4a115e  |
| libunicode.c       | ccfed51868dae0ee619d474d36bd2f7f084bf08220a580d4e566500473d24245  |
| libunicode.h       | 645fd5fc7f7268da025b717653a37b1b1dfe1d917f8f2ed270397db771cbf3da  |
| libunicode-table.h | 7fb4fbeffc7bc3e12c837ce602cd9f5a7e9e2b06a9bba95e23d61cdb8b6bc409  |
| list.h             | 181c6b25d9d0e4853315d36a6e6fab3b2c3554271693d898a439384ba0f67c2b  |
| dtoa.c             | af5abd68fa9806d1a19bdd5f2daef00d5fd0990ae56311382dfed4700343f074  |
| dtoa.h             | 462070f7678a894b9f3612422f280f4dce412eb360a5cc585a513f407fc23114  |

## Build wiring

`src/main/cpp/CMakeLists.txt` compiles exactly quickjs.c, cutils.c,
libregexp.c, libunicode.c and dtoa.c (headers are include-only) plus
alt_desktop_jni.c into `altquickjs-desktop` with
`-DCONFIG_VERSION="bellard-quickjs-1febd3c"`. The Gradle tasks
`cmakeConfigure` and `buildJni` drive CMake with `$JAVA_HOME` (JNI headers
come straight from JAVA_HOME/include, no FindJNI module);
`assemble`, `jar` and `run` all depend on `buildJni`. If any QuickJS source
is missing at configure time the build fails with instructions instead of
degrading to a WebView substitute (forbidden in the AltNative edition).

## Measured flags (release)

- Linux/macOS (gcc/clang): `-O2 -fvisibility=hidden -fno-strict-aliasing
  -D_GNU_SOURCE`, link `-lm`. `-fno-strict-aliasing` matters: QuickJS casts C
  function pointers for `js_call_c_function`; `-O2` with strict aliasing
  miscompiles it upstream. `-fvisibility=hidden` + `JNIEXPORT` keeps exactly
  the JNI surface exported.
- Windows (MinGW-w64 gcc; MSVC is NOT used — upstream QuickJS relies on GCC
  extensions such as VLAs): `-O2 -fno-strict-aliasing -D_GNU_SOURCE`, link
  `winmm`. The release-desktop workflow provisions MinGW-w64 and drives CMake
  with `-G "MinGW Makefiles"`.

## Provenance note (honesty)

The sha256 table above matches the BirrStack repo's QUICKJS-BUILD.md table
measured from the same pinned commit. Local verification evidence: all 15
staged files re-hashed against this table during the 0.1.0-alpha-AltEdition
desktop build (see release notes for the verdict line).
