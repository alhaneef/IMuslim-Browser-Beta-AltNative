// Dart host bindings served to the engine VM over the birrHttp/birrKv channels.
// Bismillah Ar-Rahman Ar-Raheem.
//
// - httpFetch: real HTTP via dart:io HttpClient with the platform TLS stack
//   (SecureSocket / OS trust store). Redirects are NOT followed here: the
//   engine's fetchDocument owns the redirect policy (max 20, method rewrite,
//   cross-origin credential stripping) and drives this binding per hop.
// - storage: durable key-value storage backed by Hive (app box "engineKv"),
//   per the Edition B persistence law (sqflite/hive, nothing hardcoded).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:hive/hive.dart';

/// Maximum response body bytes accepted by the Dart transport (defense in
/// depth; the engine enforces its own limit in fetchDocument).
const int birrHostMaxBodyBytes = 8 * 1024 * 1024;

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
    if (method.toUpperCase() == 'POST' && body is String && body.isNotEmpty) {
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

/// Durable key-value operations requested by the engine VM, backed by Hive.
///
/// Payload: { op: 'get'|'set'|'delete'|'keys', key?, value? }
Future<Map<String, dynamic>> hostKvOperation(Map<String, dynamic> payload) async {
  final String op = payload['op'] is String ? payload['op'] as String : '';
  final Box<String> box = await Hive.openBox<String>('engineKv');
  switch (op) {
    case 'get':
      final String key = payload['key'] is String ? payload['key'] as String : '';
      return <String, dynamic>{'ok': true, 'found': box.containsKey(key), 'value': box.get(key) ?? ''};
    case 'set':
      final String key = payload['key'] is String ? payload['key'] as String : '';
      final String value = payload['value'] is String ? payload['value'] as String : '';
      await box.put(key, value);
      return <String, dynamic>{'ok': true};
    case 'delete':
      final String key = payload['key'] is String ? payload['key'] as String : '';
      await box.delete(key);
      return <String, dynamic>{'ok': true};
    case 'keys':
      return <String, dynamic>{'ok': true, 'keys': box.keys.toList(growable: false)};
    default:
      return <String, dynamic>{'ok': false, 'error': 'UNKNOWN_OP', 'message': 'op "$op"'};
  }
}


