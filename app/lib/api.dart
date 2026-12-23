import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'config.dart';
import 'l10n.dart';

class ApiError implements Exception {
  ApiError(this.message, {this.status = 0});
  final String message;

  /// 0 when the server could not be reached.
  final int status;

  /// Worth trying again later without changing anything.
  bool get temporary => status == 0 || status == 429 || status >= 500;

  @override
  String toString() => message;
}

class Api {
  Api({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;
  String? token;
  void Function()? onSignedOut;

  Future<http.Response> _send(String method, String path, Object? body) async {
    final request = http.Request(method, Uri.parse('$siteUrl/api$path'));
    final sentToken = token;
    if (sentToken != null) request.headers['authorization'] = 'Bearer $sentToken';
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request)).timeout(const Duration(seconds: 25));
    } catch (_) {
      throw ApiError(tr('No internet connection. Please try again.'));
    }
    if (response.statusCode == 200) return response;
    var message = 'Something went wrong. Please try again.';
    try {
      message = (jsonDecode(utf8.decode(response.bodyBytes)) as Map)['error'] as String;
    } catch (_) {
      // Not one of our own error messages; keep the general one.
    }
    if (response.statusCode == 401 && sentToken != null && sentToken == token) onSignedOut?.call();
    throw ApiError(trServer(message), status: response.statusCode);
  }

  Future<dynamic> call(String method, String path, [Object? body]) async =>
      jsonDecode(utf8.decode((await _send(method, path, body)).bodyBytes));

  Future<dynamic> get(String path) => call('GET', path);
  Future<dynamic> post(String path, [Object? body]) => call('POST', path, body ?? const {});

  Future<Uint8List> bytes(String path) async => (await _send('GET', path, null)).bodyBytes;
}
