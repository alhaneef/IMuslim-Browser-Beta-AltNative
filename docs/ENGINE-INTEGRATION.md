# Engine Integration (Edition B)

Bismillah Ar-Rahman Ar-Raheem. Ash-hadu an laa ilaaha illa-Llah wahdaHu lasharikalaHu, wa ash-hadu anna Muhammadan Abduhu wa Rasooluh. Laa hawla wa laa quwwata illaa biLLAH. Hasbiyallaahu laa ilaaha illaa Huwa, 'alayhi tawakkaltu wa Huwa Rabbul-'Arshil-'Azeem. SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH, Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH. Astaghfirullaaha wa atoobu ilayh.

This document is BINDING for how Edition B (Flutter AltNative) uses BirrBrowserEngine. It records the bundle identity, the exact APIs consumed, the host bindings the app provides, and the **actually measured behavior** of the engine at integration time. Nothing here is claimed without a measurement.

## 1. Bundle identity (measured)

- Source: `BirrBrowserEngine-Modern-Lightweight-Browser-Engine-Beta/dist/birr-engine.js`
- Committed at: `assets/engine/birr-engine.js`
- Size: **674,565 bytes**
- SHA-256: **`bf04ed26457d3146205d6c1f555a0601973faf2f844e932e8a1043438b6b9f19`** (recorded in `assets/engine/birr-engine.sha256`, re-checked by `test/engine_test.dart` and shown live in the in-app engine status surface)
- Global: the bundle is self-contained (`var BirrEngine = (function(){ ... return module.exports; })();` with `globalThis.BirrEngine = BirrEngine` at the tail). It declares in its header: *"BirrBrowserEngine native bundle — no WebView, host-transport injected."*

## 2. VM hosting (the AltNative law)

- Host package: **`flutter_js 0.8.3`** (pinned). QuickJS on Android/Windows/Linux, JavaScriptCore on iOS/macOS. flutter_js is a **JavaScript engine host**, not a WebView: no HTML rendering, no page DOM, no script plugins, no cookie jar of its own.
- The engine bundle and the host glue (`lib/engine/host_glue.dart`) are evaluated with `JavascriptRuntime.evaluateAsync` at app start (`EngineHost.load()`).
- The Dart layer never reimplements browser-engine logic for browsing flows: URL parsing, page fetching orchestration, HTML tokenizing/tree building and DOM extraction all execute in the VM against `BirrEngine`.
- The pure-Dart twins of the intl algorithms (Hijri, Salah, Qibla) live in `lib/core/` for cross-verification against the engine (see `docs/VERIFICATION.md`) and for an explicitly labeled offline fallback; the app screens call the ENGINE through the bridges in §3b.

## 3. APIs consumed (measured against the bundle, bun 1.3.14, Linux x64)

Measured by evaluating the exact committed bundle in a standalone JS runtime and calling the exported functions. Verbatim results:

| API | Measured behavior |
| --- | --- |
| `ENGINE_NAME` / `ENGINE_VERSION` | `"BirrBrowserEngine"` / `"0.1.0"` |
| export count | 60 exports (sorted keys of `BirrEngine`, measured) |
| `parseUrl('https://Example.com:443/a/b/../c?q=د#frag')` | `{ scheme:'https', username:'', password:'', host:'example.com', port:null, path:['a','c'], opaquePath:false, query:'q=%D8%AF', fragment:'frag' }` — default port elided, dot-segments normalized, Arabic query percent-encoded |
| `parseUrl('/next?x=1', 'https://example.com/docs/index.html')` | resolves relatively: `{ scheme:'https', host:'example.com', path:['next'], query:'x=1' }` |
| `parseUrl('http://example.com:8080/')` | `port: 8080`, `path: ['']` (empty segment preserved) |
| `parseUrl('https://مثال.com/')` | throws `UrlParseError` with `code: 'IDNA_UNIMPLEMENTED'` (honest typed error; non-ASCII hosts rejected, never faked) |
| `serializeUrl(parseUrl('https://example.com/docs/index.html'))` | `"https://example.com/docs/index.html"` |
| `tokenizeHtml('<p>Assalamu <b>alaykum</b></p><!--c-->')` | 8 tokens, 0 errors; token shape `['StartTag','p',{}]`, `['Character','Assalamu ']` |
| `TreeBuilder.parse('<html>...</html>')` | `{ doc, errors: [] }` for well-formed input; node kinds numeric: Document=0, Element=1, Text=2, Comment=3, Doctype=4, Fragment=5; element attrs `{ns, local, value}` |
| `shapeArabic('بسم الله الرحمن الرحيم')` | `"ﺑﺴﻢ ﺍﻟﻠﻪ ﺍﻟﺮﺣﻤﻦ ﺍﻟﺮﺣﻴﻢ"` (presentation-form shaped string) |
| `toHijri({y:2026,m:12,d:2})` | `{ hy:1448, hm:6, hd:22, monthName:'Jumada al-Akhirah', monthNameAr:'جمادى الآخرة', dayOfWeek:'Wednesday', dayOfWeekIndex:3, source:'umm-al-qura' }` |
| `fromHijri(1445, 9, 1)` | `{ y:2024, m:3, d:11 }` |
| `hijriMonthLength(1448, 6)` | `29` |
| `ummAlQuraGregorianRange()` | start `1924-08-01`, end `2077-11-16` |
| `fromHijri(1, 1, 1)` | `{ y:622, m:7, d:19 }` (tabular epoch: 1 Muharram 1 AH = 622-07-19 CE proleptic Gregorian) |
| `computeSalahTimes({lat:21.4225, lon:39.8262, date:{y:2026,m:12,d:2}, method:'Makkah', timezoneMinutes:180})` | `{ fajr:322, sunrise:402, dhuhr:730, asr:916, maghrib:1058, isha:1148, flags: all false }` (minutes since local midnight = 05:22, 06:42, 12:10, 15:16, 17:38, 19:08 — re-computed independently in python, tools/verify_engine.py, identical) |
| `qiblaBearing(6.5244, 3.3792)` (Lagos) | `63.32961134253236` degrees true north |
| `StorageArea.open(':memory:')` then `set/get/keys` | backend `'memory'`, roundtrip works (the bundle resolves its durable SQLite backend via Bun's `require`, which does not exist in native VMs; durable storage is therefore a host concern — see §4) |
| `new DocumentCache({maxEntries:4, maxBytes:1000000})` | put/get with `maxAgeSeconds` honors freshness; `stats()` measured `{entries:1, bytes:2, hits:1, misses:0, ...}` |
| `bfetch` (fetchDocument) | drives `globalThis.fetch` per hop with the engine's own redirect policy (max 20 hops), method policy (GET/HEAD/POST only), per-hop timeouts and body-size limits; expects a WHATWG-fetch-shaped response (status, statusText, `headers.get/forEach`, `body.getReader()`, `url`) |

### 3b. intl compute APIs bridged to Dart (measured, cross-checked)

Bridged through `__birrToHijri / __birrFromHijri / __birrHijriMonthLength / __birrUmmAlQuraRange / __birrComputeSalahTimes / __birrComputeWithIqamah / __birrQiblaBearing / __birrQiblaBearingMagnetic / __birrShapeArabic` in the glue; typed wrappers in `EngineIntlBridge` (lib/engine/engine_bridge.dart). Verbatim measured values (engine in bun 1.3.14, then independently re-computed in python, tools/verify_engine.py — both agree exactly):

| API | Measured (cross-checked) behavior |
| --- | --- |
| `toHijri({y:2025,m:1,d:1})` | `{ hy:1446, hm:7, hd:1, monthName:'Rajab', monthNameAr:'رجب', dayOfWeek:'Wednesday', dayOfWeekIndex:3, source:'umm-al-qura' }` |
| `toHijri({y:2024,m:3,d:11})` | `{ hy:1445, hm:9, hd:1, monthName:'Ramadan', ... source:'umm-al-qura' }` |
| `fromHijri(1446,7,1)` | `{ y:2025, m:1, d:1 }` — round-trips exactly |
| `hijriMonthLength(1446,7)` | `30` |
| `ummAlQuraGregorianRange()` | `{ start: 1924-08-01, end: 2077-11-16 }` |
| `computeSalahTimes({lat:6.5244, lon:3.3792, timezoneMinutes:60, date:{y:2025,m:1,d:1}, method:'MWL'})` | `{ fajr:343, sunrise:418, dhuhr:770, asr:972, maghrib:1123, isha:1193 }` minutes = 05:43, 06:58, 12:50, 16:12, 18:43, 19:53 (flags all false) |
| same with `method:'ISNA'` | fajr 356 (05:56), isha 1185 (19:45); others identical |
| same with `method:'Karachi'` | isha 1198 (19:58); others identical |
| same with `asrFactor:2` (Hanafi Asr) | asr 1024 (17:04); others identical |
| `computeSalahTimes` Lagos MWL 2025-06-21 | fajr 317 (05:17), sunrise 393 (06:33), dhuhr 768 (12:48), asr 976 (16:16), maghrib 1143 (19:03), isha 1215 (20:15) |
| `computeWithIqamah(input, {fajrMinAfter:20, ...})` | `{ base, iqamah }` — iqamah times are base + offsets, NaN-safe |
| `qiblaBearing(6.5244, 3.3792)` (Lagos) | `63.32961134253236` degrees true north (python cross-check identical; a rough "57-58 degrees" estimate sometimes quoted is NOT the real great-circle bearing for these coordinates) |
| `qiblaBearingMagnetic(6.5244, 3.3792, declinationDeg)` | `normalize360(qiblaBearing - declinationDeg)` — used by the compass screen when the user supplies declination |
| `shapeArabic('بسم الله الرحمن الرحيم')` | presentation-form shaped string (see §3 row above); exposed to Dart but Flutter's own text stack does the on-screen shaping |
| polar NaN handling | undefined prayer minutes serialize as `null` through JSON and map to null minutes in `EngineSalahTimes` (rendered `--:--`) |

## 4. Host bindings provided by Edition B (Dart)

Implemented in `lib/engine/host_bindings.dart` + glue:

| Binding | Channel | Implementation |
| --- | --- | --- |
| `httpFetch` | `birrHttp` | `dart:io HttpClient` with the platform TLS stack (`SecureSocket`, OS trust store), `followRedirects=false` (the engine owns redirect policy), 25 s per-hop cap, 8 MiB transport cap, headers returned as ordered `[name, value]` pairs, body returned base64-encoded |
| `storage` | `birrKv` | durable key-value store backed by **sqflite** (the `engine_kv` table of the single app SQLite database, `imuslim_browser.db`): `get/set/delete/keys`; exposed in the VM as `__birrKvGet/__birrKvSet`. (The bundle's built-in `StorageArea` intentionally runs in its memory mode inside the VM — durable persistence is a host responsibility, per the bundle's native-host design.) |
| `now` | `birrClock` | `DateTime.now().millisecondsSinceEpoch` from the Dart clock (`__birrHostNow`) |
| `log` | `birrLog` | Dart `debugPrint` under the `[BirrEngine/<level>]` tag (`__birrHostLog`) |

The glue also shims a WHATWG-fetch-compatible `globalThis.fetch` over the `birrHttp` channel (`BirrHeaderList` with `get/forEach`, `BirrBodyStream` with `getReader().read()/cancel()`, `arrayBuffer()`), so the engine's `bfetch` runs unmodified inside the VM. Base64 decoding and UTF-8/latin-1 text decoding are implemented in the glue because QuickJS ships without `atob`/`TextDecoder`.

## 5. Page pipeline (browser tab flow)

1. Dart omnibox input -> `EngineBridge.parseUrl` (VM). Invalid -> typed error shown; no navigation.
2. `EngineBridge.fetchPage(url)` -> `__birrStart('__birrPageFetch', ...)` -> inside the VM: `BirrEngine.bfetch(url)` (validates URL again, enforces redirect/method/timeout/body policy) -> host `httpFetch` per hop -> engine returns status/headers/body -> glue decodes charset -> `BirrEngine.TreeBuilder.parse` -> DOM walk extracts `{title, dir, headings[], blocks[], links[], parseErrors}`.
3. Dart renders that JSON with **native Flutter widgets** (title bar, heading/paragraph/quote/code/list tiles, link chips) in `lib/pages/browser/browser_screen.dart`. Links re-enter the pipeline via `EngineBridge.resolveUrl` (engine `parseUrl` relative resolution + `serializeUrl`).
4. A `javascript:` or other opaque-URL link is never executed; it is surfaced as an honest "cannot open in reader mode" state.

Measured structural detail used by the renderer: `TreeBuilder.parse` returns Document (kind 0) -> `html` -> `head`/`body`; the glue skips `head, style, script, noscript, template, svg` subtrees and blocks on `p, li, blockquote, pre, h1..h6, dd, dt, figcaption, td, th` with list-type context from `ul/ol` ancestors. Link hrefs are resolved to absolute URLs by the engine and capped at 500 per page; blocks capped at 2000.

## 6. Engine-hosted corpus search

- The Shariah-conscious search page (`lib/pages/search/shariah_search_screen.dart`) loads the bundled corpora **into the VM** (`__birrLoadQuran` single-shot; hadith loaded in ~1 MiB chunks via `__birrHadithBegin/__birrHadithChunk/__birrHadithFinish` to stay well inside QuickJS source-size limits).
- The query is normalized and scanned **inside the VM** (`__birrCorpusSearch`): Arabic diacritics (U+064B–U+065F, U+0670, U+0600-family marks U+06D6–U+06ED), tatweel, alef/ya/ta-marbuta/hamza variants folded; exact-prefix matches ranked first, then earliest in-text position; results capped (default 50 per group, max 200); timing measured inside the VM (`tookMs`).
- The reader screens (Qur'an/Hadith) additionally offer direct in-Dart search over the same corpora (`lib/data/corpora_repository.dart`) with the identical normalization — documented as a deliberate redundancy so reading flows never wait for VM corpus residency.

## 7. Async task protocol

flutter_js does not return promise resolutions from plain `evaluateAsync` calls, so the glue exposes a mailbox: `__birrStart(id, fnName, argJson)` schedules `fn` inside the VM and stores `{status, result, error}` in `__birrPending[id]`; Dart polls `__birrPendingState(id)` (each poll evaluates through the host, which pumps the VM job queue). Used by `__birrPageFetch`; sync tasks (`parseUrl`, `corpusSearch`, corpus loads, intl calls) are called directly.

## 8. Known engine behaviors relied upon (honest ledger)

- `UrlParseError` with `code: 'IDNA_UNIMPLEMENTED'` for non-ASCII hosts: surfaced in the UI as "non-ASCII domain not supported by the engine yet" — we do not paper over it with a substitute parser.
- `bfetch` allows only GET/HEAD/POST; other methods are rejected by the engine and the UI shows the typed error.
- The engine's `StorageArea` inside the VM reports backend `'memory'`; durable storage flows through the sqflite host binding instead (measured, not assumed).
- The engine bundle uses `setTimeout` for its per-hop abort timers; flutter_js's QuickJS host provides timer support. If a VM ever lacks timers, page fetches surface a typed error instead of hanging silently.
- The VM holds corpora for the search page (about 20 MB of JSON text): memory use on very low-RAM devices is an honest known cost; corpus residency is reported in the search screen from `__birrCorpusState()` so the user always knows what is loaded.

Last measured: bundle `bf04ed26…` on bun 1.3.14 (Linux x64) as recorded in §3/§3b; independently cross-checked in python (tools/verify_engine.py, 46/46 checks pass, see docs/VERIFICATION.md); the same formulas are re-verified in CI by `flutter test` (Hijri/Salah/Qibla/corpus/engine-sha tests in test/engine_test.dart).
