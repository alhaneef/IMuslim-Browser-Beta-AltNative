# IMuslim Browser — AltNative DESKTOP shell (0.1.0-alpha-AltEdition)

BismiLLAH Ar-Rahman Ar-Raheem.

The desktop mirror of the AltNative Android APK: the SAME two JS bundles
(`birr-engine.js` engine bundle + `alt-app.js` app bundle, staged verbatim
from `android/app/src/main/assets`) running in a real standalone QuickJS
interpreter, rendered into **real Swing widgets**. There is no WebView, no
HTML rendering surface (no JEditorPane/HTMLEditorKit anywhere) and no
react/BirrStack runtime code in this shell — every class here was written for
this edition (reference patterns were read from the sibling BirrStack repo,
the implementation is its own).

## Layout

```
desktop/
  build.gradle.kts            Kotlin JVM build (kotlin jvm 1.9.24, toolchain 21)
  settings.gradle.kts         rootProject.name = imuslim-browser-alt-desktop
  resources/                  staged runtime assets (scripts/stage-desktop-resources.sh)
    integrity-manifest.json   path -> sha256 + bytes over the exact staged files
  icons/imuslim.png           generated icon (scripts/make-desktop-icon.py)
  src/main/cpp/
    alt_desktop_jni.c         this edition's JNI host (birrHost injection)
    CMakeLists.txt            builds libaltquickjs-desktop (so/dylib/dll)
    ALT-QUICKJS-VENDOR-DESKTOP.md   QuickJS pin + sha256 table
    quickjs/                  vendored upstream sources (NOT committed; staged by
                              scripts/vendor-quickjs.sh at the pinned commit)
  src/main/kotlin/com/imuslim/alt/desktop/
    Main.kt                   entry point + browser chrome (address bar -> AltApp.navigate)
    AltJsEngine.kt            JNI client + birrHost glue (fetch/AbortController/console)
    AltSwingApplier.kt        NativeDOM patch protocol -> real Swing widgets
    AltIntegrityGate.kt       boot-time re-hash of every manifest entry (fail-closed)
    AltJsonFileStorage.kt     ~/.imuslim-alt-desktop/storage.json (atomic writes)
    AltNativeLoader.kt        loads libaltquickjs-desktop (loadLibrary or jar extraction)
    AltJson.kt                strict minimal JSON parser/writer
    AltHeadlessSmoke.kt       pre-release smoke gate (boots the real bundles headless)
    AltPackagedJarVerifier.kt re-hashes every manifest entry FROM THE BUILT JAR
```

## Host contract (globalThis.birrHost)

Injected by `alt_desktop_jni.c` at runtime open; augmented in place by the
Kotlin glue (`AltJsEngine.ALT_HOST_GLUE_JS`, evaluated FIRST, before both
bundles):

- `httpFetch(url, optionsJson) -> Promise` — java.net.http.HttpClient with
  MANUAL redirects (bounded hops, 301/302/303 rewrite POST to GET,
  Authorization/Cookie stripped cross-origin), GET/HEAD/POST only, 16 MiB
  default body cap; resolves
  `{status, statusText, headers, body: ArrayBuffer, bodyText, finalUrl, redirected}`
  (the glue also installs a WHATWG-shaped `globalThis.fetch` over it — the
  BirrBrowserEngine fetch pipeline consumes that).
- `now()`, `log(msg)`, `patch(json)`, `event(name, payloadJson)`,
  `readAsset(name)` (staged classpath resources, traversal-guarded).
- `storageGet/Set/Delete/Keys(prefix)` — JSON file
  `~/.imuslim-alt-desktop/storage.json`, atomic temp+rename writes, BINARY
  key order.
- `encodeUtf8(str) -> ArrayBuffer`, `decodeUtf8(buffer) -> string` —
  byte-exact across the JNI boundary (all bridge strings are UTF-8 byte
  arrays, never jstring).
- `timers{setTimeout,setInterval,clearTimeout,clearInterval}` (+ the same
  functions installed as globals) — timer wheel: C keeps the JS functions,
  Kotlin ScheduledExecutor re-arms `nativeTimerFired(id)` through the
  engine-thread queue.
- `capabilities` + `isCapabilityGranted(name)` — deny-by-default allowlist
  read from `alt/app.json` (`network`, `storage`, `events`); every gated
  bridge method re-checks in Kotlin.

Boot order: integrity gate -> descriptor -> native library -> glue ->
`birr-engine.js` -> `alt-app.js` -> `AltApp.mount(birrHost)`; the address bar
drives `AltApp.navigate(url)`; Swing events drive `AltApp.onEvent(json)`.

## Build

```
scripts/vendor-quickjs.sh desktop/src/main/cpp/quickjs   # stage+verify QuickJS (build time)
scripts/stage-desktop-resources.sh                       # stage bundles+corpora+manifest
gradle buildJni          # cmake -> build/jni/<os-arch>/libaltquickjs-desktop.so
gradle jar               # fat jar imuslim-alt-desktop.jar incl. natives/<os>-arch/
gradle headlessSmoke     # boots the real bundles headless and drives every screen
gradle verifyPackagedJar # re-hashes every manifest entry from the built jar
gradle jpackageAll       # linux: jpackage app-image + appimagetool -> AppImage
```

JDK 21 toolchain (jpackage ships with it); cmake >= 3.16 on PATH; on Windows
MinGW-w64 gcc is required (MSVC is not supported by upstream QuickJS).

## Honest verification ladder (0.1.0-alpha-AltEdition desktop)

- Measured locally on linux-x64: JNI .so build, fat jar, headless smoke
  (all 11 screens + storage round-trip + end-to-end navigation to
  https://example.com through the real fetch pipeline), packaged-jar
  integrity re-hash (python + AltPackagedJarVerifier), AppImage assembly
  via appimagetool `--appimage-extract-and-run`.
- NOT verified here: desktop GPU/window behavior on a real X11/Wayland
  session (the sandbox is headless — the smoke drives the real applier
  without showing a window), Windows exe / macOS dmg binaries (produced by
  `.github/workflows/release-desktop.yml` in CI, not faked locally), and no
  claim of distribution-channel testing. See release notes.
