# IMuslim Browser — Edition B (AltNative, Flutter)

Bismillah Ar-Rahman Ar-Raheem. Ash-hadu an laa ilaaha illa-Llah wahdaHu lasharikalaHu, wa ash-hadu anna Muhammadan Abduhu wa Rasooluh. Laa hawla wa laa quwwata illaa biLLAH. Hasbiyallaahu laa ilaaha illaa Huwa, 'alayhi tawakkaltu wa Huwa Rabbul-'Arshil-'Azeem. SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH, Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH. Astaghfirullaaha wa atoobu ilayh.

A Shariah-conscious browser and Islamic suite. **Flutter renders every surface natively** — there is no WebView in this project, by binding law. The BirrBrowserEngine bundle runs inside **flutter_js** (QuickJS on Android/Windows/Linux, JavaScriptCore on iOS/macOS): a standalone JavaScript VM that executes the engine's URL parser, HTML tokenizer/TreeBuilder, fetch pipeline, Hijri/Salah/Qibla computations and corpus search. A JavaScript VM is not a WebView: it renders nothing and has no page chrome of its own.

## The zero mock data law (Law 4, binding)

Every datum shown to the user comes from exactly one of three sources:

1. **The bundled real corpora** — Qur'an Uthmani text, Sahih al-Bukhari, Sahih Muslim, authentic adhkar sets with citations — each sha256-checked against the committed manifest (`assets/corpora/SHA256SUMS`) on every load; a mismatch is a hard error and content is never served with broken provenance.
2. **Computation** — the engine's Hijri (Umm al-Qura with a labeled tabular fallback), Salah (published method table), Qibla (great-circle bearing), URL parsing and page parsing, all inside the VM.
3. **The user's own persisted input** in the single SQLite database (`imuslim_browser.db`).

If a screen cannot produce real content, it shows an honest empty or error state. There are no mock, dummy, or seed values anywhere in the app; no placeholder numbers, no fake lists, no invented texts.

## App surfaces (imuslim://app/<name>)

| Surface | What it does, honestly |
| --- | --- |
| Home (dashboard) | Hijri-first date via `engineBridge.toHijri`, next-iqamah countdown via `computeWithIqamah`, the app grid, live engine status |
| quran | 114 surahs from `chapters.json`, ayat rendered from the real Uthmani text, full-text search, bookmarks |
| hadith | Bukhari (7,589) and Muslim (7,563) records, sections, search, bookmarks |
| adhkar | Morning and evening sets (16 + 18 items, cited), day-persisted counters |
| salah | Engine prayer times, method + Hanafi Asr, per-mosque Iqamah editor, Salah Guard lock |
| calendar | Hijri-first month grid through `fromHijri`/`hijriMonthLength`, source labeled per day |
| qibla | Engine true-north bearing + user-supplied magnetic declination + native compass dial |
| khatm | Madani mushaf (604 pages / 30 juz) progress + Azm Mode with real-date streaks |
| productivity | Todos and notes, persisted in sqflite |
| bookmarks | Saved ayat, surahs, hadith, pages (with history tab) |
| browser | Reader-mode browsing: engine fetch + parse inside the VM, native Flutter rendering, tabs, downloads |
| search | Engine VM corpus scan (measured residency) + labeled in-Dart twin scan + user-triggered reader-mode web search |
| settings | City, method, Hanafi Asr, theme, Ramadan mode, magnetic declination, live integrity report |
| misc | About + the honest ledger in the app |

## Binding laws (docs/ARCHITECTURE-EDITION-B.md is BINDING)

1. No WebView packages or APIs — reader mode only.
2. No React, no web frameworks, no CSS shipped to users.
3. **Zero mock data** (see above).
4. No emoji in code, UI, docs, or commit messages.
5. The protocol adhkar paragraph opens and closes every unit of work, document, and commit message.
6. Git authentication is an ephemeral `http.extraheader` per push command; never persisted.
7. One SQLite store (`imuslim_browser.db`) via sqflite for everything durable (settings, engine KV, khatm, azm, todos, notes, bookmarks, history, iqamah, salah guard, downloads, adhkar counters, mosque profile).
8. The engine (in the VM) is the compute source; the pure-Dart twins in `lib/core` are for tests and an explicitly labeled offline fallback.

## Repository layout

- `lib/engine/` — `engine_host.dart` (the ONE flutter_js VM host: bundle + glue + channels + contract), `engine_bridge.dart` (typed calls + intl bridges), `host_glue.dart` (JS glue: fetch shim, page pipeline, corpus search, `__birrStart` mailbox), `host_bindings.dart` (Dart: httpFetch over platform TLS, sqflite-backed KV, clock, log).
- `lib/state/` — Riverpod providers (`providers.dart`) and the browser tabs state (`browser.dart`).
- `lib/pages/` — one folder per surface with the canonical `index.dart` import point.
- `lib/core/` — pure-Dart twins: Hijri (Umm al-Qura table + tabular), Salah (method table + solar algorithm), Qibla (great-circle), mushaf mapping.
- `lib/data/` — `app_db.dart` (single sqflite store + typed helpers), `corpora_repository.dart` (sha256-gated corpora + search + VM residency), `adhkar_loader.dart`.
- `assets/` — pinned engine bundle (`birr-engine.js`, sha256 in `birr-engine.sha256`), real corpora, authentic adhkar.
- `test/` — `engine_test.dart` + `corpus_test.dart` (CI-run; honest VM skip with a printed reason).
- `tools/verify_engine.py` — the independent python cross-check (53 checks).
- `.github/workflows/` — release pipelines for Android (signed APK), Windows (portable zip), iOS (unsigned fallback), Linux (AppImage), all on pinned Flutter 3.24.0, validated with `yaml.safe_load`.

## Honest ledger

Full detail in `docs/HONESTY-LEDGER.md`; the headline items:

- **No Flutter SDK in the authoring environment.** Compilation, analysis and tests run in CI (GitHub Actions, Flutter 3.24.0 pinned). The tests are CI-run; nothing is claimed to have been executed locally.
- **Android signing** uses the BIRR keystore CI secrets; absent secrets mean an honestly-labeled debug-signing fallback.
- **iOS ships an unsigned `--no-codesign` build** (no signing identity in CI), clearly labeled.
- **Windows/Linux runner scaffolding is generated in CI** by the pinned toolchain (`flutter create --platforms=...`); the repo carries android + ios configuration, `lib/` untouched.
- The engine's measured limitations (IDNA rejection, GET/HEAD/POST policy, in-VM memory-only `StorageArea`) are surfaced verbatim in the UI and recorded in `docs/ENGINE-INTEGRATION.md` §8.

## Verification numbers (real, cross-checked; full detail in docs/VERIFICATION.md)

- Qibla bearing from Lagos (6.5244 N, 3.3792 E): **63.32961134253236 degrees true north** — engine (bun), `tools/verify_engine.py` (python) and the Dart twin agree exactly. A rough "57–58 degrees" estimate sometimes quoted is not the correct great-circle bearing for these coordinates.
- Salah Lagos MWL 2025-01-01 (UTC+1): Fajr 05:43, Sunrise 06:58, Dhuhr 12:50, Asr 16:12 (17:04 Hanafi), Maghrib 18:43, Isha 19:53 — minutes 343/418/770/972/1123/1193, identical across the engine, python, and the Dart twin.
- Hijri: 2025-01-01 = 1 Rajab 1446 AH (Umm al-Qura, verified in the engine repository), round-trips exactly; 5000-day sweep has 0 failures; tabular fallback labeled outside 1343–1500 AH.
- Corpora: 114 surahs, 6,236 ayat; Bukhari 7,589 records / 98 sections; Muslim 7,563 records / 57 sections; manifest sha256 re-verified byte-for-byte by `tools/verify_engine.py` (53/53 checks pass, run recorded 2026-12-03 UTC).
- Engine bundle: 674,565 bytes, sha256 `bf04ed26457d3146205d6c1f555a0601973faf2f844e932e8a1043438b6b9f19`.

## Running

Everything builds in CI (`.github/workflows/`). With a local Flutter 3.24 SDK:

```bash
flutter pub get
flutter test
flutter build apk --release        # Android
flutter build windows --release    # Windows (scaffold: flutter create --platforms=windows .)
flutter build ios --release --no-codesign
flutter build linux --release      # Linux (scaffold: flutter create --platforms=linux .)
python3 tools/verify_engine.py     # the python cross-check (53 checks)
```

This repository itself was developed without a local SDK — see the honest ledger above.

Astaghfirullaaha wa atoobu ilayh.
