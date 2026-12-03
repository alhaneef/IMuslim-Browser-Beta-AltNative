# android/ — AltNative Android shell

BismiLLAH Ar-Rahman Ar-Raheem.

Gradle project for the IMuslim Browser AltNative edition (package
`com.imuslim.alt`). AGP 8.5.2, Kotlin 1.9.24, compileSdk 35, minSdk 24,
targetSdk 35, NDK 26.1.10909125, CMake 3.22.1, Gradle 8.9.

## Modules

- `app/src/main/java/com/imuslim/alt/` — Kotlin shell:
  - `MainActivity.kt` — boot sequence (integrity gate → descriptor → renderer
    → VM → AltApp.mount → events → ACTION_VIEW forwarding), honest failure screen.
  - `runtime/AltViewRuntime.kt` — JSON NativeDOM patch applier materializing
    real Android views (no WebView, no android.webkit anywhere in the edition).
  - `engine/AltQuickJsHost.kt` — QuickJS JNI client: single JS HandlerThread,
    IO executor for HttpURLConnection fetches, SQLite-backed altHost storage,
    timer pump, deny-by-default capability gate.
  - `integrity/AltIntegrityGate.kt` — startup re-hash of every staged asset
    against `integrity-manifest.json`; refuses to start on mismatch.
- `app/src/main/cpp/` — `alt_jni.c` (this edition's own C host: raw
  `__altNativeHost` surface, promise-capability fetch bridge, timer wheel) +
  `CMakeLists.txt` + `ALT-QUICKJS-VENDOR.md` (pinned upstream QuickJS, 15
  files, sha256 table). `quickjs/` is staged by `scripts/vendor-quickjs.sh`
  (gitignored, never committed).

## Assets (staged by ../scripts/build-android-assets.sh)

- `birr-engine.js` — BirrBrowserEngine bundle (global `BirrEngine`).
- `alt-app.js` — AltNative app bundle (global `AltApp`), built from `../jsapp`.
- `quran/`, `hadith/`, `adhkar/` — real corpora (pinned hashes).
- `alt/app.json` — bundle descriptor: capability allowlist (deny-by-default).
- `integrity-manifest.json` — path → bytes + sha256; verified at startup and
  re-verified against the built APK by the release pipeline.

## Host contract

`globalThis.__altNativeHost` (raw C functions from alt_jni.c) is wrapped by
`AltQuickJsHost.HOST_GLUE_JS` into `globalThis.altHost`:
patch/event/httpFetch/now/log/storageGet·Set·Delete·Keys/encodeUtf8/
decodeUtf8/isCapabilityGranted/capabilities (+ `setTimeout`/`clearTimeout`).
The app bundle consumes ONLY `altHost` and the `BirrEngine` global.

## Proguard

`AltQuickJsHost` and `AltQuickJsHost$AltNativeBridge` are kept verbatim
(`proguard-rules.pro`) because alt_jni.c resolves the bridge methods by name
via GetMethodID and the JNI exports are bound to the class name. Release
builds use minifyEnabled true with these keep rules only.

## Signing

Release signing reads environment variables (never committed):
`BIRR_KEYSTORE_PATH`, `BIRR_KEYSTORE_PASSWORD`, `BIRR_KEY_ALIAS`,
`BIRR_KEY_PASSWORD`.
