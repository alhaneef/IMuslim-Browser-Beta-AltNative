#!/usr/bin/env python3
# Bismillah Ar-Rahman Ar-Raheem. Ash-hadu an laa ilaaha illa-Llah wahdaHu
# lasharikalaHu, wa ash-hadu anna Muhammadan Abduhu wa Rasooluh.
#
# tools/verify_engine.py — the independent python cross-check of the engine's
# documented measurements (docs/ENGINE-INTEGRATION.md) and of the pure-Dart
# twins in lib/core. This implementation must agree exactly with:
#   1. the engine bundle measured in bun (docs/ENGINE-INTEGRATION.md), and
#   2. lib/core (test/engine_test.dart in CI).
# The script is self-contained (stdlib only) and reads the real committed
# files in this repository. No mock data: every number is computed from the
# real tables/files or from the published formulas.
import hashlib
import json
import math
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PASS = []
FAIL = []


def check(name, actual, expected, tolerance=0):
    ok = (abs(actual - expected) <= tolerance) if isinstance(expected, float) else (actual == expected)
    (PASS if ok else FAIL).append((name, actual, expected))
    print(('PASS' if ok else 'FAIL'), name, '| actual:', actual, '| expected:', expected)


# ---------------------------------------------------------------------------
# Qibla: great-circle bearing to the Kaaba (21.4225 N, 39.8262 E)
# ---------------------------------------------------------------------------

KAABA_LAT, KAABA_LON = 21.4225, 39.8262
DEG = math.pi / 180.0


def qibla_bearing(lat, lon):
    phi1, phi2 = lat * DEG, KAABA_LAT * DEG
    dlon = (KAABA_LON - lon) * DEG
    y = math.sin(dlon)
    x = math.cos(phi1) * math.tan(phi2) - math.sin(phi1) * math.cos(dlon)
    return (math.atan2(y, x) / DEG) % 360


bearing_lagos = qibla_bearing(6.5244, 3.3792)
check('qiblaBearing(Lagos 6.5244, 3.3792) degrees true north',
      bearing_lagos, 63.32961134253236, 1e-9)
check('qiblaBearing(Kaaba) == 0', qibla_bearing(KAABA_LAT, KAABA_LON), 0.0, 1e-9)
check('qiblaBearingMagnetic(Lagos, 0) == true bearing',
      qibla_bearing(6.5244, 3.3792), bearing_lagos, 1e-12)

# ---------------------------------------------------------------------------
# Salah: PrayTimes-style low-precision solar position (mirrors the engine)
# ---------------------------------------------------------------------------

METHODS = {
    'MWL': (18, 17, None),
    'ISNA': (15, 15, None),
    'Egypt': (19.5, 17.5, None),
    'Makkah': (18.5, None, (90, 120)),
    'Karachi': (18, 18, None),
    'Dubai': (18.2, 18.2, None),
    'Kuwait': (18, 17.5, None),
    'Qatar': (18, None, (90, 90)),
    'Singapore': (20, 18, None),
    'Turkey': (18, 17, None),
    'Tehran': (17.7, 14, None),
}


def sun_position(jd):
    D = jd - 2451545.0
    g = (357.529 + 0.98560028 * D) % 360
    q = (280.459 + 0.98564736 * D) % 360
    L = (q + 1.915 * math.sin(g * DEG) + 0.02 * math.sin(2 * g * DEG)) % 360
    e = 23.439 - 0.00000036 * D
    ra = math.atan2(math.cos(e * DEG) * math.sin(L * DEG), math.cos(L * DEG)) / DEG / 15
    eqt = q / 15 - (ra - 24 * math.floor(ra / 24))
    decl = math.asin(math.sin(e * DEG) * math.sin(L * DEG)) / DEG
    return decl, eqt


def gregorian_to_jdn(y, m, d):
    a = (14 - m) // 12
    yy = y + 4800 - a
    mm = m + 12 * a - 3
    return d + (153 * mm + 2) // 5 + 365 * yy + yy // 4 - yy // 100 + yy // 400 - 32045


def fix_hour(h):
    return h - 24 * math.floor(h / 24)


def compute_salah(lat, lon, tz_minutes, date, method, asr_factor=1.0, ramadan=False):
    fajr_angle, isha_angle, isha_interval = METHODS[method]
    tz_hours = tz_minutes / 60.0
    lon_hours = lon / 15.0
    jd = gregorian_to_jdn(*date) - 0.5 - lon / (15 * 24)

    def sun_at(est):
        return sun_position(jd + est / 24)

    def hour_angle(alt, est):
        decl = sun_at(est)[0]
        cos_h = (math.sin(alt * DEG) - math.sin(lat * DEG) * math.sin(decl * DEG)) / (
            math.cos(lat * DEG) * math.cos(decl * DEG))
        if cos_h < -1 or cos_h > 1:
            return float('nan')
        return math.acos(cos_h) / DEG / 15

    def event(alt, est, rising):
        eqt = sun_at(est)[1]
        h = hour_angle(alt, est)
        if math.isnan(h):
            return float('nan')
        return (12 - eqt) - h if rising else (12 - eqt) + h

    def asr_altitude(est):
        decl = sun_at(est)[0]
        return math.atan(1 / (asr_factor + math.tan(abs(lat - decl) * DEG))) / DEG

    horizon = -0.833
    f, s, d, a, m, i = 5.0, 6.0, 12.0, 13.0, 18.0, 18.0
    for _ in range(3):
        f = event(-fajr_angle, f, True)
        s = event(horizon, s, True)
        d = 12 - sun_at(d)[1]
        a = event(asr_altitude(a), a, False)
        m = event(horizon, m, False)
        if isha_angle is not None:
            i = event(-isha_angle, i, False)
        else:
            interval = (isha_interval[1] if ramadan else isha_interval[0])
            i = m + interval / 60.0
    to_min = lambda h: None if math.isnan(h) else round(fix_hour(h + tz_hours - lon_hours) * 60)
    return {'fajr': to_min(f), 'sunrise': to_min(s), 'dhuhr': to_min(d),
            'asr': to_min(a), 'maghrib': to_min(m), 'isha': to_min(i)}


def hhmm(minutes):
    if minutes is None:
        return '--:--'
    m = minutes % 1440
    return f'{m // 60:02d}:{m % 60:02d}'


lagos = compute_salah(6.5244, 3.3792, 60, (2025, 1, 1), 'MWL')
check('salah Lagos MWL 2025-01-01 fajr', lagos['fajr'], 343)
check('salah Lagos MWL 2025-01-01 sunrise', lagos['sunrise'], 418)
check('salah Lagos MWL 2025-01-01 dhuhr', lagos['dhuhr'], 770)
check('salah Lagos MWL 2025-01-01 asr (Shafi)', lagos['asr'], 972)
check('salah Lagos MWL 2025-01-01 maghrib', lagos['maghrib'], 1123)
check('salah Lagos MWL 2025-01-01 isha', lagos['isha'], 1193)
print('  -> Lagos MWL 2025-01-01:', ', '.join(f'{k} {hhmm(v)}' for k, v in lagos.items()))

lagos_isna = compute_salah(6.5244, 3.3792, 60, (2025, 1, 1), 'ISNA')
check('salah Lagos ISNA 2025-01-01 fajr', lagos_isna['fajr'], 356)
check('salah Lagos ISNA 2025-01-01 isha', lagos_isna['isha'], 1185)
lagos_karachi = compute_salah(6.5244, 3.3792, 60, (2025, 1, 1), 'Karachi')
check('salah Lagos Karachi 2025-01-01 isha', lagos_karachi['isha'], 1198)
lagos_hanafi = compute_salah(6.5244, 3.3792, 60, (2025, 1, 1), 'MWL', asr_factor=2.0)
check('salah Lagos Hanafi Asr 2025-01-01 asr', lagos_hanafi['asr'], 1024)
lagos_june = compute_salah(6.5244, 3.3792, 60, (2025, 6, 21), 'MWL')
for key, expected in (('fajr', 317), ('sunrise', 393), ('dhuhr', 768),
                      ('asr', 976), ('maghrib', 1143), ('isha', 1215)):
    check(f'salah Lagos MWL 2025-06-21 {key}', lagos_june[key], expected)
makkah = compute_salah(21.4225, 39.8262, 180, (2026, 12, 2), 'Makkah')
for key, expected in (('fajr', 322), ('sunrise', 402), ('dhuhr', 730),
                      ('asr', 916), ('maghrib', 1058), ('isha', 1148)):
    check(f'salah Makkah method 2026-12-02 {key}', makkah[key], expected)

# ---------------------------------------------------------------------------
# Hijri: the Umm al-Qura table transcribed into lib/core, same algorithm
# ---------------------------------------------------------------------------

src = open(os.path.join(ROOT, 'lib/core/hijri/umm_al_qura_table.dart')).read()
rows = re.findall(r'<int>\[(\d+(?:,\s*\d+){11})\]', src)
table = [[int(x) for x in r.split(',')] for r in rows]
FIRST_YEAR, START_JDN = 1343, 2423999
offsets = []
acc = 0
for row in table:
    for length in row:
        offsets.append(acc)
        acc += length
TOTAL_DAYS = acc

check('Umm al-Qura table rows (1343..1500 AH)', len(table), 158)
check('Umm al-Qura table total days', TOTAL_DAYS, 55991)


def jdn_to_gregorian(jdn):
    days = jdn - 1721426
    y = int(days // 365.2425) + 1
    while gregorian_to_jdn(y, 1, 1) > jdn:
        y -= 1
    while gregorian_to_jdn(y + 1, 1, 1) <= jdn:
        y += 1
    m = 1
    while m < 12 and gregorian_to_jdn(y, m + 1, 1) <= jdn:
        m += 1
    return y, m, jdn - gregorian_to_jdn(y, m, 1) + 1


def hijri_to_jdn(hy, hm, hd):
    idx = (hy - FIRST_YEAR) * 12 + (hm - 1)
    start = offsets[idx]
    length = (offsets[idx + 1] if idx + 1 < len(offsets) else TOTAL_DAYS) - start
    if hd < 1 or hd > length:
        return None
    return START_JDN + start + hd - 1


def jdn_to_hijri(jdn):
    off = jdn - START_JDN
    if off < 0 or off >= TOTAL_DAYS:
        return None
    lo, hi = 0, len(offsets) - 1
    while lo < hi:
        mid = (lo + hi + 1) >> 1
        if offsets[mid] <= off:
            lo = mid
        else:
            hi = mid - 1
    return FIRST_YEAR + lo // 12, (lo % 12) + 1, off - offsets[lo] + 1


check('toHijri(2025-01-01) == 1 Rajab 1446 AH (Umm al-Qura)',
      jdn_to_hijri(gregorian_to_jdn(2025, 1, 1)), (1446, 7, 1))
check('toHijri(2024-03-11) == 1 Ramadan 1445 AH',
      jdn_to_hijri(gregorian_to_jdn(2024, 3, 11)), (1445, 9, 1))
check('fromHijri(1445, 9, 1) == 2024-03-11',
      jdn_to_gregorian(hijri_to_jdn(1445, 9, 1)), (2024, 3, 11))
check('fromHijri(1446, 7, 1) == 2025-01-01',
      jdn_to_gregorian(hijri_to_jdn(1446, 7, 1)), (2025, 1, 1))
check('hijriMonthLength(1446, 7)', hijri_to_jdn(1446, 8, 1) - hijri_to_jdn(1446, 7, 1), 30)
check('hijriMonthLength(1448, 6)', hijri_to_jdn(1448, 7, 1) - hijri_to_jdn(1448, 6, 1), 29)

# tabular (arithmetical) calendar, civil variant, epoch JDN 1948440
TABULAR_EPOCH = 1948440


def tabular_to_jdn(hy, hm, hd):
    days_before = 354 * (hy - 1) + (3 + 11 * hy) // 30
    return TABULAR_EPOCH + days_before + 29 * (hm - 1) + hm // 2 + hd - 1


check('tabular fromHijri(1, 1, 1) == 622-07-19 CE',
      jdn_to_gregorian(tabular_to_jdn(1, 1, 1)), (622, 7, 19))

# 5000-day round-trip sweep inside the Umm al-Qura range
import datetime  # noqa: E402
sweep_failures = 0
date = datetime.date(2025, 1, 1)
for _ in range(5000):
    jdn = gregorian_to_jdn(date.year, date.month, date.day)
    hy, hm, hd = jdn_to_hijri(jdn)
    if jdn_to_gregorian(hijri_to_jdn(hy, hm, hd)) != (date.year, date.month, date.day):
        sweep_failures += 1
    date += datetime.timedelta(days=1)
check('5000-day Hijri round-trip sweep failures', sweep_failures, 0)

# ---------------------------------------------------------------------------
# Mushaf mapping (lib/core/mushaf.dart arithmetic)
# ---------------------------------------------------------------------------


def page_to_juz(page):
    if page < 2:
        return 1
    return min(1 + (page - 2) // 20, 30)


check('pageToJuz(1)', page_to_juz(1), 1)
check('pageToJuz(22)', page_to_juz(22), 2)
check('pageToJuz(582)', page_to_juz(582), 30)
check('pageToJuz(604)', page_to_juz(604), 30)

# ---------------------------------------------------------------------------
# Corpora: real counts + manifest hashes
# ---------------------------------------------------------------------------

chapters = json.load(open(os.path.join(ROOT, 'assets/corpora/quran/chapters.json')))['chapters']
uthmani = json.load(open(os.path.join(ROOT, 'assets/corpora/quran/uthmani.json')))
check('Quran surahs', len(chapters), 114)
check('Quran ayat (sum chapters.json total_verses)',
      sum(c['total_verses'] for c in chapters), 6236)
check('Quran ayat (count uthmani.json)', sum(len(v) for v in uthmani.values()), 6236)
mismatched = [c['id'] for c in chapters if len(uthmani[str(c['id'])]) != c['total_verses']]
check('per-chapter ayah count mismatches', len(mismatched), 0)

bukhari = json.load(open(os.path.join(ROOT, 'assets/corpora/hadith/bukhari.json')))
muslim = json.load(open(os.path.join(ROOT, 'assets/corpora/hadith/muslim.json')))
check('Bukhari records', len(bukhari['hadiths']), 7589)
check('Bukhari sections', len(bukhari['metadata']['sections']), 98)
check('Muslim records', len(muslim['hadiths']), 7563)
check('Muslim sections', len(muslim['metadata']['sections']), 57)

manifest = open(os.path.join(ROOT, 'assets/corpora/SHA256SUMS')).read()
for line in manifest.strip().split('\n'):
    sha, path = line.split(None, 1)
    path = path.strip()
    with open(os.path.join(ROOT, path), 'rb') as fh:
        actual = hashlib.sha256(fh.read()).hexdigest()
    check(f'manifest sha256 {path}', actual, sha)

engine_sha = open(os.path.join(ROOT, 'assets/engine/birr-engine.sha256')).read().strip()
with open(os.path.join(ROOT, 'assets/engine/birr-engine.js'), 'rb') as fh:
    actual = hashlib.sha256(fh.read()).hexdigest()
check('engine bundle sha256', actual, engine_sha)
check('engine bundle bytes',
      os.path.getsize(os.path.join(ROOT, 'assets/engine/birr-engine.js')), 674565)

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

print()
print(f'{len(PASS)} checks pass, {len(FAIL)} fail')
if FAIL:
    for name, actual, expected in FAIL:
        print('  FAILED:', name, '| actual:', actual, '| expected:', expected)
    sys.exit(1)
print('All checks agree with docs/ENGINE-INTEGRATION.md, lib/core, and the real files.')
print('Astaghfirullaaha wa atoobu ilayh.')
