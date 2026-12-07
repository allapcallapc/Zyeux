import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../config/backend_config.dart';
import '../models/question.dart';

class ApiException implements Exception {
  ApiException(this.message, [this.code]);
  final String message;
  final String? code;
  @override
  String toString() => message;
}

/// The only place that makes REST calls to the Worker (see
/// backend/src/index.ts); the live game goes through GameSocket instead.
/// [passphrase] is only needed for the admin routes.
class Api {
  Api({this.passphrase, http.Client? client}) : _client = client ?? http.Client();

  final String? passphrase;
  final http.Client _client;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (passphrase != null) 'Authorization': 'Bearer $passphrase',
      };

  Uri _uri(String path) => Uri.parse('${BackendConfig.url}$path');

  // --- public --------------------------------------------------------------

  Future<bool> gameExists(String code) async {
    final response = await _client.get(_uri('/games/${code.toUpperCase()}'));
    return response.statusCode == 200;
  }

  // --- admin ---------------------------------------------------------------

  /// True when the passphrase is right and the URL really is Zyeux's.
  Future<bool> checkPassphrase() async {
    try {
      final response = await _client.get(_uri('/health'), headers: _headers);
      return response.statusCode == 200 && jsonDecode(response.body)['app'] == 'zyeux';
    } catch (_) {
      return false;
    }
  }

  Future<List<Question>> questions() async {
    final body = _decode(await _client.get(_uri('/questions'), headers: _headers));
    return (body as List).map((q) => Question.fromJson(q as Map<String, dynamic>)).toList();
  }

  Future<Question> addQuestion({required String answer, required List<String> choices}) async =>
      Question.fromJson(_decode(await _client.post(_uri('/questions'),
          headers: _headers, body: jsonEncode({'answer': answer, 'choices': choices}))));

  Future<Question> updateQuestion(int id, {required String answer, required List<String> choices}) async =>
      Question.fromJson(_decode(await _client.patch(_uri('/questions/$id'),
          headers: _headers, body: jsonEncode({'answer': answer, 'choices': choices}))));

  /// Always true (it throws on failure) - a value so callers can tell
  /// success from a null "it failed" result.
  Future<bool> deleteQuestion(int id) async {
    _decode(await _client.delete(_uri('/questions/$id'), headers: _headers));
    return true;
  }

  /// Times out instead of hanging forever on a bad phone connection, so the
  /// editor's Save always comes back with an answer.
  Future<Question> uploadQuestionPhoto(int id, Uint8List bytes) async {
    final http.Response response;
    try {
      response = await _client
          .put(_uri('/questions/$id/photo'),
              headers: {..._headers, 'Content-Type': 'application/octet-stream'}, body: bytes)
          .timeout(const Duration(seconds: 60));
    } on TimeoutException {
      throw ApiException("L'envoi de la photo a pris trop de temps. Réessaie.", 'timeout');
    }
    return Question.fromJson(_decode(response));
  }

  Future<({String code, String hostKey, int questionCount})> createGame({
    int questionSeconds = 20,
    int? questionCount,
  }) async {
    final body = _decode(await _client.post(
      _uri('/games'),
      headers: _headers,
      body: jsonEncode({
        'questionSeconds': questionSeconds,
        'questionCount': ?questionCount,
      }),
    ));
    return (
      code: body['code'] as String,
      hostKey: body['hostKey'] as String,
      questionCount: body['questionCount'] as int,
    );
  }

  dynamic _decode(http.Response response) {
    final body = response.body.isEmpty ? null : jsonDecode(response.body);
    if (response.statusCode >= 400) {
      throw ApiException(
        (body is Map ? body['error'] as String? : null) ?? 'Erreur ${response.statusCode}',
        body is Map ? body['code'] as String? : null,
      );
    }
    return body;
  }
}
