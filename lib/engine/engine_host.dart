// Bismillah Ar-Rahman Ar-Raheem. Ash-hadu an laa ilaaha illa-Llah wahdaHu
// lasharikalaHu, wa ash-hadu anna Muhammadan Abduhu wa Rasooluh.
//
// EngineHost — the ONE engine VM host for Edition B.
//
// A single QuickJS/JavaScriptCore runtime (flutter_js — a JavaScript engine
// host, NOT a WebView) is created lazily and reused by every provider and
// screen through `EngineHost.instance`. `load()` is idempotent and memoized:
// it evaluates the pinned BirrBrowserEngine bundle (sha256 recorded in
// assets/engine/birr-engine.sha256 and re-verified in CI), installs the host
// glue (lib/engine/host_glue.dart), registers the Dart-side channel handlers
// (birrHttp / birrKv / birrClock / birrLog in lib/engine/host_bindings.dart),
// and verifies the engine's API contract before any screen is allowed to use
// it. There is exactly one VM and exactly one Dart API to it — no second
// engine stack anywhere in the app.
//
// All engine calls go through the glue's JSON bridge:
//   evalString      -> raw VM string result (used by corpus search JSON)
//   evalJson        -> decoded JSON value (null/Map/List/num/bool/String)
//   evalJsonObject  -> decoded JSON object (Map) or EngineCallException
// Engine computations are synchronous pure functions; async engine tasks
// (page fetch) use the __birrStart mailbox polled from Dart.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';

import 'host_bindings.dart';
import 'host_glue.dart';

/// Typed failure of an engine call. The engine's own error text (including
/// UrlParseError codes like IDNA_UNIMPLEMENTED) is carried verbatim.
class EngineCallException implements Exception {
  const EngineCallException(this.message);
  final String message;

  @override
  String toString() => 'EngineCallException: $message';
}

/// Ensures the glue always deals with a promise from `sendMessage`.
///
/// flutter_js exposes a `sendMessage(channel, payload)` global to the VM; its
/// reply may be a plain value or a promise depending on the platform runtime.
/// The glue chains `.then()` on every channel call, so the shim normalizes
/// the native reply into `Promise.resolve(reply)` before the glue is loaded.
const String _sendMessageShim = r'''
(function () {
  'use strict';
  if (typeof globalThis.__birrNativeSendMessage === 'undefined') {
    if (typeof globalThis.sendMessage === 'function') {
      globalThis.__birrNativeSendMessage = globalThis.sendMessage;
    } else {
      globalThis.__birrNativeSendMessage = function (channel) {
        return Promise.reject(new Error('birr host channel "' + String(channel) + '" unavailable in this VM'));
      };
    }
    globalThis.sendMessage = function (channel, payload) {
      try {
        return Promise.resolve(globalThis.__birrNativeSendMessage(String(channel), String(payload === undefined ? '' : payload)));
      } catch (e) {
        return Promise.reject(e);
      }
    };
  }
})();
true;
''';

class EngineHost {
  EngineHost._(this._runtime);

  static final EngineHost instance = EngineHost._(getJavascriptRuntime());

  final JavascriptRuntime _runtime;

  Future<void>? _loading;
  bool _loaded = false;

  /// Whether the bundle + glue are evaluated and the contract verified.
  bool get isLoaded => _loaded;

  /// Idempotent boot: evaluates the engine bundle, the sendMessage shim, the
  /// host glue, registers channel handlers, and verifies the API contract.
  /// Concurrent callers share one future; a failed boot resets it so a retry
  /// is possible (surfaced honestly in the UI, never hidden).
  Future<void> load() {
    if (_loaded) {
      return Future<void>.value();
    }
    return _loading ??= _doLoad().whenComplete(() => _loading = null);
  }

  Future<void> _doLoad() async {
    final String bundle = await rootBundle.loadString('assets/engine/birr-engine.js');

    _registerChannels();

    final JsEvalResult shimResult = await _runtime.evaluateAsync(_sendMessageShim);
    if (shimResult.isError) {
      throw const EngineCallException('engine host: sendMessage shim failed to install');
    }

    final JsEvalResult bundleResult = await _runtime.evaluateAsync(bundle);
    if (bundleResult.isError) {
      throw EngineCallException(
        'BirrBrowserEngine bundle failed to evaluate: ${bundleResult.stringResult}',
      );
    }

    final JsEvalResult glueResult = await _runtime.evaluateAsync(HostGlue.source);
    if (glueResult.isError) {
      throw EngineCallException(
        'host glue failed to evaluate: ${glueResult.stringResult}',
      );
    }

    final JsEvalResult contract = _runtime.evaluate(
      'typeof BirrEngine === "object" && typeof BirrEngine.parseUrl === "function"'
      ' && typeof __birrStart === "function" && typeof __birrEngineInfo === "function"'
      ' && typeof __birrCorpusSearch === "function" && typeof sendMessage === "function"',
    );
    if (contract.isError || contract.stringResult != 'true') {
      throw const EngineCallException(
        'BirrBrowserEngine API contract failed in the JS VM',
      );
    }

    _loaded = true;
  }

  /// Dart-side channel handlers the VM reaches through `sendMessage`.
  /// Replies are JSON strings (the glue JSON.parse's string replies).
  void _registerChannels() {
    _runtime.onMessage('birrHttp', (dynamic args) async {
      return jsonEncode(await hostHttpFetch(_decodeArgs(args)));
    });
    _runtime.onMessage('birrKv', (dynamic args) async {
      return jsonEncode(await hostKvOperation(_decodeArgs(args)));
    });
    _runtime.onMessage('birrClock', (dynamic args) async {
      return jsonEncode(<String, dynamic>{
        'epochMs': DateTime.now().millisecondsSinceEpoch,
      });
    });
    _runtime.onMessage('birrLog', (dynamic args) async {
      final Map<String, dynamic> payload = _decodeArgs(args);
      final String level = payload['level'] is String ? payload['level'] as String : 'info';
      final String message = payload['message'] is String ? payload['message'] as String : '';
      debugPrint('[BirrEngine/$level] $message');
      return jsonEncode(<String, dynamic>{'ok': true});
    });
  }

  /// flutter_js may deliver the channel message as a raw JSON string or as an
  /// already-decoded map (platform dependent); both are accepted.
  static Map<String, dynamic> _decodeArgs(dynamic args) {
    if (args is Map<String, dynamic>) {
      return args;
    }
    if (args is Map) {
      return Map<String, dynamic>.from(args);
    }
    if (args is String && args.isNotEmpty) {
      final dynamic decoded = jsonDecode(args);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    }
    return <String, dynamic>{};
  }

  // ------------------------------------------------------------------
  // Low-level evaluation API used by EngineBridge. Every call goes through
  // runtime.evaluate, which also pumps the VM job queue (measured behavior
  // recorded in docs/ENGINE-INTEGRATION.md section 7), so mailbox tasks
  // progress while Dart polls.
  // ------------------------------------------------------------------

  /// Raw VM string result (used by the corpus search bridge which returns a
  /// JSON string from the VM).
  String evalString(String expression) {
    final JsEvalResult result = _runtime.evaluate(expression);
    if (result.isError) {
      throw EngineCallException(result.stringResult);
    }
    return result.stringResult;
  }

  /// Evaluate and JSON-decode the result. An empty result decodes to null.
  dynamic evalJson(String expression) {
    final String raw = evalString(expression);
    if (raw.isEmpty) {
      return null;
    }
    return jsonDecode(raw);
  }

  /// Evaluate and require a JSON object back (engine info, hijri maps, salah
  /// maps, pending task states, ...).
  Map<String, dynamic> evalJsonObject(String expression) {
    final dynamic value = evalJson(expression);
    if (value is Map<String, dynamic>) {
      return value;
    }
    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }
    throw EngineCallException(
      'engine call returned ${value?.runtimeType ?? 'null'} where an object was required',
    );
  }
}
