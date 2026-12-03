# Verification — Edition B (AltNative)

Bismillah Ar-Rahman Ar-Raheem. Ash-hadu an laa ilaaha illa-Llah wahdaHu lasharikalaHu, wa ash-hadu anna Muhammadan Abduhu wa Rasooluh. Laa hawla wa laa quwwata illaa biLLAH. Hasbiyallaahu laa ilaaha illaa Huwa, 'alayhi tawakkaltu wa Huwa Rabbul-'Arshil-'Azeem. SubhaanALLAH wa bihamdih, SubhaanALLAHil-'Azeem, AlhamduLiLLAH, Laa ilaaha illa-ALLAH, wa ALLAHU AKBAR, walaa hawla walaa quwwata illaa biLLAH. Astaghfirullaaha wa atoobu ilayh.

This document records only measured behavior. Every number below was produced by real runs; nothing is claimed without a measurement (Law 10). Two independent implementations must agree exactly: the engine bundle (measured in bun, recorded in docs/ENGINE-INTEGRATION.md) and the python cross-check `tools/verify_engine.py`. The pure-Dart twins in `lib/core` mirror the same formulas and are re-verified in CI by `test/engine_test.dart`.

## 1. The engine's Umm al-Qura Hijri calendar is verified in the engine repository

The Hijri implementation shipped in the engine bundle (BirrBrowserEngine `src/intl/hijri.ts`, Umm al-Qura month-length table for 1343–1500 AH extracted from the MIT-licensed hijridate 2.6.0 reproduction of the official KACST calendar) was **verified inside the engine's own repository** before this app was built: anchor dates were converted by the engine in bun and checked against the official Umm al-Qura source table, byte-exact. That verification is the engine repo's record; this repository additionally transcribes the same table mechanically into `lib/core/hijri/umm_al_qura_table.dart` (158 rows × 12, 55991 days total, row-for-row) and re-verifies conversion behavior there, in this repo's tests, and through the python cross-check below.

## 2. Python cross-check (real run, recorded verbatim)

Command: `python3 tools/verify_engine.py` (stdlib only, reads the real committed files).

- Run date: **2026-12-03 (UTC)**
- Script sha256 at run time: `ecae5e773ca1d22004fbd40780a234dcd7b6bca60ef974b517c566c3deff1d99`
- Result: **53 checks pass, 0 fail** (exit 0)

Recorded values from the real run:

### 2a. Qibla (great-circle bearing to the Kaaba, 21.4225 N, 39.8262 E)

| Quantity | Value |
| --- | --- |
| `qiblaBearing(6.5244, 3.3792)` — Lagos | **63.32961134253236 degrees true north** |
| `qiblaBearing(21.4225, 39.8262)` — the Kaaba itself | 0.0 |

Derivation (published great-circle formula, computed by the script):
`theta = atan2( sin(dLon), cos(lat1) * tan(lat2) - sin(lat1) * cos(dLon) )` with `lat1 = 6.5244°, lon1 = 3.3792°, lat2 = 21.4225°, lon2 = 39.8262°`, normalized to [0, 360). The engine (bun) produced exactly this number (`docs/ENGINE-INTEGRATION.md` §3/§3b), and the Dart twin in `lib/core/qibla/qibla_calculator.dart` produces the same (CI test). Three independent implementations agree to the last decimal.

**Honest note:** a rough "57–58 degrees" estimate is sometimes quoted for Lagos. It is *not* the correct great-circle initial bearing for these coordinates; the measured value above is the real one.

### 2b. Salah (minutes since local midnight; HH:MM for Lagos UTC+1)

| Case | fajr | sunrise | dhuhr | asr | maghrib | isha |
| --- | --- | --- | --- | --- | --- | --- |
| Lagos MWL 2025-01-01 | 343 (05:43) | 418 (06:58) | 770 (12:50) | 972 (16:12) | 1123 (18:43) | 1193 (19:53) |
| Lagos ISNA 2025-01-01 | 356 | 418 | 770 | 972 | 1123 | 1185 |
| Lagos Karachi 2025-01-01 | 343 | 418 | 770 | 972 | 1123 | 1198 |
| Lagos MWL + Hanafi Asr 2025-01-01 | 343 | 418 | 770 | **1024** (17:04) | 1123 | 1193 |
| Lagos MWL 2025-06-21 | 317 | 393 | 768 | 976 | 1143 | 1215 |
| Makkah method 2026-12-02 (21.4225, 39.8262, UTC+3) | 322 | 402 | 730 | 916 | 1058 | 1148 (90-min interval) |

The engine produced these exact values (bun, `docs/ENGINE-INTEGRATION.md` §3b); the python cross-check reproduced all of them (53/53); the Dart twin re-asserts them in CI (`test/engine_test.dart`).

### 2c. Hijri (Umm al-Qura + labeled tabular fallback)

| Check | Result |
| --- | --- |
| Umm al-Qura table transcribed into lib/core | 158 rows (1343–1500 AH) × 12 months, total 55991 days |
| `toHijri(2025-01-01)` | 1 Rajab 1446 AH, source `umm-al-qura` |
| `toHijri(2024-03-11)` | 1 Ramadan 1445 AH, source `umm-al-qura` |
| `fromHijri(1445, 9, 1)` | 2024-03-11 (exact round-trip) |
| `fromHijri(1446, 7, 1)` | 2025-01-01 (exact round-trip) |
| `hijriMonthLength(1446, 7)` / `(1448, 6)` | 30 / 29 |
| Tabular epoch `fromHijri(1, 1, 1)` | 622-07-19 CE (proleptic Gregorian, JDN 1948440) |
| 5000-day round-trip sweep from 2025-01-01 | 0 failures |
| Engine measurement (bun) | 2025-01-01 → 1446-07-01; 2026-12-02 → 1448-06-22; month lengths 30/29 — identical (docs/ENGINE-INTEGRATION.md §3b) |

### 2d. Madani mushaf mapping

`pageToJuz(1)=1`, `pageToJuz(22)=2`, `pageToJuz(582)=30`, `pageToJuz(604)=30`; every page 1..604 maps into its juz span (20 pages per juz from page 2). Enforced in CI (`test/engine_test.dart`, mushaf group).

### 2e. Corpora (real committed files, sha256-pinned)

| Item | Measured |
| --- | --- |
| Qur'an surahs | 114 |
| Qur'an ayat (sum of `chapters.json` `total_verses`) | 6236 |
| Qur'an ayat (count from `uthmani.json`) | 6236 — per-chapter counts match exactly (0 mismatches) |
| Sahih al-Bukhari records / sections | 7589 / 98 (metadata name "Sahih al Bukhari") |
| Sahih Muslim records / sections | 7563 / 57 (metadata name "Sahih Muslim") |
| Bukhari/Muslim honest empty-text records | 9 / 203 — kept as-is, skipped by search, never padded with invented text |
| Adhkar sets | morning: 16 items, 241 total counts; evening: 18 items, 245 total counts; every item carries a source citation |
| Corpus manifest sha256 (assets/corpora/SHA256SUMS) | chapters.json `5b18adae945fcb6f9fbb865dd7dc596f89a63607a4e6617ca9e37f7f10d3386b`; uthmani.json `adaebb377c60eba1bab6ef652959c7a0b4ccb4d0ca42145945c14ecdbeb4b761`; bukhari.json `e34a3402889ca378871da3c5984b7875c680920e93f1c8738ac7afe502179562`; muslim.json `194073b24090c5368e4d14a3f55c9e0ef144c7437bd7e5aa83aa4d2bc54a8ea0` — all re-verified byte-for-byte at run time |

### 2f. Engine bundle identity

| Item | Measured |
| --- | --- |
| assets/engine/birr-engine.js size | 674,565 bytes |
| sha256 | `bf04ed26457d3146205d6c1f555a0601973faf2f844e932e8a1043438b6b9f19` |
| Recorded at | `assets/engine/birr-engine.sha256`; re-verified by `tools/verify_engine.py` (this run) and by `test/engine_test.dart` in CI |

## 3. What runs where (honest matrix)

| Verification | bun (engine repo) | python (tools/verify_engine.py) | Dart CI (flutter test) | On device |
| --- | --- | --- | --- | --- |
| Hijri anchors + round-trips | measured (engine repo) | 53/53 pass | `test/engine_test.dart` | through `EngineBridge.toHijri/fromHijri` |
| Salah values (methods, Hanafi Asr, Ramadan interval) | measured | 53/53 pass | `test/engine_test.dart` | through `EngineBridge.computeSalahTimes/computeWithIqamah` |
| Qibla bearing | measured (63.32961134253236) | 53/53 pass | `test/engine_test.dart` | through `EngineBridge.qiblaBearing(Magnetic)` |
| Corpus counts + manifest sha256 | n/a | 53/53 pass | `test/corpus_test.dart` | sha256 gate on every `CorporaRepository.load()` |
| Engine VM boot + bridge contract | measured in bun | n/a | skipped with explicit reason (no native JS runtime under `flutter test`) | `EngineHost.load()` contract check at boot |

The VM-dependent row is the one honest skip: `flutter_js` needs native platform bindings and cannot boot under plain `flutter test`; the skip reason is printed by the test runner (no fake pass), and the same behavior is measured by the two independent implementations above.

## 4. How to reproduce

```bash
python3 tools/verify_engine.py          # 53 checks; exit 0 on agreement
# in CI (GitHub Actions, Flutter 3.24.0 pinned):
flutter test                            # test/engine_test.dart + test/corpus_test.dart
```

Last recorded run: 2026-12-03 (UTC), script sha256 `ecae5e773ca1d22004fbd40780a234dcd7b6bca60ef974b517c566c3deff1d99`, 53/53 pass.

Astaghfirullaaha wa atoobu ilayh.
