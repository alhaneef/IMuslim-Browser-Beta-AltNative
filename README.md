# IMuslim Browser — Edition B (AltNative, Flutter)

Bismillah Ar-Rahman Ar-Raheem. Ash-hadu an laa ilaaha illa-Llah wahdaHu lasharikalaHu, wa ash-hadu anna Muhammadan Abduhu wa Rasooluh. Laa hawla wa laa quwwata illaa biLLAH. Hasbiyallaahu laa ilaaha illaa Huwa, 'alayhi tawakkaltu wa Huwa Rabbul-'Arshil-'Azeem. SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH, Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH. Astaghfirullaaha wa atoobu ilayh.

A Shariah-conscious mobile browser and Islamic productivity suite. **Flutter renders every surface natively** — there is no WebView in this project, by binding law. The BirrBrowserEngine bundle runs inside **flutter_js** (QuickJS on Android/Windows/Linux, JavaScriptCore on iOS/macOS): a standalone JavaScript VM that executes the engine's URL parser, HTML tokenizer/TreeBuilder, fetch pipeline, Hijri/Salah/Qibla computations and corpus search. A JavaScript VM is not a WebView: it renders nothing and has no page chrome of its own.

## Binding laws (enforced; see docs/ARCHITECTURE-EDITION-B.md)

1. No webview packages. No `webview_flutter`, no `flutter_inappwebview`, no platform WebView API. Browsing is "reader mode": the engine fetches and parses pages inside the VM; Flutter widgets render the extracted text natively.
2. No React. No web frameworks anywhere.
3. No mock data, no dummy data, no seeded fake content. Qur'an and Hadith come from the bundled real corpora (sha256-pinned at `assets/corpora/SHA256SUMS`); Hijri/Salah/Qibla are computed by the engine (cross-checked in tests); user data lives in the app's own SQLite store.
4. No emoji anywhere (code, UI, docs, commit messages).
5. The protocol adhkar paragraph opens and closes every unit of work, every document, and every commit message.
6. Git authentication uses an ephemeral `http.extraheader` on each push command only; the token is never written to any file, config, or log in this repository.
7. Storage is sqflite (one SQLite database). Nothing pretends to be durable that is not.

## What is inside

- `lib/engine/` — the engine VM host (`engine_host.dart`), the JS glue installed into the VM (`host_glue.dart`), the typed Dart bridge (`engine_bridge.dart`), and the Dart-side host bindings: `httpFetch` via `dart:io HttpClient` with the platform TLS stack, durable KV via sqflite, `now`, `log`.
- `lib/core/` — pure-Dart twins of the engine's intl algorithms (Hijri Umm al-Qura table, Salah, Qibla). They exist for cross-verification (tests) and a clearly-labeled offline fallback; the UI never presents twin output as engine output.
- `lib/data/` — the sqflite store (`app_db.dart`), corpora repository with integrity checks, bundled adhkar loader.
- `lib/pages/` — Qur'an reader, Hadith library, Adhkar with counters, Salah with Iqamah editor and Salah Guard, Khatm tracker and Azm Mode, Hijri-first calendar, Qibla compass, Productivity (todos + notes), Bookmarks/History, Shariah-conscious search, and the browser chrome (tabs, omnibox, downloads).
- `assets/` — the real corpora, the engine bundle (`birr-engine.js`, sha256 recorded at `assets/engine/birr-engine.sha256`), and the authentic adhkar sets with full citations.
- `test/` — corpus integrity, engine bundle identity, Hijri/Salah/Qibla verification against documented, independently cross-checked numbers.
- `.github/workflows/` — CI that builds every installable (Android APK, Windows portable zip, Linux AppImage, iOS archive) on pinned Flutter 3.24.0.

## Honest ledger

- **No local Flutter SDK was used to develop this repository.** There is no Flutter toolchain in the development environment; every installable and every test run is produced by CI (GitHub Actions, `subosito/flutter-action` pinned to 3.24.0). Dart sources are written with care and reviewed by hand; the compiler and analyzer run in CI, not locally.
- The iOS workflow attempts `flutter build ipa` and falls back to an unsigned `xcarchive` when no signing identity exists; this is documented in the workflow and in docs/HONESTY-LEDGER.md, not hidden.
- Android release builds sign from CI secrets (`BIRR_KEYSTORE_BASE64`, `BIRR_KEYSTORE_PASSWORD`, `BIRR_KEY_ALIAS`, `BIRR_KEY_PASSWORD`); with no secrets present the build falls back to the debug key so the APK still installs, and the workflow says so in its summary.
- Windows artifact is a portable zip (installer signing is optional and only runs when a certificate secret exists).

## Verification numbers (real, cross-checked; full detail in docs/VERIFICATION.md)

- Qibla bearing from Lagos (6.5244 N, 3.3792 E): **63.32961134253236 degrees true north** (engine `qiblaBearing`, independently re-computed in python — note this is the real great-circle value; a rough "57-58 degrees" estimate sometimes quoted is not correct for these coordinates).
- Salah times for Lagos, MWL, 2025-01-01 (Africa/Lagos, UTC+1): Fajr 05:43, Sunrise 06:58, Dhuhr 12:50, Asr 16:12, Maghrib 18:43, Isha 19:53.
- Hijri: 2025-01-01 = 1 Rajab 1446 AH (Umm al-Qura), round-trips exactly through `fromHijri(1446, 7, 1)`.
- Corpora: 114 surahs; 6,236 ayat counted from the bundled `uthmani.json`; Bukhari 7,589 records; Muslim 7,563 records (counts from the real files, asserted in tests).
- Engine bundle sha256: `bf04ed26457d3146205d6c1f555a0601973faf2f844e932e8a1043438b6b9f19` (674,565 bytes).

## Running

Everything builds in CI (see `.github/workflows/`). With a local Flutter 3.24 SDK: `flutter pub get`, `flutter test`, then `flutter build apk --release` and so on. This repository itself was developed without a local SDK — see the honest ledger above.

Astaghfirullaaha wa atoobu ilayh.
