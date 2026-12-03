// Hijri calendar service — pure Dart port of the BirrBrowserEngine BIntl
// Hijri engine (Umm al-Qura table + tabular arithmetical fallback).
// Bismillah Ar-Rahman Ar-Raheem.
//
// Two calendars:
//  1. Umm al-Qura (official KSA calendar) via the standard published
//     month-length table for 1343-1500 AH (1924-08-01 to 2077-11-16 CE),
//     mechanically transcribed from the engine bundle source into
//     umm_al_qura_table.dart (byte-exact transcription, see file header).
//  2. Tabular (arithmetical) Islamic calendar, civil variant, epoch JDN
//     1948440 (1 Muharram 1 AH = 622-07-16 CE Julian = 622-07-19 CE
//     proleptic Gregorian), leap rule ((14 + 11*y) mod 30) < 11.
//
// This file mirrors the engine's formulas exactly so that engine and Dart
// agree to the day; verification vs official anchor dates and vs the engine
// itself is recorded in docs/VERIFICATION.md and enforced in test/engine_test.dart.
import 'umm_al_qura_table.dart';

class HijriDate {
  const HijriDate({
    required this.hy,
    required this.hm,
    required this.hd,
    required this.monthName,
    required this.monthNameAr,
    required this.dayOfWeek,
    required this.dayOfWeekIndex,
    required this.source,
  });

  final int hy;
  final int hm;
  final int hd;
  final String monthName;
  final String monthNameAr;
  final String dayOfWeek;
  final int dayOfWeekIndex;
  final String source; // 'umm-al-qura' | 'tabular-arithmetical'

  @override
  String toString() => '$hd $monthName $hy AH';

  String get formattedHijriFirst => '$hd $monthName $hy AH';
}

class GregorianYMD {
  const GregorianYMD(this.y, this.m, this.d);
  final int y;
  final int m;
  final int d;

  @override
  bool operator ==(Object other) =>
      other is GregorianYMD && other.y == y && other.m == m && other.d == d;

  @override
  int get hashCode => Object.hash(y, m, d);

  @override
  String toString() => '${_pad(y, 4)}-${_pad(m, 2)}-${_pad(d, 2)}';
}

String _pad(int value, int width) => value.toString().padLeft(width, '0');

const List<String> hijriMonthNames = <String>[
  'Muharram',
  'Safar',
  'Rabi al-Awwal',
  'Rabi al-Thani',
  'Jumada al-Ula',
  'Jumada al-Akhirah',
  'Rajab',
  'Shaban',
  'Ramadan',
  'Shawwal',
  'Dhu al-Qidah',
  'Dhu al-Hijjah',
];

const List<String> hijriMonthNamesAr = <String>[
  'محرم',
  'صفر',
  'ربيع الأول',
  'ربيع الآخر',
  'جمادى الأولى',
  'جمادى الآخرة',
  'رجب',
  'شعبان',
  'رمضان',
  'شوال',
  'ذو القعدة',
  'ذو الحجة',
];

const List<String> weekdayNames = <String>[
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
];

/// 1 Muharram 1343 AH = 1924-08-01 CE, JDN verified against the authority
/// table at fixture-generation time in the engine project.
const int ummAlQuraStartJdn = 2423999;
const int ummAlQuraFirstYear = 1343;
const int ummAlQuraLastYear = 1500;
const int ummAlQuraTotalDays = 55991;

/// Tabular epoch: 1 Muharram 1 AH = JDN 1948440 = 622-07-19 CE proleptic Gregorian.
const int tabularEpochJdn = 1948440;

final List<int> _ummAlQuraMonthStartOffsets = _buildMonthStartOffsets();

List<int> _buildMonthStartOffsets() {
  final List<int> offsets = List<int>.filled(ummAlQuraMonthLengths.length * 12, 0);
  int acc = 0;
  for (int yi = 0; yi < ummAlQuraMonthLengths.length; yi++) {
    final List<int> row = ummAlQuraMonthLengths[yi];
    if (row.length != 12) {
      throw StateError('Umm al-Qura table row $yi must have 12 entries');
    }
    for (int mi = 0; mi < 12; mi++) {
      final int len = row[mi];
      if (len < 28 || len > 31) {
        throw StateError('Umm al-Qura table entry $yi/${mi + 1} invalid: $len');
      }
      offsets[yi * 12 + mi] = acc;
      acc += len;
    }
  }
  return offsets;
}

/// Integer Julian Day Number (noon) of a proleptic Gregorian date.
int gregorianToJdn(int y, int m, int d) {
  if (m < 1 || m > 12) {
    throw ArgumentError.value(m, 'm', 'month outside 1-12');
  }
  if (d < 1 || d > 31) {
    throw ArgumentError.value(d, 'd', 'day outside 1-31');
  }
  final int a = (14 - m) ~/ 12;
  final int yy = y + 4800 - a;
  final int mm = m + 12 * a - 3;
  return d +
      (153 * mm + 2) ~/ 5 +
      365 * yy +
      yy ~/ 4 -
      yy ~/ 100 +
      yy ~/ 400 -
      32045;
}

/// Inverse of [gregorianToJdn], exact via correction loops against it.
GregorianYMD jdnToGregorian(int jdn) {
  final int days = jdn - 1721426;
  int y = (days ~/ 365.2425) + 1;
  while (gregorianToJdn(y, 1, 1) > jdn) {
    y -= 1;
  }
  while (gregorianToJdn(y + 1, 1, 1) <= jdn) {
    y += 1;
  }
  int m = 1;
  while (m < 12 && gregorianToJdn(y, m + 1, 1) <= jdn) {
    m += 1;
  }
  final int d = jdn - gregorianToJdn(y, m, 1) + 1;
  return GregorianYMD(y, m, d);
}

/// Weekday index from JDN: 0 = Sunday ... 6 = Saturday.
int weekdayIndexFromJdn(int jdn) => ((jdn + 1) % 7 + 7) % 7;

bool isUmmAlQuraSupported(int hy) => hy >= ummAlQuraFirstYear && hy <= ummAlQuraLastYear;

int _uqMonthIndex(int hy, int hm) => (hy - ummAlQuraFirstYear) * 12 + (hm - 1);

HijriDate? _uqToHijri(int jdn) {
  final int offset = jdn - ummAlQuraStartJdn;
  if (offset < 0 || offset >= ummAlQuraTotalDays) {
    return null;
  }
  int lo = 0;
  int hi = _ummAlQuraMonthStartOffsets.length - 1;
  while (lo < hi) {
    final int mid = (lo + hi + 1) >> 1;
    if (_ummAlQuraMonthStartOffsets[mid] <= offset) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  final int index = lo;
  return HijriDate(
    hy: ummAlQuraFirstYear + index ~/ 12,
    hm: (index % 12) + 1,
    hd: offset - _ummAlQuraMonthStartOffsets[index] + 1,
    monthName: hijriMonthNames[(index % 12)],
    monthNameAr: hijriMonthNamesAr[(index % 12)],
    dayOfWeek: weekdayNames[weekdayIndexFromJdn(jdn)],
    dayOfWeekIndex: weekdayIndexFromJdn(jdn),
    source: 'umm-al-qura',
  );
}

int? _uqFromHijri(int hy, int hm, int hd) {
  if (!isUmmAlQuraSupported(hy) || hm < 1 || hm > 12) {
    return null;
  }
  final int index = _uqMonthIndex(hy, hm);
  final int startOffset = _ummAlQuraMonthStartOffsets[index];
  final int length = (index + 1 < _ummAlQuraMonthStartOffsets.length
          ? _ummAlQuraMonthStartOffsets[index + 1]
          : ummAlQuraTotalDays) -
      startOffset;
  if (hd < 1 || hd > length) {
    return null;
  }
  return ummAlQuraStartJdn + startOffset + hd - 1;
}

int? _uqMonthLength(int hy, int hm) {
  if (!isUmmAlQuraSupported(hy) || hm < 1 || hm > 12) {
    return null;
  }
  return ummAlQuraMonthLengths[hy - ummAlQuraFirstYear][hm - 1];
}

/// Tabular leap year: leap years mod 30 are {2,5,7,10,13,16,18,21,24,26,29}.
bool isTabularLeapYear(int hy) {
  final int r = ((14 + 11 * hy) % 30 + 30) % 30;
  return r < 11;
}

int tabularHijriMonthLength(int hy, int hm) {
  if (hm == 12) {
    return isTabularLeapYear(hy) ? 30 : 29;
  }
  return hm % 2 == 1 ? 30 : 29;
}

int tabularDaysBeforeYear(int hy) => 354 * (hy - 1) + (3 + 11 * hy) ~/ 30;

int _tabularFromHijri(int hy, int hm, int hd) {
  return tabularEpochJdn + tabularDaysBeforeYear(hy) + 29 * (hm - 1) + hm ~/ 2 + hd - 1;
}

HijriDate _tabularToHijri(int jdn) {
  final int days = jdn - tabularEpochJdn;
  int hy = (30 * days + 10646) ~/ 10631;
  if (hy < 1) {
    hy = 1;
  }
  while (_tabularFromHijri(hy, 1, 1) > jdn) {
    hy -= 1;
  }
  while (_tabularFromHijri(hy + 1, 1, 1) <= jdn) {
    hy += 1;
  }
  int hd = jdn - _tabularFromHijri(hy, 1, 1) + 1;
  int hm = 1;
  while (hd > tabularHijriMonthLength(hy, hm)) {
    hd -= tabularHijriMonthLength(hy, hm);
    hm += 1;
  }
  return HijriDate(
    hy: hy,
    hm: hm,
    hd: hd,
    monthName: hijriMonthNames[hm - 1],
    monthNameAr: hijriMonthNamesAr[hm - 1],
    dayOfWeek: weekdayNames[weekdayIndexFromJdn(jdn)],
    dayOfWeekIndex: weekdayIndexFromJdn(jdn),
    source: 'tabular-arithmetical',
  );
}

HijriDate _decorate(HijriDate partial, int jdn, String source) => HijriDate(
      hy: partial.hy,
      hm: partial.hm,
      hd: partial.hd,
      monthName: hijriMonthNames[partial.hm - 1],
      monthNameAr: hijriMonthNamesAr[partial.hm - 1],
      dayOfWeek: weekdayNames[weekdayIndexFromJdn(jdn)],
      dayOfWeekIndex: weekdayIndexFromJdn(jdn),
      source: source,
    );

/// Gregorian to Hijri. Umm al-Qura inside 1343-1500 AH, tabular otherwise.
HijriDate toHijri(GregorianYMD date) {
  if (date.y < 1 || date.y > 9999) {
    throw ArgumentError.value(date.y, 'y', 'year outside 1-9999');
  }
  final int jdn = gregorianToJdn(date.y, date.m, date.d);
  final HijriDate? uq = _uqToHijri(jdn);
  if (uq != null) {
    return uq;
  }
  return _tabularToHijri(jdn);
}

/// Hijri to Gregorian. Umm al-Qura inside 1343-1500 AH, tabular otherwise.
/// Throws ArgumentError for impossible dates.
GregorianYMD fromHijri(int hy, int hm, int hd) {
  if (hy < 1 || hy > 9999) {
    throw ArgumentError.value(hy, 'hy', 'Hijri year outside 1-9999');
  }
  if (hm < 1 || hm > 12) {
    throw ArgumentError.value(hm, 'hm', 'Hijri month outside 1-12');
  }
  final int? jdn = isUmmAlQuraSupported(hy)
      ? _uqFromHijri(hy, hm, hd)
      : (hd >= 1 && hd <= tabularHijriMonthLength(hy, hm))
          ? _tabularFromHijri(hy, hm, hd)
          : null;
  if (jdn == null) {
    throw ArgumentError(
      'day $hd invalid for ${hijriMonthNames[hm - 1]} $hy AH',
    );
  }
  return jdnToGregorian(jdn);
}

/// Days in a Hijri month: Umm al-Qura table inside 1343-1500 AH, tabular otherwise.
int hijriMonthLength(int hy, int hm) {
  if (hm < 1 || hm > 12) {
    throw ArgumentError.value(hm, 'hm', 'month outside 1-12');
  }
  final int? uq = _uqMonthLength(hy, hm);
  if (uq != null) {
    return uq;
  }
  return tabularHijriMonthLength(hy, hm);
}

/// Convenience: today's Hijri date from a Dart DateTime (civil date parts).
HijriDate hijriToday([DateTime? now]) {
  final DateTime effective = now ?? DateTime.now();
  return toHijri(GregorianYMD(effective.year, effective.month, effective.day));
}
