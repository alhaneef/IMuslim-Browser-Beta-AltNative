# Honest Ledger — Edition B (AltNative)

Bismillah Ar-Rahman Ar-Raheem. Ash-hadu an laa ilaaha illa-Llah wahdaHu lasharikalaHu, wa ash-hadu anna Muhammadan Abduhu wa Rasooluh. Laa hawla wa laa quwwata illaa biLLAH. Hasbiyallaahu laa ilaaha illaa Huwa, 'alayhi tawakkaltu wa Huwa Rabbul-'Arshil-'Azeem. SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH, Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH. Astaghfirullaaha wa atoobu ilayh.

This ledger lists every capability of this repository that exists ONLY in CI, every honest fallback, and every known limitation. Nothing in the app or docs implies any of these silently (Law 10).

## 1. CI-only capabilities (not available in the authoring sandbox)

1. **No Flutter SDK in the authoring sandbox.** All Dart compilation, analysis (`flutter analyze`), and test execution (`flutter test`) run in GitHub Actions on the pinned Flutter 3.24.0 toolchain (`subosito/flutter-action`, stable channel). The sources are written and hand-reviewed in the sandbox; the compiler is the authority and it runs in CI. `test/engine_test.dart` and `test/corpus_test.dart` are CI-run tests; the authoring environment has never executed them.
2. **Signed Android APK.** Produced by `.github/workflows/release-android.yml` from the secrets `BIRR_KEYSTORE_BASE64`, `BIRR_KEYSTORE_PASSWORD`, `BIRR_KEY_ALIAS`, `BIRR_KEY_PASSWORD`. When the secrets are absent the build falls back to the debug key (per `android/app/build.gradle`) and the workflow step summary states plainly that the APK is NOT release-signed.
3. **Windows portable zip.** Produced by `.github/workflows/release-windows.yml` (`flutter build windows --release`, zipped with measured sha256). The Windows runner scaffolding (`windows/` directory) does not exist in the repository and is generated in CI by the pinned toolchain via `flutter create --platforms=windows .` — this is stated in the workflow, and existing files are never overwritten by it.
4. **iOS build — unsigned fallback.** Produced by `.github/workflows/release-ios.yml` on macOS. CI has no Apple signing identity, so the workflow builds `flutter build ios --release --no-codesign` and ships the zip of `Runner.app` explicitly labeled "unsigned"; it must be signed before installation on a device. The `ios/ExportOptions.plist` in the repo targets ad-hoc distribution for the future signed path.
5. **Linux AppImage.** Produced by `.github/workflows/release-linux.yml` (`flutter build linux --release`, packaged with `appimagetool`). The Linux runner scaffolding is likewise generated in CI by the pinned toolchain (`flutter create --platforms=linux .`); `linux/icon.png` (a real 128x128 PNG, sha256 recorded in the repository) is committed and used by the AppDir.
6. **Installables and SHA256SUMS are never stored in this repository** — they are workflow artifacts and (on `v*` tags) GitHub Release assets with their measured hashes.

## 2. Honest fallbacks inside the app (by design, surfaced in the UI)

1. **Corpus residency in the VM is best-effort.** The Qur'an and hadith corpora are uploaded into the engine VM (chunked) for the engine-hosted search; if that upload fails, the readers keep working from the Dart-side data and the search screen reports residency from `__birrCorpusState()` so the user always knows what is loaded.
2. **Hijri outside the Umm al-Qura range (1343–1500 AH) uses the tabular arithmetical calendar and labels the source per day** (`source: 'umm-al-qura' | 'tabular-arithmetical'` shown in the calendar UI). The engine is the compute source; the pure-Dart twin exists for tests and an explicitly labeled offline fallback only.
3. **Salah Guard never silently unlocks.** If the engine cannot compute times, the browser chrome keeps its last guard state instead of unlocking, and the user is pointed at the Salah screen.
4. **Honest empty/error states everywhere.** If a screen cannot produce real content (missing data, failed fetch, VM boot failure), it shows an empty or error state with the real error text — never invented content (Law 4).
5. **Typed engine errors surface verbatim**, including `UrlParseError` with `code: 'IDNA_UNIMPLEMENTED'` for non-ASCII hosts ("non-ASCII domain not supported by the engine yet") — no substitute parser is ever used.

## 3. Known limitations (measured, not hidden)

1. The engine's `StorageArea` inside the VM reports backend `'memory'`; durable persistence flows through the sqflite host binding (`engine_kv` table of the single app database) — measured, documented in docs/ENGINE-INTEGRATION.md §4/§8.
2. The engine's `bfetch` allows only GET/HEAD/POST; other methods are rejected by the engine and the UI shows the typed error.
3. Non-ASCII (IDNA) hostnames are rejected by the engine with a typed error; internationalized domains cannot be opened yet.
4. The VM holds about 20 MB of corpus JSON for search residency; on very low-RAM devices this is an honest, known cost reported in the UI.
5. Some committed hadith records have empty text fields (9 in Bukhari, 203 in Muslim, measured): they are kept as-is, skipped by search, and never padded with invented text.
6. The magnetic declination used for the magnetic qibla bearing is supplied by the user from a real source (e.g., NOAA WMM); the app does not invent one (the field defaults to 0 and says so).

## 4. Token hygiene (Law 7)

Git remote authentication uses an ephemeral `http.extraheader` passed only on individual `git push`/`git ls-remote` command lines. The token is never committed, never written to any file or git config, and never echoed into logs.

Astaghfirullaaha wa atoobu ilayh.
