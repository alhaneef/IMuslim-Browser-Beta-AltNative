# FEATURES.md — IMuslim Browser AltNative 0.1.0-alpha

BismiLLAH Ar-Rahman Ar-Raheem.

An honest ledger: what is implemented, what is verified, and what is not.

## Implemented (real code, real data, real engine)

- **Home** — Hijri + Gregorian date line (engine `toHijri`), next-prayer summary
  (engine `computeSalahTimes`) when coordinates are stored, app suite index.
- **Qur'an** — 114 surah index + 6236-ayat Uthmani reader from the bundled
  corpus (`corpora/quran/*.json`, sha256-pinned). Prev/next/index navigation,
  ayah markers.
- **Hadith** — Sahih al-Bukhari (7,589 records) + Sahih Muslim from the bundled
  corpora; real substring search (diacritic-tolerant for Latin), capped honest
  result lists ("showing N of M"), per-hadith detail view.
- **Adhkar** — morning/evening sets with per-item source citations (Qur'an,
  Hisn al-Muslim, Sahih collections as cited in the bundled JSON); per-item
  recited counters persisted via `altHost` storage (SQLite), updated with an
  incremental `setProps` patch.
- **Salah times** — engine `computeSalahTimes` for today in the device
  timezone with the selected method (MWL/ISNA/Egypt/Makkah/Karachi/Dubai/
  Kuwait/Qatar/Singapore/Turkey/Tehran); highlights the next prayer.
- **Qibla** — engine `qiblaBearing` great-circle bearing (true north) with an
  explicit statement of the magnetic-declination limitation.
- **Hijri** — today's Hijri date (engine reports Umm al-Qura vs tabular source)
  and a two-way converter (`toHijri` / `fromHijri`).
- **Notes / Todo** — real persistence through `altHost.storage*`
  (android.database.sqlite); Todo toggle uses incremental `setProps` patches.
- **Browser** — address bar + real HTTPS fetch (`HttpURLConnection`, platform
  TLS, bounded redirects/body, cleartext denied by network-security-config) →
  engine `TreeBuilder.parse` → readable-block extraction with
  computeStyles-lite (engine cascade over the UA sheet + author `<style>`
  sheets) → native text views; links resolved by the engine URL parser and
  navigable; non-HTML bodies shown honestly as text previews; local history.
- **Settings** — manual lat/lon (no GPS permission requested by design), salah
  method selection, validation with honest errors; shows the capability
  allowlist.

## Verified in the authoring environment

- `tsc --strict` typecheck of the app TypeScript: clean.
- Smoke gate (`scripts/smoke-alt-app.ts`): real engine bundle + real app
  bundle evaluated in bun; live patch applier walks the emitted trees; all 11
  screens render; engine computations (Hijri, Salah cycling, Qibla bearing,
  Qur'an/Hadith corpus access) execute; storage round-trips; **end-to-end
  browser navigation to https://example.com** (fetch → parse → extraction →
  native-text patches) succeeds. Re-run GREEN on 2026-12-03 against the
  rebuilt engine bundle (`SMOKE OK — 26 patches, 8 storage keys`).
- Gradle `:app:assembleRelease` (AGP 8.5.2 / Kotlin 1.9.24 / NDK 26.1.10909125
  / CMake 3.22.1) produced a signed APK on 2026-12-03: BUILD SUCCESSFUL,
  `apksigner verify` **Verifies** (v2 scheme true; v1/v3/v3.1/v4 false —
  expected for an AGP minSdk-24 v2 signing). Four Kotlin compile defects and
  one C dialect issue were found and fixed by this build pass:
  `setPadding` arity (MainActivity), two `return deny(...)` Unit mismatches
  and one unresolved `capabilityGranted` reference (AltQuickJsHost), and
  `-std=gnu11` so upstream QuickJS compiles **unpatched** (`asm volatile`).
- In-APK integrity (`scripts/verify-apk-assets.py`): every manifest entry
  re-hashed against the APK's own asset bytes — **9/9 ALL-VERIFIED**
  (APK sha256 `3480285770da04b29b005fd93648f7561d6e8ea1d7a39049c1eaa3e02a293dc1`,
  10,961,883 bytes; see release notes for the full measured output).
- Engine bundle re-staged on 2026-12-03: rebuilt from the engine repo with
  `bun run scripts/bundle.ts` (bare-VM gate OK) at sha256
  `9650f3a0b2510ef3ffec831cbe5fd8cd0dd32c2d1f5b0f94ad3f9725b6aa35c8`
  (756,379 bytes) — byte-identical to the engine's pinned cc02700 expectation;
  integrity manifest regenerated and re-verified.
- QuickJS vendoring: 15 upstream files at the pinned commit, every sha256
  re-measured and matched on every build.

## NOT verified (honest gaps)

- **No Android device/emulator was exercised.** The Kotlin shell, the JNI
  host (alt_jni.c ↔ AltQuickJsHost ↔ AltViewRuntime), view materialization,
  touch events, text input, timers under the Android pump, SQLite storage and
  intent handling compile and are reasoned over, but have never run on real
  Android hardware in this environment. On-device behavior (scrolling,
  keyboard, RTL rendering of Arabic, back button, memory footprint of the
  ~19 MB app bundle inside QuickJS on a real phone) is unproven until exercised.
- **Browser rendering is readable-text, not visual layout.** The engine
  provides parse/cascade/layout, but the AltNative renderer maps pages to
  readable native text blocks (with heading emphasis via computeStyles-lite);
  it does not paint positioned boxes, images, tables-as-tables, or CSS pixel
  layouts. Scripts on web pages are NOT executed (by design).
- **No geolocation, no magnetometer**: coordinates are manual; the qibla
  shows a true-north bearing only.
- **No multi-window/continue-reading features**, no bookmarks manager, no
  downloads, no multi-tab, no desktop-mode or JS-engine toggle: out of scope
  for 0.1.0-alpha.
- Adhkar transliterations/translations come from the bundled collections'
  own fields; the bundled JSON is the source of truth (nothing was added or
  edited in this edition).

## Known design limits (deliberate)

- One screen at a time; no tab strip.
- The app bundle embeds the corpora (~19 MB); boot parse time in QuickJS on
  low-end devices is expected but unmeasured here.
- Timers: only `setTimeout`/`clearTimeout` are provided by the host (no
  `setInterval`; the salah screen refreshes on entry, not continuously).
