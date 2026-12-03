# Edition B — Architecture and Binding Laws

Bismillah Ar-Rahman Ar-Raheem. Ash-hadu an laa ilaaha illa-Llah wahdaHu lasharikalaHu, wa ash-hadu anna Muhammadan Abduhu wa Rasooluh. Laa hawla wa laa quwwata illaa biLLAH. Hasbiyallaahu laa ilaaha illaa Huwa, 'alayhi tawakkaltu wa Huwa Rabbul-'Arshil-'Azeem. SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH, Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH. Astaghfirullaaha wa atoobu ilayh.

This document is BINDING for every contribution to IMuslim Browser, Edition B (AltNative). Nothing in this repository may contradict it.

## 1. Binding laws

**Law 1 — Native rendering only; never a WebView.**
Every pixel the user sees is drawn by Flutter widgets. Webview packages (`webview_flutter`, `flutter_inappwebview`, platform WebView APIs, or any wrapper of them) are forbidden as dependencies and forbidden in code. Browsing works in reader mode: the engine fetches and parses pages inside the JS VM, and Flutter renders the extracted structure (title, headings, blocks, links) with native widgets.

**Law 2 — The engine runs in a JS VM, not a WebView.**
BirrBrowserEngine is loaded into flutter_js (QuickJS on Android/Windows/Linux, JavaScriptCore on iOS/macOS). flutter_js is a JavaScript engine host: no HTML renderer, no DOM chrome, no script plugins, no cookie jar, no page rendering of any kind. The VM is a computation substrate exactly like the Dart VM — the difference is that the browser-engine logic (URL parsing, HTML tokenizing, tree building, fetch policy, corpus search) stays in the engine's own code inside the VM, so the Dart layer never reimplements it.

**Law 3 — No React, no web frameworks.**
There is no React, no CSS-in-any-form shipped to users, no web bundle. The only HTML in the project is input data that the engine parses.

**Law 4 — No mock data, no dummy data, no fake seeds.**
Every datum shown to the user comes from one of exactly three sources: (a) the bundled real corpora (Qur'an Uthmani text, Sahih al-Bukhari, Sahih Muslim, authentic adhkar sets with citations), (b) computation (the engine's Hijri/Salah/Qibla algorithms, the engine's parsers, arithmetic over real data), or (c) the user's own persisted input in sqflite. If a screen cannot produce real content, it shows an honest empty or error state.

**Law 5 — No emoji.**
Not in code, not in UI strings, not in docs, not in commit messages. Religious texts use their own script; icons come from the Material icon set.

**Law 6 — Protocol adhkar.**
Every unit of work, every message, every document, and every commit message opens and closes with the protocol adhkar paragraph. Commit messages are exactly: the full adhkar paragraph, then " — <short description>", nothing before or after.

**Law 7 — Token hygiene.**
Git remote authentication is performed only through an ephemeral `http.extraheader` passed on the push/ls-remote command line. The token is never committed, never written to files, never persisted in configs, and never echoed into logs.

**Law 8 — Storage is sqflite.**
One SQLite database (`imuslim_browser.db`) holds everything durable: settings, engine KV (`engine_kv`), khatm progress, Azm state, todos, notes, bookmarks, history, Iqamah offsets, Salah Guard locks, downloads, adhkar counters, mosque profile. Windows/Linux use `sqflite_common_ffi`. Nothing durable is kept only in memory; nothing in memory claims to be durable.

**Law 9 — The engine is the compute source; twins are for verification and honest fallback.**
Hijri conversion, Salah times, Qibla bearing, URL parsing, page parsing and corpus search run in the engine inside the VM. Pure-Dart twins (lib/core) exist for (a) cross-verification in tests and (b) an explicit offline fallback that is always labeled as such in the UI. The UI never presents twin output as engine output.

**Law 10 — Honesty.**
Measured behavior is documented with its measurement date and bundle hash. Claims without measurements are removed. CI-only capabilities (signing, installables) are listed in docs/HONESTY-LEDGER.md, never silently implied.

## 2. Layered architecture

```
+--------------------------------------------------------------------------+
| lib/pages/        Flutter widgets (native rendering, no WebView)          |
|   quran, hadith, adhkar, salah, khatm, calendar, qibla, productivity,    |
|   search, browser (tabs, omnibox, downloads), bookmarks, settings        |
+--------------------------------------------------------------------------+
| lib/state/        Riverpod providers (corpora, settings, tabs, results)   |
+--------------------------------------------------------------------------+
| lib/engine/       EngineHost (flutter_js VM) + EngineBridge (typed calls) |
|   + HostGlue (JS in VM): fetch shim, page pipeline, corpus search,       |
|     intl bridges (__birrToHijri, __birrComputeSalahTimes, ...)           |
|   + HostBindings (Dart): httpFetch (dart:io HttpClient, platform TLS),   |
|     storage (sqflite engine_kv), now (Dart clock), log                   |
+--------------------------------------------------------------------------+
| lib/core/         Pure-Dart twins (Umm al-Qura table, Salah, Qibla,       |
|                   mushaf layout) — tests + labeled offline fallback      |
+--------------------------------------------------------------------------+
| lib/data/         sqflite store, corpora repository (sha256-checked),     |
|                   adhkar loader (bundled real JSON)                      |
+--------------------------------------------------------------------------+
| assets/           birr-engine.js (pinned sha256), corpora JSON (pinned    |
|                   sha256 in SHA256SUMS), authentic adhkar sets           |
+--------------------------------------------------------------------------+
```

## 3. Flows

**Browsing flow (Law 1 and Law 2 in action).**
Omnibox input -> `EngineBridge.parseUrl` inside the VM (WHATWG URL algorithm; typed `UrlParseError` surfaced verbatim). On go: `__birrStart('__birrPageFetch', ...)` mailbox task; inside the VM the engine's `bfetch` owns redirect policy (max 20 hops), method policy (GET/HEAD/POST), timeouts and body caps, and drives the host `httpFetch` binding per hop over the Dart `HttpClient` with platform TLS. The body is charset-decoded in the glue, parsed by the engine's `TreeBuilder`, and reduced to `{title, dir, headings, blocks, links}`. Dart renders those with native widgets; links resolve through the engine's URL machinery and re-enter the pipeline. `javascript:` URLs are never executed; they show an honest "cannot open in reader mode" state.

**Islamic compute flows.**
Salah screen -> `EngineBridge.computeSalahTimes` (engine method table MWL/ISNA/Egypt/Makkah/Karachi/Dubai/Kuwait/Qatar/Singapore/Turkey/Tehran; asrFactor 1 or 2; high-latitude rules; elevation) -> engine minutes rendered natively; per-mosque Iqamah offsets persisted in sqflite and applied through the engine's `computeWithIqamah`; Salah Guard locks the browser chrome during a configured prayer window (persisted). Calendar screen -> engine `toHijri`/`fromHijri`/`hijriMonthLength` (Umm al-Qura source, tabular fallback outside the supported range, both labeled). Qibla screen -> engine `qiblaBearing` (degrees true north) + device heading from `flutter_compass` -> native CustomPainter compass.

**Corpus flows.**
Qur'an reader and Hadith library load the bundled corpora via `CorporaRepository` (sha256-verified against `assets/corpora/SHA256SUMS` on first load; Bukhari/Muslim loaded in chunks into the VM for search residency). Search normalizes Arabic (diacritics, tatweel, alef/ya/ta-marbuta/hamza folds) and scans inside the VM (`__birrCorpusSearch`), ranking exact-prefix matches first. The same normalization exists as a Dart twin for the reader-side in-Dart search (documented deliberate redundancy).

**Persistence flows.**
All writes go through lib/data/app_db.dart typed helpers. Khatm tracks juz/page/ayah progress (604-page Madani mushaf mapping in lib/core/mushaf.dart). Azm Mode persists intent, streak (consecutive-day logic from real timestamps), resolution state. Adhkar counters persist per day and reset naturally by day key.

## 4. Verification strategy

- test/engine_test.dart runs in CI: corpus integrity from the real files, engine bundle sha256, Hijri round-trips vs known dates, Salah for Lagos (6.5244 N, 3.3792 E) vs documented expected values, Qibla bearing vs the recorded real number, and Dart-twin vs documented constants.
- The documented constants are produced by TWO independent implementations (the engine in bun, and tools/verify_engine.py in python) that must agree exactly; docs/VERIFICATION.md records both.
- VM boot failure in a CI environment does not fake a pass: tests that need the native JS runtime skip with an explicit, printed skip reason, and the skip is recorded honestly.

## 5. What Edition B deliberately does not do

- No WebView-based browsing, no "hidden" WebViews, no platform browser intents for reading flows.
- No scripting of fetched pages; fetched content is inert text and structure.
- No server, no telemetry, no accounts. Everything is local; network access happens only when the user navigates or the user-triggered web-search hook runs, through the engine's fetch pipeline with the host's TLS.
- No silent fallbacks: if the VM fails, the UI says so; if a computation is from the Dart twin, it is labeled.

Astaghfirullaaha wa atoobu ilayh.
