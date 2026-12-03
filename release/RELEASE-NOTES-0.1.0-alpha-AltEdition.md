# IMuslim Browser 0.1.0-alpha — AltEdition (AltNative Kotlin) release notes

BismiLLAH Ar-Rahman Ar-Raheem.

First signed release artifact of the **AltNative edition**: a fully-native
Android browser shell (Kotlin, `com.imuslim.alt`) — **no WebView, no
android.webkit, no react, no BirrStack runtime code** — running all JavaScript
(engine bundle + app bundle) in a real standalone QuickJS interpreter
(`libaltquickjs.so`, vendored upstream bellard/quickjs) and rendering every
screen with real Android views applied through the JSON NativeDOM patch
protocol.

## Artifact

| | |
|---|---|
| File | `IMuslim-Browser-0.1.0-alpha-AltEdition-android.apk` |
| Bytes | 10,961,883 |
| SHA-256 | `3480285770da04b29b005fd93648f7561d6e8ea1d7a39049c1eaa3e02a293dc1` |
| package / versionName | `com.imuslim.alt` / `0.1.0-alpha-AltEdition` (versionCode 1) |
| minSdk / targetSdk | 24 / 35 |
| ABIs | arm64-v8a, armeabi-v7a, x86, x86_64 (`libaltquickjs.so` per ABI) |
| Signature | RSA 2048, signer CN=IMuslim Browser, OU=Birr, O=AlHaneef, L=Lagos, C=NG |
| Signer cert SHA-256 | `153fb7fe383b74ca6f532b6f359f01aaa1d4ff230631b8a525746522674c3c43` |

## Measured verification (authoring environment, 2026-12-03)

- `apksigner verify --print-certs --verbose`: **Verifies** — v2 scheme true;
  v1/v3/v3.1/v4/SourceStamp false (v2-only is expected for minSdk 24 builds
  signed by AGP; installers on API 24+ accept v2).
- In-APK integrity (scripts/verify-apk-assets.py): every entry of the APK's
  own `assets/integrity-manifest.json` re-hashed against the packaged asset
  bytes — **9/9 ALL-VERIFIED, 0 failures**:
  - birr-engine.js 756,379 B `9650f3a0b2510ef3ffec831cbe5fd8cd0dd32c2d1f5b0f94ad3f9725b6aa35c8`
    (rebuilt from the engine repo with `bun run scripts/bundle.ts`; bare-VM gate OK;
    hash equals the engine's pinned cc02700 expectation)
  - alt-app.js 19,110,135 B `6a37d29f…` (deterministic bun rebuild — byte-identical)
  - quran/chapters.json, quran/uthmani.json, hadith/bukhari.json,
    hadith/muslim.json, adhkar/morning.json, adhkar/evening.json, alt/app.json — all match
- `:app:assembleRelease` (AGP 8.5.2, Kotlin 1.9.24, NDK r26b 26.1.10909125,
  CMake 3.22.1, JDK 21): BUILD SUCCESSFUL; minify (R8) enabled with the JNI
  keep rules; QuickJS vendored 15/15 upstream files sha256-verified at the
  pinned commit `1febd3c32a91a246a452428b33020a4a5ebc2c21`.
- Smoke gate (`bun run scripts/smoke-alt-app.ts`, real bundles in a live VM):
  SMOKE OK — all 11 screens render through a live patch applier (26 patches,
  8 storage keys), Arabic ayat + ornate markers in the surah reader, salah
  method cycling, qibla bearing (real engine math), notes storage round-trip,
  end-to-end browser navigation to https://example.com (real fetch → engine
  TreeBuilder → readable extraction → native text patches).
- Build fixes recorded this cycle (found by compiling, exactly as the
  protocol requires): 4 Kotlin defects fixed (`setPadding` arity in
  MainActivity; two `return deny(...)` Unit-mismatches and one unresolved
  `capabilityGranted` reference in AltQuickJsHost) and the C dialect moved to
  `-std=gnu11` so upstream QuickJS's `asm volatile` compiles **unpatched**.

## Honest limits

- **Never run on a device or emulator.** Boot, rendering, touch, keyboard,
  SQLite storage, timers, HTTP fetch and intent handling are compiled and
  smoke-tested at the JS level in bun, but on-device behavior (scroll,
  Arabic shaping/RTL, memory footprint of the ~19 MB app bundle inside
  QuickJS, ACTION_VIEW handling) is **unverified**. Install at your own
  discretion and report failures honestly.
- Browser rendering is readable-text extraction into native views — not a
  visual/CSS pixel layout; page scripts are never executed.
- No GPS or magnetometer: coordinates are manual; qibla is a true-north
  bearing only.
- Cleartext HTTP is refused by the network security config; the transport is
  platform TLS (HttpURLConnection) only.

Adhkar protocol: see FEATURES.md for the full implemented/not-verified ledger.
