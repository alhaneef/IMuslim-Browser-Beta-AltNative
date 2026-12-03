// Salah (prayer) times calculator — pure Dart mirror of the BirrBrowserEngine
// BIntl salah computation (identical solar-position formulas, identical
// method table, identical high-latitude rules).
// Bismillah Ar-Rahman Ar-Raheem.
//
// Solar position: published low-precision Astronomical Almanac / Meeus low
// accuracy formulation (same as the widely used PrayTimes algorithm):
//   D    = JD - 2451545.0
//   g    = 357.529 + 0.98560028 D         (mean anomaly)
//   q    = 280.459 + 0.98564736 D         (mean longitude)
//   L    = q + 1.915 sin g + 0.020 sin 2g (apparent longitude)
//   e    = 23.439 - 0.00000036 D          (obliquity)
//   decl = asin(sin e sin L)
//   EoT  = q/15 - RA                      (equation of time, hours)
// Hour angle for altitude h: cos H = (sin h - sin lat sin decl)/(cos lat cos decl)
//
// Method parameters match the engine's method table; verification against
// independently cross-checked documented constants is recorded in
// docs/VERIFICATION.md and enforced in test/engine_test.dart.
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../hijri/hijri_calendar.dart' show gregorianToJdn;

@immutable
class SalahMethodConfig {
  const SalahMethodConfig({
    required this.name,
    required this.fajrAngle,
    this.ishaAngle,
    this.ishaIntervalMinutes,
    this.ishaIntervalMinutesRamadan,
    this.maghribAngle,
  });

  final String name;
  final double fajrAngle;
  final double? ishaAngle;
  final int? ishaIntervalMinutes;
  final int? ishaIntervalMinutesRamadan;
  final double? maghribAngle;
}

const Map<String, SalahMethodConfig> salahMethods = <String, SalahMethodConfig>{
  'MWL': SalahMethodConfig(name: 'MWL', fajrAngle: 18, ishaAngle: 17),
  'ISNA': SalahMethodConfig(name: 'ISNA', fajrAngle: 15, ishaAngle: 15),
  'Egypt': SalahMethodConfig(name: 'Egypt', fajrAngle: 19.5, ishaAngle: 17.5),
  'Makkah': SalahMethodConfig(
    name: 'Makkah',
    fajrAngle: 18.5,
    ishaIntervalMinutes: 90,
    ishaIntervalMinutesRamadan: 120,
  ),
  'Karachi': SalahMethodConfig(name: 'Karachi', fajrAngle: 18, ishaAngle: 18),
  'Dubai': SalahMethodConfig(name: 'Dubai', fajrAngle: 18.2, ishaAngle: 18.2),
  'Kuwait': SalahMethodConfig(name: 'Kuwait', fajrAngle: 18, ishaAngle: 17.5),
  'Qatar': SalahMethodConfig(
    name: 'Qatar',
    fajrAngle: 18,
    ishaIntervalMinutes: 90,
  ),
  'Singapore': SalahMethodConfig(name: 'Singapore', fajrAngle: 20, ishaAngle: 18),
  'Turkey': SalahMethodConfig(name: 'Turkey', fajrAngle: 18, ishaAngle: 17),
  'Tehran': SalahMethodConfig(
    name: 'Tehran',
    fajrAngle: 17.7,
    ishaAngle: 14,
    maghribAngle: 4.5,
  ),
};

enum HighLatRule { none, angleBased, nightMiddle, oneSeventh }

enum AsrSchool { shafi, hanafi }

@immutable
class SalahInput {
  const SalahInput({
    required this.lat,
    required this.lon,
    required this.date,
    required this.method,
    required this.timezoneMinutes,
    this.elevationM = 0,
    this.asrFactor,
    this.highLatRule = HighLatRule.nightMiddle,
    this.ramadan = false,
  });

  final double lat;
  final double lon;
  final GregorianDate date;
  final String method;
  final int timezoneMinutes;
  final double elevationM;
  final AsrSchool? asrFactor;
  final HighLatRule highLatRule;
  final bool ramadan;
}

/// Plain civil date container (kept engine-shape: y, m, d).
@immutable
class GregorianDate {
  const GregorianDate(this.y, this.m, this.d);
  final int y;
  final int m;
  final int d;

  @override
  String toString() => '$y-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
}

@immutable
class SalahFlags {
  const SalahFlags({
    this.fajrHighLatAdjusted = false,
    this.ishaHighLatAdjusted = false,
    this.fajrUndefined = false,
    this.ishaUndefined = false,
    this.sunriseUndefined = false,
    this.maghribUndefined = false,
    this.polarDay = false,
    this.polarNight = false,
  });

  final bool fajrHighLatAdjusted;
  final bool ishaHighLatAdjusted;
  final bool fajrUndefined;
  final bool ishaUndefined;
  final bool sunriseUndefined;
  final bool maghribUndefined;
  final bool polarDay;
  final bool polarNight;
}

@immutable
class SalahTimes {
  const SalahTimes({
    required this.fajr,
    required this.sunrise,
    required this.dhuhr,
    required this.asr,
    required this.maghrib,
    required this.isha,
    required this.flags,
  });

  /// Minutes since local midnight; null where undefined (polar cases).
  final int? fajr;
  final int? sunrise;
  final int? dhuhr;
  final int? asr;
  final int? maghrib;
  final int? isha;
  final SalahFlags flags;

  String hhmm(int? minutes) {
    if (minutes == null) {
      return '--:--';
    }
    final int m = ((minutes % 1440) + 1440) % 1440;
    return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  }

  String get fajrText => hhmm(fajr);
  String get sunriseText => hhmm(sunrise);
  String get dhuhrText => hhmm(dhuhr);
  String get asrText => hhmm(asr);
  String get maghribText => hhmm(maghrib);
  String get ishaText => hhmm(isha);
}

const double _deg = math.pi / 180.0;

double _sinDeg(double x) => math.sin(x * _deg);
double _cosDeg(double x) => math.cos(x * _deg);
double _tanDeg(double x) => math.tan(x * _deg);
double _asin(double x) => math.asin(x);
double _acos(double x) => math.acos(x);
double _atan(double x) => math.atan(x);
double _atan2(double y, double x) => math.atan2(y, x);
double _sqrt(double x) => math.sqrt(x);
double _max(double a, double b) => math.max(a, b);

double _fixHour(double h) => h - 24 * math.floor(h / 24);

_SunPosition _sunPosition(double jd) {
  final double D = jd - 2451545.0;
  final double g = _mod360(357.529 + 0.98560028 * D);
  final double q = _mod360(280.459 + 0.98564736 * D);
  final double L = _mod360(q + 1.915 * _sinDeg(g) + 0.02 * _sinDeg(2 * g));
  final double e = 23.439 - 0.00000036 * D;
  final double ra = _atan2(_cosDeg(e) * _sinDeg(L), _cosDeg(L)) / _deg / 15;
  final double equationHours = q / 15 - _fixHour(ra);
  final double declination = _asin(_sinDeg(e) * _sinDeg(L)) / _deg;
  return _SunPosition(declination, equationHours);
}

class _SunPosition {
  const _SunPosition(this.declination, this.equationHours);
  final double declination;
  final double equationHours;
}

double _mod360(double x) => x - 360 * math.floor(x / 360);

/// Compute prayer times for one civil date. All values are minutes since
/// local midnight, rounded to the nearest minute (identical to the engine).
SalahTimes computeSalahTimes(SalahInput input) {
  final SalahMethodConfig? cfg = salahMethods[input.method];
  if (cfg == null) {
    throw ArgumentError.value(input.method, 'method', 'unknown method');
  }
  final double lat = input.lat;
  final double lon = input.lon;
  final double asrFactor = input.asrFactor == AsrSchool.hanafi ? 2.0 : 1.0;
  final double tzHours = input.timezoneMinutes / 60.0;
  final double lonHours = lon / 15.0;

  final double jdAnchor =
      gregorianToJdn(input.date.y, input.date.m, input.date.d).toDouble() -
          0.5 -
          lon / (15 * 24);

  _SunPosition sunAt(double estimateHours) =>
      _sunPosition(jdAnchor + estimateHours / 24);

  double hourAngle(double altitudeDeg, double estimateHours) {
    final double declination = sunAt(estimateHours).declination;
    final double cosH =
        (_sinDeg(altitudeDeg) - _sinDeg(lat) * _sinDeg(declination)) /
            (_cosDeg(lat) * _cosDeg(declination));
    if (cosH < -1 || cosH > 1) {
      return double.nan;
    }
    return _acos(cosH) / _deg / 15;
  }

  double eventTime(double altitudeDeg, double estimateHours, bool rising) {
    final double equationHours = sunAt(estimateHours).equationHours;
    final double noon = 12 - equationHours;
    final double h = hourAngle(altitudeDeg, estimateHours);
    if (h.isNaN) {
      return double.nan;
    }
    return rising ? noon - h : noon + h;
  }

  double asrAltitude(double estimateHours) {
    final double declination = sunAt(estimateHours).declination;
    return _atan(1 / (asrFactor + _tanDeg((lat - declination).abs()))) / _deg;
  }

  final double horizonAltitude = -0.833 - 0.0347 * _sqrt(_max(0, input.elevationM));
  final double maghribAltitude =
      cfg.maghribAngle == null ? horizonAltitude : -cfg.maghribAngle!;

  double fajrH = 5;
  double sunriseH = 6;
  double dhuhrH = 12;
  double asrH = 13;
  double maghribH = 18;
  double ishaH = 18;
  for (int iteration = 0; iteration < 3; iteration++) {
    fajrH = eventTime(-cfg.fajrAngle, fajrH, true);
    sunriseH = eventTime(horizonAltitude, sunriseH, true);
    dhuhrH = 12 - sunAt(dhuhrH).equationHours;
    asrH = eventTime(asrAltitude(asrH), asrH, false);
    maghribH = eventTime(maghribAltitude, maghribH, false);
    if (cfg.ishaAngle != null) {
      ishaH = eventTime(-cfg.ishaAngle!, ishaH, false);
    } else {
      ishaH = maghribH +
          (input.ramadan
                  ? cfg.ishaIntervalMinutesRamadan ?? cfg.ishaIntervalMinutes
                  : cfg.ishaIntervalMinutes)!
              .toDouble() /
          60;
    }
  }

  bool fajrUndefined = fajrH.isNaN;
  bool ishaUndefined = ishaH.isNaN;
  bool sunriseUndefined = sunriseH.isNaN;
  bool maghribUndefined = maghribH.isNaN;
  bool fajrAdjusted = false;
  bool ishaAdjusted = false;

  final double nightHours = _fixHour(sunriseH - maghribH);
  if (input.highLatRule != HighLatRule.none) {
    final double portionFactor;
    switch (input.highLatRule) {
      case HighLatRule.nightMiddle:
        portionFactor = 0.5;
        break;
      case HighLatRule.oneSeventh:
        portionFactor = 1 / 7;
        break;
      case HighLatRule.angleBased:
      case HighLatRule.none:
        portionFactor = double.nan;
        break;
    }
    final double fajrPortion = input.highLatRule == HighLatRule.angleBased
        ? (cfg.fajrAngle / 60) * nightHours
        : portionFactor * nightHours;
    if (fajrH.isNaN || fajrH < sunriseH - fajrPortion) {
      fajrH = sunriseH - fajrPortion;
      fajrAdjusted = true;
      fajrUndefined = false;
    }
    if (cfg.ishaAngle != null) {
      final double ishaPortion = input.highLatRule == HighLatRule.angleBased
          ? (cfg.ishaAngle! / 60) * nightHours
          : portionFactor * nightHours;
      if (ishaH.isNaN || ishaH > maghribH + ishaPortion) {
        ishaH = maghribH + ishaPortion;
        ishaAdjusted = true;
        ishaUndefined = false;
      }
    }
  }

  final double declNoon = sunAt(12).declination;
  final double lowerTransitAltitude = (lat + declNoon).abs() - 90;
  final double upperTransitAltitude = 90 - (lat - declNoon).abs();
  final bool polarDay = lowerTransitAltitude > horizonAltitude;
  final bool polarNight = upperTransitAltitude < horizonAltitude;

  int? toMinutes(double hours) {
    if (hours.isNaN) {
      return null;
    }
    return (_fixHour(hours + tzHours - lonHours) * 60).round();
  }

  return SalahTimes(
    fajr: toMinutes(fajrH),
    sunrise: toMinutes(sunriseH),
    dhuhr: toMinutes(dhuhrH),
    asr: toMinutes(asrH),
    maghrib: toMinutes(maghribH),
    isha: toMinutes(ishaH),
    flags: SalahFlags(
      fajrHighLatAdjusted: fajrAdjusted,
      ishaHighLatAdjusted: ishaAdjusted,
      fajrUndefined: fajrUndefined,
      ishaUndefined: ishaUndefined,
      sunriseUndefined: sunriseUndefined,
      maghribUndefined: maghribUndefined,
      polarDay: polarDay,
      polarNight: polarNight,
    ),
  );
}

/// Per-mosque Iqamah offsets (minutes after the adhan time).
@immutable
class IqamahOffsets {
  const IqamahOffsets({
    this.fajrMinAfter = 20,
    this.sunriseMinAfter = 15,
    this.dhuhrMinAfter = 20,
    this.asrMinAfter = 20,
    this.maghribMinAfter = 10,
    this.ishaMinAfter = 20,
  });

  final int fajrMinAfter;
  final int sunriseMinAfter;
  final int dhuhrMinAfter;
  final int asrMinAfter;
  final int maghribMinAfter;
  final int ishaMinAfter;

  IqamahOffsets copyWith({
    int? fajrMinAfter,
    int? sunriseMinAfter,
    int? dhuhrMinAfter,
    int? asrMinAfter,
    int? maghribMinAfter,
    int? ishaMinAfter,
  }) =>
      IqamahOffsets(
        fajrMinAfter: fajrMinAfter ?? this.fajrMinAfter,
        sunriseMinAfter: sunriseMinAfter ?? this.sunriseMinAfter,
        dhuhrMinAfter: dhuhrMinAfter ?? this.dhuhrMinAfter,
        asrMinAfter: asrMinAfter ?? this.asrMinAfter,
        maghribMinAfter: maghribMinAfter ?? this.maghribMinAfter,
        ishaMinAfter: ishaMinAfter ?? this.ishaMinAfter,
      );
}

/// Base adhan times plus per-prayer Iqamah offsets.
SalahTimes applyIqamah(SalahTimes base, IqamahOffsets offsets) {
  int? shift(int? minutes, int after) =>
      minutes == null ? null : minutes + after;
  return SalahTimes(
    fajr: shift(base.fajr, offsets.fajrMinAfter),
    sunrise: shift(base.sunrise, offsets.sunriseMinAfter),
    dhuhr: shift(base.dhuhr, offsets.dhuhrMinAfter),
    asr: shift(base.asr, offsets.asrMinAfter),
    maghrib: shift(base.maghrib, offsets.maghribMinAfter),
    isha: shift(base.isha, offsets.ishaMinAfter),
    flags: base.flags,
  );
}
