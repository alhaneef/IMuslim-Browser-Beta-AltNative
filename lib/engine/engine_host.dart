// EngineHost — loads the BirrBrowserEngine bundle into a standalone JS VM.
// Bismillah Ar-Rahman Ar-Raheem.
//
// Edition B law: the engine runs inside flutter_js (QuickJS on Android/Linux/
// Windows, JavaScriptCore on iOS/macOS). flutter_js is a JavaScript ENGINE
// host, not a WebView: it has no HTML renderer, no DOM APIs exposed to pages,
// and no network stack of its own. All web logic (URL parsing, page fetching
// orchestration, HTML tokenizing/tree building, DOM extraction) executes as
// plain JS against the bundled BirrEngine global; the Dart layer renders the
// engine's parsed output with native Flutter widgets and provides host
// bindings (httpFetch, storage, now, log).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';

import 'host_bindings.dart';
import 'host_glue.dart';

/// Raised when a JS evaluation fails inside the engine VM.
class EngineCallException implements Exception {
  EngineCallException(this.message);
  final String message;

  @override
  String toString() => 'EngineCallException: $message';
}

/// Honest load telemetry recorded once at VM boot and surfaced in the UI.
class HostRuntimeStats {
  int bundleBytes = 0;
  int loadMillis = 0;
}

/// Raised when the engine bundle cannot be loaded at all.
class EngineHostException implements Exception {
  EngineHostException(this.message);
  final String message;

  @override
  String toString() => 'EngineHostException: $message';
}

/// Channel payload decoding shared by every host binding.
Map<String, dynamic> decodeChannelPayload(dynamic args) {
  if (args is String) {
    final dynamic decoded = jsonDecode(args);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    throw EngineHostException(
      'channel payload decoded to ${decoded.runtimeType}, expected object',
    );
  }
  if (args is Map) {
    return Map<String, dynamic>.from(args);
  }
  throw EngineHostException(
    'unexpected channel payload type: ${args.runtimeType}',
  );
}

/// Singleton host for the engine JS VM.
class EngineHost {
  EngineHost._();
  static final EngineHost instance = EngineHost._();

  JavascriptRuntime? _runtime;
  Future<void>? _loading;

  /// Runtime stats recorded at load time (honest telemetry, surfaced in UI).
  final HostRuntimeStats stats = HostRuntimeStats();

  JavascriptRuntime? get runtimeOrNull => _runtime;

  bool get isLoaded => _runtime != null;

  /// Load (idempotent): bundle + glue, register host channels.
  Future<JavascriptRuntime> load() {
    final JavascriptRuntime? existing = _runtime;
    if (existing != null) return Future<JavascriptRuntime>.value(existing);
    return _loading ??= _loadNow().then((_) async => _runtime!);
  }

  Future<void> _loadNow() async {
    final Stopwatch stopwatch = Stopwatch()..start();
    final JavascriptRuntime rt = getJavascriptRuntime();
    final String bundle = await rootBundle.loadString('assets/engine/birr-engine.js');
    final JsEvalResult bundleResult = await rt.evaluateAsync(bundle);
    _pump(rt);
    if (bundleResult.isError) {
      throw EngineHostException(
        'birr-engine.js failed to evaluate in the JS VM: ${bundleResult.string}',
      );
    }
    final String glue = HostGlue.source;
    final JsEvalResult glueResult = await rt.evaluateAsync(glue);
    _pump(rt);
    if (glueResult.isError) {
      throw EngineHostException(
        'host glue failed to evaluate in the JS VM: ${glueResult.string}',
      );
    }
    _registerChannels(rt);
    stats.bundleBytes = utf8.encode(bundle).length;
    stats.loadMillis = stopwatch.elapsedMilliseconds;
    _runtime = rt;
  }

  /// Best-effort microtask pump that works with both sync and async
  /// flutter_js job-queue APIs.
  void _pump(JavascriptRuntime rt) {
    try {
      final dynamic pumped = rt.executePendingJob();
      if (pumped is Future) {
        pumped.then<void>((_) {}, onError: (Object _) {});
      }
    } catch (_) {
      // executePendingJob is best-effort; plain (non-promise) evaluations
      // already carry their result on the JsEvalResult.
    }
  }

  void _registerChannels(JavascriptRuntime rt) {
    rt.onMessage('birrHttp', (dynamic args) async {
      final Map<String, dynamic> payload = decodeChannelPayload(args);
      return jsonEncode(await hostHttpFetch(payload));
    });
    rt.onMessage('birrKv', (dynamic args) async {
      final Map<String, dynamic> payload = decodeChannelPayload(args);
      return jsonEncode(await hostKvOperation(payload));
    });
    rt.onMessage('birrClock', (dynamic args) {
      return jsonEncode(<String, dynamic>{'epochMs': DateTime.now().millisecondsSinceEpoch});
    });
    rt.onMessage('birrLog', (dynamic args) {
      try {
        final Map<String, dynamic> payload = decodeChannelPayload(args);
        final String level = payload['level'] is String ? payload['level'] as String : 'info';
        final String message = payload['message'] is String ? payload['message'] as String : '';
        debugPrint('[BirrEngine/$level] $message');
      } catch (Object error) {
        debugPrint('[BirrEngine/log] malformed log payload: $error');
      }
      return jsonEncode(<String, dynamic>{'ok': true});
    });
  }

  /// Evaluate one JS expression and return its value parsed from JSON.
  ///
  /// The expression must produce a JSON-serializable value; the call wraps it
  /// in JSON.stringify on the JS side so the bridge stays exact for objects,
  /// arrays, strings and numbers.
  Future<dynamic> evalJson(String expression) async {
    final JavascriptRuntime rt = await load();
    final JsEvalResult result = await rt.evaluateAsync('JSON.stringify($expression)');
    _pump(rt);
    if (result.isError) {
      throw EngineCallException('JS error while evaluating: ${result.string}');
    }
    final String text = result.string;
    if (text == 'undefined' || text.isEmpty) return null;
    return jsonDecode(text);
  }

  /// Typed variant of [evalJson] that guarantees an object result.
  Future<Map<String, dynamic>> evalJsonObject(String expression) async {
    final dynamic value = await evalJson(expression);
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    throw EngineCallException(
      'expected object from engine, got ${value?.runtimeType ?? 'null'}',
    );
  }

  /// Evaluate for a raw string result (used by the page/search bridge, which
  /// return JSON strings produced inside the VM).
  Future<String> evalString(String expression) async {
    final JavascriptRuntime rt = await load();
    final JsEvalResult result = await rt.evaluateAsync(expression);
    _pump(rt);
    if (result.isError) {
      throw EngineCallException('JS error while evaluating: ${result.string}');
    }
    return result.string;
  }
}
