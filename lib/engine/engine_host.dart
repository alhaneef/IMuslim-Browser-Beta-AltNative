// BismiLLAH Ar-Rahman Ar-Roheem.
// EngineHost — the single flutter_js VM hosting BirrBrowserEngine. Contract
// required by engine_bridge.dart: instance.load(), evalJson(), evalJsonObject().
import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';

class EngineHost {
  static final EngineHost instance = EngineHost._();
  EngineHost._();
  final JavascriptRuntime runtime = getJavascriptRuntime();
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    final src = await rootBundle.loadString('assets/engine/birr-engine.js');
    final r = runtime.evaluate(src);
    if (r.isError) throw StateError('BirrEngine bundle failed: ${r.stringResult}');
    final check = runtime.evaluate('typeof BirrEngine === "object" && typeof BirrEngine.parseUrl === "function"');
    if (check.stringResult != 'true') {
      throw StateError('BirrEngine API contract failed in the JS VM');
    }
    _loaded = true;
  }

  Future<String> evalJson(String expression) async {
    final r = runtime.evaluate(expression);
    if (r.isError) throw StateError('engine eval failed: ${r.stringResult}');
    return r.stringResult;
  }

  Future<Map<String, dynamic>> evalJsonObject(String expression) async {
    final s = await evalJson(expression);
    final v = s.isEmpty ? <String, dynamic>{} : jsonDecode(s);
    return v is Map<String, dynamic> ? v : Map<String, dynamic>.from(v as Map);
  }
}
