// EngineBridge — typed Dart API over the engine VM.
// Bismillah Ar-Rahman Ar-Raheem.
//
// Every method here crosses into the JS runtime hosting BirrEngine; nothing
// reimplements engine logic in Dart for app flows. The ENGINE is the source
// used by the browser chrome (URL parsing, page pipeline) AND by the Islamic
// apps (Hijri, Salah, Qibla, Arabic shaping) through the bridges below.
// Pure-Dart twins of the intl algorithms live in lib/core/ for two honest,
// documented purposes: (1) cross-verification of the engine in tests
// (docs/VERIFICATION.md, test/engine_test.dart), and (2) an explicit,
// clearly-labeled offline fallback path that renders a "computed by the Dart
// twin" badge when the VM cannot boot — the UI never passes twin output off
// as engine output.
import 'dart:async';
import 'dart:convert';

import 'engine_host.dart';

/// Drives a promise-returning engine task through the __birrStart mailbox.
Future<dynamic> _runTask(
  String fnName,
  Map<String, dynamic> arg, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  final EngineHost host = EngineHost.instance;
  final String id = 't${DateTime.now().microsecondsSinceEpoch}';
  await host.evalJson(
    '__birrStart(${jsonEncode(id)}, ${jsonEncode(fnName)}, ${jsonEncode(jsonEncode(arg))})',
  );
  final DateTime deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    final Map<String, dynamic> state =
        await host.evalJsonObject('globalThis.__birrPendingState(${jsonEncode(id)})');
    final String status = state['status'] is String ? state['status'] as String : 'missing';
    if (status == 'done') {
      final String result = state['result'] is String ? state['result'] as String : '';
      return result.isEmpty ? null : jsonDecode(result);
    }
    if (status == 'error') {
      throw EngineCallException(
        state['error'] is String ? state['error'] as String : 'engine task failed',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
  throw EngineCallException('engine task "$fnName" timed out after ${timeout.inSeconds}s');
}

/// Typed engine calls used by the app.
///
/// Every method guarantees the VM is booted first (`EngineHost.instance.load()`
/// is idempotent and memoized), so no screen can ever evaluate against an
/// unloaded runtime.
class EngineBridge {
  const EngineBridge();

  /// Name/version/export-count reported by the bundle itself.
  Future<Map<String, dynamic>> engineInfo() async {
    await EngineHost.instance.load();
    return EngineHost.instance.evalJsonObject('__birrEngineInfo()');
  }

  /// WHATWG URL parse through the engine (typed errors surfaced verbatim,
  /// including the engine's typed IDNA_UNIMPLEMENTED case).
  Future<Map<String, dynamic>> parseUrl(String input) async {
    await EngineHost.instance.load();
    try {
      return await EngineHost.instance.evalJsonObject('__birrParseUrl(${jsonEncode(input)})');
    } on EngineCallException {
      rethrow;
    }
  }

  /// Resolve an href against a base URL using the engine's URL machinery.
  Future<String> resolveUrl(String href, String base) async {
    await EngineHost.instance.load();
    final dynamic value = await EngineHost.instance.evalJson(
      '__birrResolveUrl({ href: ${jsonEncode(href)}, base: ${jsonEncode(base)} })',
    );
    if (value is String && value.isNotEmpty) return value;
    throw EngineCallException('engine could not resolve href "$href" against "$base"');
  }

  /// Full page fetch + parse pipeline inside the VM. Returns the extraction
  /// JSON (url, status, title, dir, headings, blocks, links, error).
  Future<Map<String, dynamic>> fetchPage(String url) async {
    await EngineHost.instance.load();
    final dynamic value = await _runTask('__birrPageFetch', <String, dynamic>{'url': url});
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    throw EngineCallException('page fetch returned ${value?.runtimeType ?? 'null'}');
  }

  /// Load the Qur'an corpus into the VM (chunked residency: chapters first,
  /// then ayat in chunks so no single eval exceeds QuickJS source limits).
  Future<int> quranCorpusBegin(String chaptersJson) async {
    await EngineHost.instance.load();
    final dynamic value = await EngineHost.instance
        .evalJson('__birrQuranBegin(${jsonEncode(chaptersJson)})');
    if (value is num) return value.toInt();
    throw EngineCallException('quran begin returned ${value?.runtimeType ?? 'null'}');
  }

  Future<int> quranCorpusChunk(String ayatJson) async {
    await EngineHost.instance.load();
    final dynamic value = await EngineHost.instance
        .evalJson('__birrQuranChunk(${jsonEncode(ayatJson)})');
    if (value is num) return value.toInt();
    return -1;
  }

  /// Begin a chunked hadith corpus load (sections metadata first).
  Future<bool> hadithCorpusBegin(String name, String sectionsJson) async {
    await EngineHost.instance.load();
    final dynamic value = await EngineHost.instance.evalJson(
      "__birrHadithBegin(${jsonEncode(name)}, ${jsonEncode(sectionsJson)})",
    );
    return value == true;
  }

  Future<int> hadithCorpusChunk(String name, String chunkJson) async {
    await EngineHost.instance.load();
    final dynamic value = await EngineHost.instance.evalJson(
      "__birrHadithChunk(${jsonEncode(name)}, ${jsonEncode(chunkJson)})",
    );
    if (value is int) return value;
    if (value is num) return value.toInt();
    return 0;
  }

  Future<int> hadithCorpusFinish(String name) async {
    await EngineHost.instance.load();
    final dynamic value = await EngineHost.instance
        .evalJson("__birrHadithFinish(${jsonEncode(name)})");
    if (value is int) return value;
    if (value is num) return value.toInt();
    return 0;
  }

  /// Which corpora are resident in the VM right now.
  Future<Map<String, dynamic>> corpusState() async {
    await EngineHost.instance.load();
    return EngineHost.instance.evalJsonObject('globalThis.__birrCorpusState()');
  }

  /// Engine-hosted corpus search (runs inside the VM over resident corpora).
  Future<Map<String, dynamic>> corpusSearch(String query, {int limit = 50}) async {
    await EngineHost.instance.load();
    final String raw = await EngineHost.instance
        .evalString('__birrCorpusSearch(${jsonEncode(query)}, $limit)');
    final dynamic decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw EngineCallException('corpus search returned ${decoded.runtimeType}');
  }

  /// Engine session KV (durable via the sqflite host binding).
  Future<String?> kvGet(String key) async {
    await EngineHost.instance.load();
    final dynamic value =
        await EngineHost.instance.evalJson('__birrKvGet(${jsonEncode(key)})');
    return value is String ? value : null;
  }

  Future<bool> kvSet(String key, String value) async {
    await EngineHost.instance.load();
    final dynamic value = await EngineHost.instance
        .evalJson('__birrKvSet(${jsonEncode(key)}, ${jsonEncode(value)})');
    return value == true;
  }
}

// ---------------------------------------------------------------------------
// intl compute through the engine (hijri / salah / qibla / arabic shaping).
// These are thin typed wrappers over the glue bridges in host_glue.dart; the
// ENGINE's algorithms are the only source used by the app screens. NaN prayer
// minutes arrive as null through JSON (see host_glue.dart).
// ---------------------------------------------------------------------------

/// Engine Hijri conversion result ({hy, hm, hd, monthName, monthNameAr,
/// dayOfWeek, dayOfWeekIndex, source}).
class EngineHijriDate {
  const EngineHijriDate({
    required this.hy,
    required this.hm,
    required this.hd,
    required this.monthName,
    required this.monthNameAr,
    required this.dayOfWeek,
    required this.dayOfWeekIndex,
    required this.source,
  });

  factory EngineHijriDate.fromMap(Map<String, dynamic> map) => EngineHijriDate(
        hy: map['hy'] as int,
        hm: map['hm'] as int,
        hd: map['hd'] as int,
        monthName: map['monthName'] as String? ?? '',
        monthNameAr: map['monthNameAr'] as String? ?? '',
        dayOfWeek: map['dayOfWeek'] as String? ?? '',
        dayOfWeekIndex: map['dayOfWeekIndex'] is num
            ? (map['dayOfWeekIndex'] as num).toInt()
            : 0,
        source: map['source'] as String? ?? '',
      );

  final int hy;
  final int hm;
  final int hd;
  final String monthName;
  final String monthNameAr;
  final String dayOfWeek;
  final int dayOfWeekIndex;
  final String source;

  @override
  String toString() => '$hd $monthName $hy AH';
}

/// Engine salah result: minutes since local midnight, null when the event is
/// astronomically undefined at this latitude (polar cases).
class EngineSalahTimes {
  const EngineSalahTimes({
    required this.minutes,
    required this.flags,
  });

  factory EngineSalahTimes.fromMap(Map<String, dynamic> map) {
    int? minutesOf(dynamic value) => value is num ? value.toInt() : null;
    final Map<String, dynamic> rawFlags = map['flags'] is Map<String, dynamic>
        ? map['flags'] as Map<String, dynamic>
        : <String, dynamic>{};
    return EngineSalahTimes(
      minutes: <String, int?>{
        'fajr': minutesOf(map['fajr']),
        'sunrise': minutesOf(map['sunrise']),
        'dhuhr': minutesOf(map['dhuhr']),
        'asr': minutesOf(map['asr']),
        'maghrib': minutesOf(map['maghrib']),
        'isha': minutesOf(map['isha']),
      },
      flags: <String, bool>{
        for (final MapEntry<String, dynamic> entry in rawFlags.entries)
          entry.key: entry.value == true,
      },
    );
  }

  final Map<String, int?> minutes;
  final Map<String, bool> flags;

  int? operator [](String prayer) => minutes[prayer];

  String hhmm(String prayer) {
    final int? m = minutes[prayer];
    if (m == null) {
      return '--:--';
    }
    final int normalized = ((m % 1440) + 1440) % 1440;
    return '${(normalized ~/ 60).toString().padLeft(2, '0')}:'
        '${(normalized % 60).toString().padLeft(2, '0')}';
  }
}

extension EngineIntlBridge on EngineBridge {
  /// Gregorian to Hijri through the engine (Umm al-Qura with tabular fallback).
  Future<EngineHijriDate> toHijri(int y, int m, int d) async {
    await EngineHost.instance.load();
    final Map<String, dynamic> map = await EngineHost.instance
        .evalJsonObject('__birrToHijri({ y: $y, m: $m, d: $d })');
    return EngineHijriDate.fromMap(map);
  }

  /// Hijri to Gregorian through the engine. Returns {y, m, d}.
  Future<Map<String, int>> fromHijri(int hy, int hm, int hd) async {
    await EngineHost.instance.load();
    final dynamic value = await EngineHost.instance
        .evalJson('__birrFromHijri({ hy: $hy, hm: $hm, hd: $hd })');
    if (value is Map) {
      return <String, int>{
        'y': (value['y'] as num).toInt(),
        'm': (value['m'] as num).toInt(),
        'd': (value['d'] as num).toInt(),
      };
    }
    throw EngineCallException('fromHijri returned ${value.runtimeType}');
  }

  /// Length (29 or 30) of a Hijri month through the engine.
  Future<int> hijriMonthLength(int hy, int hm) async {
    await EngineHost.instance.load();
    final dynamic value = await EngineHost.instance
        .evalJson('__birrHijriMonthLength({ hy: $hy, hm: $hm })');
    if (value is num) {
      return value.toInt();
    }
    throw EngineCallException('hijriMonthLength returned ${value.runtimeType}');
  }

  /// Umm al-Qura supported Gregorian range through the engine
  /// ({start: {y,m,d}, end: {y,m,d}}).
  Future<Map<String, dynamic>> ummAlQuraRange() async {
    await EngineHost.instance.load();
    return EngineHost.instance.evalJsonObject('__birrUmmAlQuraRange()');
  }

  /// Salah times through the engine `computeSalahTimes`.
  ///
  /// input: {lat, lon, timezoneMinutes, date: {y, m, d}, method,
  ///         asrFactor?, highLatRule?, elevationM?, ramadan?}
  Future<EngineSalahTimes> computeSalahTimes(Map<String, dynamic> input) async {
    await EngineHost.instance.load();
    final Map<String, dynamic> map = await EngineHost.instance
        .evalJsonObject('__birrComputeSalahTimes(${jsonEncode(input)})');
    return EngineSalahTimes.fromMap(map);
  }

  /// Base + Iqamah times through the engine `computeWithIqamah`.
  Future<Map<String, EngineSalahTimes>> computeWithIqamah(
    Map<String, dynamic> input,
    Map<String, dynamic> iqamah,
  ) async {
    await EngineHost.instance.load();
    final Map<String, dynamic> map = await EngineHost.instance.evalJsonObject(
      '__birrComputeWithIqamah({ input: ${jsonEncode(input)}, iqamah: ${jsonEncode(iqamah)} })',
    );
    final Map<String, dynamic> base =
        map['base'] is Map<String, dynamic> ? map['base'] as Map<String, dynamic> : <String, dynamic>{};
    final Map<String, dynamic> iq =
        map['iqamah'] is Map<String, dynamic> ? map['iqamah'] as Map<String, dynamic> : <String, dynamic>{};
    return <String, EngineSalahTimes>{
      'base': EngineSalahTimes.fromMap(base),
      'iqamah': EngineSalahTimes.fromMap(iq),
    };
  }

  /// Qibla bearing in degrees true north through the engine.
  Future<double> qiblaBearing(double lat, double lon) async {
    await EngineHost.instance.load();
    final dynamic value = await EngineHost.instance
        .evalJson('__birrQiblaBearing({ lat: $lat, lon: $lon })');
    if (value is num) {
      return value.toDouble();
    }
    throw EngineCallException('qiblaBearing returned ${value.runtimeType}');
  }

  /// Qibla bearing adjusted for magnetic declination through the engine.
  Future<double> qiblaBearingMagnetic(
      double lat, double lon, double declinationDeg) async {
    await EngineHost.instance.load();
    final dynamic value = await EngineHost.instance.evalJson(
      '__birrQiblaBearingMagnetic({ lat: $lat, lon: $lon, declinationDeg: $declinationDeg })',
    );
    if (value is num) {
      return value.toDouble();
    }
    throw EngineCallException(
        'qiblaBearingMagnetic returned ${value.runtimeType}');
  }

  /// Arabic presentation-form shaping through the engine `shapeArabic`.
  /// (Flutter's text stack shapes Arabic natively; this bridge is used by the
  /// engine-info surface to demonstrate the engine's own shaping output.)
  Future<String> shapeArabic(String text) async {
    await EngineHost.instance.load();
    final dynamic value = await EngineHost.instance
        .evalJson('__birrShapeArabic(${jsonEncode(text)})');
    if (value is String) {
      return value;
    }
    throw EngineCallException('shapeArabic returned ${value.runtimeType}');
  }
}
