import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

import 'package:http/http.dart' as http;

import '../config/backend_config.dart';
import '../models/choice_group.dart';
import '../models/question.dart';
import '../models/quiz.dart';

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

  Future<List<Quiz>> quizzes() async {
    final body = _decode(await _client.get(_uri('/quizzes'), headers: _headers));
    return (body as List).map((q) => Quiz.fromJson(q as Map<String, dynamic>)).toList();
  }

  Future<Quiz> addQuiz(String name) async => Quiz.fromJson(
      _decode(await _client.post(_uri('/quizzes'), headers: _headers, body: jsonEncode({'name': name}))));

  Future<Quiz> renameQuiz(int id, String name) async => Quiz.fromJson(
      _decode(await _client.patch(_uri('/quizzes/$id'), headers: _headers, body: jsonEncode({'name': name}))));

  /// How long players have to answer, in this quiz's games.
  Future<Quiz> setQuizSeconds(int id, int seconds) async => Quiz.fromJson(_decode(await _client
      .patch(_uri('/quizzes/$id'), headers: _headers, body: jsonEncode({'questionSeconds': seconds}))));

  /// A copy of the quiz with all its questions (sharing their photos).
  Future<Quiz> duplicateQuiz(int id, String name) async => Quiz.fromJson(_decode(await _client
      .post(_uri('/quizzes/$id/duplicate'), headers: _headers, body: jsonEncode({'name': name}))));

  /// Deletes the quiz with all its questions (never the last quiz).
  Future<bool> deleteQuiz(int id) async {
    _decode(await _client.delete(_uri('/quizzes/$id'), headers: _headers));
    return true;
  }

  /// The quiz's choice groups.
  Future<List<ChoiceGroup>> groups(int quizId) async {
    final body = _decode(await _client.get(_uri('/quizzes/$quizId/groups'), headers: _headers));
    return (body as List).map((g) => ChoiceGroup.fromJson(g as Map<String, dynamic>)).toList();
  }

  /// Replaces all the quiz's choice groups.
  Future<List<ChoiceGroup>> saveGroups(int quizId, List<ChoiceGroup> groups) async {
    final body = _decode(await _client.put(_uri('/quizzes/$quizId/groups'),
        headers: _headers, body: jsonEncode([for (final g in groups) g.toJson()])));
    return (body as List).map((g) => ChoiceGroup.fromJson(g as Map<String, dynamic>)).toList();
  }

  /// One quiz's questions ([quizId]), or all of them.
  Future<List<Question>> questions({int? quizId}) async {
    final body = _decode(await _client.get(
        _uri(quizId == null ? '/questions' : '/questions?quizId=$quizId'),
        headers: _headers));
    return (body as List).map((q) => Question.fromJson(q as Map<String, dynamic>)).toList();
  }

  Future<Question> addQuestion(QuestionInput input) async => Question.fromJson(
      _decode(await _client.post(_uri('/questions'), headers: _headers, body: jsonEncode(input.toJson()))));

  Future<Question> updateQuestion(int id, QuestionInput input) async => Question.fromJson(
      _decode(await _client.patch(_uri('/questions/$id'), headers: _headers, body: jsonEncode(input.toJson()))));

  /// Always true (it throws on failure) - a value so callers can tell
  /// success from a null "it failed" result.
  Future<bool> deleteQuestion(int id) async {
    _decode(await _client.delete(_uri('/questions/$id'), headers: _headers));
    return true;
  }

  /// The full face photo (shown at the reveal).
  Future<Question> uploadFace(int id, Uint8List bytes) => _uploadPhoto('/questions/$id/face', bytes);

  /// The face alone, background removed (PNG, pasted on the character at
  /// the reveal).
  Future<Question> uploadCutout(int id, Uint8List bytes) => _uploadPhoto('/questions/$id/cutout', bytes);

  /// The eyes cropped out of the face (shown during the question).
  Future<Question> uploadEyes(int id, Uint8List bytes) => _uploadPhoto('/questions/$id/eyes', bytes);

  /// Times out instead of hanging forever on a bad phone connection, so the
  /// editor's Save always comes back with an answer.
  Future<Question> _uploadPhoto(String path, Uint8List bytes) async {
    final http.Response response;
    try {
      response = await _client
          .put(_uri(path), headers: {..._headers, 'Content-Type': 'application/octet-stream'}, body: bytes)
          .timeout(const Duration(seconds: 60));
    } on TimeoutException {
      throw ApiException("L'envoi de la photo a pris trop de temps. Réessaie.", 'timeout');
    }
    return Question.fromJson(_decode(response));
  }

  /// A photo's bytes (e.g. a face photo, to adjust its eye crop).
  Future<Uint8List> downloadPhoto(String photoId) async {
    final response = await _client.get(Uri.parse(BackendConfig.photoUrl(photoId)));
    if (response.statusCode != 200) throw ApiException('Photo introuvable.');
    return response.bodyBytes;
  }

  Future<({String code, String hostKey, int questionCount})> createGame({
    int? questionSeconds,
    int? questionCount,
    int? quizId,
  }) async {
    final body = _decode(await _client.post(
      _uri('/games'),
      headers: _headers,
      body: jsonEncode({
        // Missing: the quiz's own answer time.
        'questionSeconds': ?questionSeconds,
        'questionCount': ?questionCount,
        'quizId': ?quizId,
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

/// What the question editor sends for a question.
class QuestionInput {
  const QuestionInput({
    required this.answer,
    required this.choices,
    this.eyeRect,
    this.eyeAngle = 0,
    this.eyeShape = 'pill',
    this.eyeSpacing = 0.5,
    this.faceAspect,
    this.cutoutAspect,
    this.noseAt,
    this.lipAt,
    this.character,
    this.quizId,
    this.randomFrom = RandomFrom.auto,
  });

  final RandomFrom randomFrom;

  /// The quiz a new question goes into (ignored when updating).
  final int? quizId;
  final String answer;
  final List<String> choices;
  final Rect? eyeRect;
  final double eyeAngle;
  final String eyeShape;
  final double eyeSpacing;

  /// The face photo's width / height, so the reveal can place the face.
  final double? faceAspect;

  /// The cut-out face's proportions and where its nose and lip are in it.
  final double? cutoutAspect;
  final Offset? noseAt;
  final Offset? lipAt;
  final String? character;

  Map<String, Object?> toJson() {
    final r = eyeRect;
    return {
      'quizId': ?quizId,
      'answer': answer,
      'choices': choices,
      'randomFrom': randomFrom.name,
      'eyeRect': r == null
          ? null
          : {
              'x': r.left,
              'y': r.top,
              'w': r.width,
              'h': r.height,
              'angle': eyeAngle,
              'shape': eyeShape,
              'spacing': eyeSpacing,
              'faceAspect': ?faceAspect,
              'cutoutAspect': ?cutoutAspect,
              if (noseAt != null) 'nose': pointToJson(noseAt!),
              if (lipAt != null) 'lip': pointToJson(lipAt!),
            },
      'character': character,
    };
  }
}
