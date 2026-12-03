// EngineBridge — typed Dart API over the engine VM.
// Bismillah Ar-Rahman Ar-Raheem.
//
// Every method here crosses into the JS runtime hosting BirrEngine; nothing
// reimplements engine logic in Dart. Pure-Dart twins of the intl algorithms
// live in lib/core/ and are cross-verified against the engine in tests
// (docs/VERIFICATION.md); the ENGINE remains the source used by the browser
// chrome (URL parsing, page pipeline) while the pure-Dart layer powers the
// always-available Islamic apps (they must work even if the VM fails to boot).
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
class EngineBridge {
  const EngineBridge();

  /// Name/version/export-count reported by the bundle itself.
  Future<Map<String, dynamic>> engineInfo() =>
      EngineHost.instance.evalJsonObject('__birrEngineInfo()');

  /// WHATWG URL parse through the engine (throws EngineCallException on
  /// invalid input, including the engine's typed IDNA_UNIMPLEMENTED case).
  Future<Map<String, dynamic>> parseUrl(String input) async {
    try {
      return await EngineHost.instance.evalJsonObject('__birrParseUrl(${jsonEncode(input)})');
    } on EngineCallException {
      rethrow;
    }
  }

  /// Resolve an href against a base URL using the engine's URL machinery.
  Future<String> resolveUrl(String href, String base) async {
    final dynamic value = await EngineHost.instance.evalJson(
      '__birrResolveUrl({ href: ${jsonEncode(href)}, base: ${jsonEncode(base)} })',
    );
    if (value is String && value.isNotEmpty) return value;
    throw EngineCallException('engine could not resolve href "$href" against "$base"');
  }

  /// Full page fetch + parse pipeline inside the VM. Returns the extraction
  /// JSON (url, status, title, dir, headings, blocks, links, error).
  Future<Map<String, dynamic>> fetchPage(String url) async {
    final dynamic value = await _runTask('__birrPageFetch', <String, dynamic>{'url': url});
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    throw EngineCallException('page fetch returned ${value?.runtimeType ?? 'null'}');
  }

  /// Load the Qur'an corpus into the VM (chapters + ayat JSON strings).
  Future<int> loadQuranCorpus(String chaptersJson, String ayatJson) async {
    final dynamic value = await EngineHost.instance.evalJson(
      '__birrLoadQuran(${jsonEncode(chaptersJson)}, ${jsonEncode(ayatJson)})',
    );
    if (value is int) return value;
    if (value is num) return value.toInt();
    throw EngineCallException('quran load returned ${value?.runtimeType ?? 'null'}');
  }

  /// Begin a chunked hadith corpus load (sections metadata first).
  Future<bool> hadithCorpusBegin(String name, String sectionsJson) async {
    final dynamic value = await EngineHost.instance.evalJson(
      "__birrHadithBegin(${jsonEncode(name)}, ${jsonEncode(sectionsJson)})",
    );
    return value == true;
  }

  Future<int> hadithCorpusChunk(String name, String chunkJson) async {
    final dynamic value = await EngineHost.instance.evalJson(
      "__birrHadithChunk(${jsonEncode(name)}, ${jsonEncode(chunkJson)})",
    );
    if (value is int) return value;
    if (value is num) return value.toInt();
    return 0;
  }

  Future<int> hadithCorpusFinish(String name) async {
    final dynamic value = await EngineHost.instance
        .evalJson("__birrHadithFinish(${jsonEncode(name)})");
    if (value is int) return value;
    if (value is num) return value.toInt();
    return 0;
  }

  /// Which corpora are resident in the VM right now.
  Future<Map<String, dynamic>> corpusState() =>
      EngineHost.instance.evalJsonObject('globalThis.__birrCorpusState()');

  /// Engine-hosted corpus search (runs inside the VM over resident corpora).
  Future<Map<String, dynamic>> corpusSearch(String query, {int limit = 50}) async {
    final String raw = await EngineHost.instance
        .evalString('__birrCorpusSearch(${jsonEncode(query)}, $limit)');
    final dynamic decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw EngineCallException('corpus search returned ${decoded.runtimeType}');
  }

  /// Engine session KV (durable via the Hive host binding).
  Future<String?> kvGet(String key) async {
    final dynamic value =
        await EngineHost.instance.evalJson('__birrKvGet(${jsonEncode(key)})');
    return value is String ? value : null;
  }

  Future<bool> kvSet(String key, String value) async {
    final dynamic value = await EngineHost.instance
        .evalJson('__birrKvSet(${jsonEncode(key)}, ${jsonEncode(value)})');
    return value == true;
  }
}
