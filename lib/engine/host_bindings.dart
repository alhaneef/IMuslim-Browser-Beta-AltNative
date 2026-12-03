// Dart host bindings served to the engine VM over the birrHttp/birrKv channels.
// Bismillah Ar-Rahman Ar-Raheem.
//
// - httpFetch: real HTTP via dart:io HttpClient with the platform TLS stack
//   (SecureSocket / OS trust store). Redirects are NOT followed here: the
//   engine's fetchDocument owns the redirect policy (max 20, method rewrite,
//   cross-origin credential stripping) and drives this binding per hop.
// - storage: durable key-value storage backed by sqflite (Edition B storage
//   law: one SQLite layer, nothing hardcoded, nothing in memory that claims
//   to be durable). The VM's keys live in the engine_kv table of the single
//   app database (lib/data/app_db.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sqflite/sqflite.dart' show ConflictAlgorithm, Database;

import '../data/app_db.dart';

/// Maximum response body bytes accepted by the Dart transport (defense in
/// depth; the engine enforces its own limit in fetchDocument).
const int birrHostMaxBodyBytes = 8 * 1024 * 1024;

/// Opens (once) the SQLite database that backs the engine KV binding.
Future<Database> openEngineKvDatabase() => openAppDatabase();

/// Perform one HTTP hop requested by the engine VM.
///
/// Request payload: { url, method, headers: {k: v}, body? }
/// Response payload: { status, statusText, headers: [[k, v]...], bodyBase64,
/// finalUrl, error? }
Future<Map<String, dynamic>> hostHttpFetch(Map<String, dynamic> payload) async {
  final String url = payload['url'] is String ? payload['url'] as String : '';
  final String method = payload['method'] is String ? payload['method'] as String : 'GET';
  if (url.isEmpty) {
    return <String, dynamic>{'error': 'EMPTY_URL', 'message': 'host httpFetch: url missing'};
  }
  final HttpClient client = HttpClient()
    ..userAgent = 'IMuslimBrowser/0.1.0 (Edition B AltNative; BirrBrowserEngine host)'
    ..connectionTimeout = const Duration(seconds: 20)
    ..followRedirects = false
    ..autoUncompress = true;
  try {
    final Uri uri = Uri.parse(url);
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      return <String, dynamic>{
        'error': 'UNSUPPORTED_SCHEME',
        'message': 'host transport fetches http/https only, got "${uri.scheme}"',
      };
    }
    final HttpClientRequest request = await client.openUrl(method.toUpperCase(), uri);
    final dynamic headers = payload['headers'];
    if (headers is Map) {
      headers.forEach((dynamic key, dynamic value) {
        if (key is String && value is String && !const <String>{
          'host',
          'content-length',
          'accept-encoding',
        }.contains(key.toLowerCase())) {
          request.headers.add(key, value);
        }
      });
    }
    final dynamic body = payload['body'];
    if (body is String && body.isNotEmpty && (method.toUpperCase() == 'POST' || method.toUpperCase() == 'PUT')) {
      request.add(utf8.encode(body));
    }
    final HttpClientResponse response = await request.close().timeout(
      const Duration(seconds: 25),
    );
    final List<int> bytes = <int>[];
    await for (final List<int> chunk in response) {
      bytes.addAll(chunk);
      if (bytes.length > birrHostMaxBodyBytes) {
        return <String, dynamic>{
          'error': 'BODY_TOO_LARGE',
          'message': 'host transport body exceeded $birrHostMaxBodyBytes bytes',
        };
      }
    }
    final List<List<String>> headerPairs = <List<String>>[];
    response.headers.forEach((String name, List<String> values) {
      for (final String value in values) {
        headerPairs.add(<String>[name, value]);
      }
    });
    return <String, dynamic>{
      'status': response.statusCode,
      'statusText': response.reasonPhrase ?? '',
      'headers': headerPairs,
      'bodyBase64': base64Encode(bytes),
      'finalUrl': response.redirects.isEmpty ? url : response.redirects.last.location.toString(),
    };
  } on TimeoutException catch (error) {
    return <String, dynamic>{'error': 'TIMEOUT', 'message': error.message ?? 'timeout'};
  } on SocketException catch (error) {
    return <String, dynamic>{'error': 'NETWORK', 'message': error.message};
  } on HandshakeException catch (error) {
    return <String, dynamic>{'error': 'TLS', 'message': error.message};
  } catch (Object error) {
    return <String, dynamic>{'error': 'NETWORK', 'message': error.toString()};
  } finally {
    client.close(force: true);
  }
}

/// Durable key-value operations requested by the engine VM, backed by sqflite.
///
/// Payload: { op: 'get'|'set'|'delete'|'keys', key?, value? }
Future<Map<String, dynamic>> hostKvOperation(Map<String, dynamic> payload) async {
  final String op = payload['op'] is String ? payload['op'] as String : '';
  try {
    final Database db = await openEngineKvDatabase();
    switch (op) {
      case 'get':
        final String key = payload['key'] is String ? payload['key'] as String : '';
        final List<Map<String, Object?>> rows = await db.query(
          'engine_kv', where: 'key = ?', whereArgs: <String>[key], limit: 1);
        final bool found = rows.isNotEmpty;
        return <String, dynamic>{
          'ok': true,
          'found': found,
          'value': found ? (rows.first['value'] as String? ?? '') : '',
        };
      case 'set':
        final String key = payload['key'] is String ? payload['key'] as String : '';
        final String value = payload['value'] is String ? payload['value'] as String : '';
        await db.insert(
          'engine_kv',
          <String, Object?>{'key': key, 'value': value},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        return <String, dynamic>{'ok': true};
      case 'delete':
        final String key = payload['key'] is String ? payload['key'] as String : '';
        await db.delete('engine_kv', where: 'key = ?', whereArgs: <String>[key]);
        return <String, dynamic>{'ok': true};
      case 'keys':
        final List<Map<String, Object?>> rows = await db.query('engine_kv', columns: <String>['key']);
        return <String, dynamic>{'ok': true, 'keys': rows.map((Map<String, Object?> r) => r['key']).toList()};
      default:
        return <String, dynamic>{'ok': false, 'error': 'UNKNOWN_OP', 'message': 'op "$op"'};
    }
  } catch (Object error) {
    return <String, dynamic>{'ok': false, 'error': 'STORAGE', 'message': error.toString()};
  }
}

/// The engine VM's durable keys live in `engine_kv` of the single app
/// database; the schema and every other table are owned by
/// lib/data/app_db.dart (createAppTables).
