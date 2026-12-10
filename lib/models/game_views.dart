import '../widgets/characters.dart';

// Dart mirrors of backend/src/game-logic.ts's hostView()/playerView(). The
// server sends a full snapshot after every change, so screens just rebuild
// from the latest one - no client-side game logic.

enum Phase { lobby, howto, question, reveal, leaderboard, podium }

Phase _phase(Object? raw) =>
    Phase.values.firstWhere((p) => p.name == raw, orElse: () => Phase.lobby);

class QuestionView {
  QuestionView.fromJson(Map<String, dynamic> json, this.receivedAt)
      : number = json['number'] as int,
        practice = json['practice'] as bool? ?? false,
        count = json['count'] as int,
        photoId = json['photoId'] as String,
        character = ChristmasCharacter.fromName(json['character'] as String?) ?? ChristmasCharacter.snowman,
        eyeShape = EyeShape.fromName(json['eyeShape'] as String?),
        eyeSpacing = (json['eyeSpacing'] as num?)?.toDouble() ?? kDefaultEyeSpacing,
        choices = (json['choices'] as List).cast<String>(),
        remainingMs = json['remainingMs'] as int;

  /// 0 for the practice question.
  final int number;
  /// The built-in practice question (drawn eyes, scores nothing).
  final bool practice;
  final int count;
  /// The eyes (cropped).
  final String photoId;
  final ChristmasCharacter character;
  final EyeShape eyeShape;
  final double eyeSpacing;
  final List<String> choices;
  final int remainingMs;
  final DateTime receivedAt;

  /// When the timer runs out, by this device's clock (the server sends a
  /// duration, not a timestamp - phones' clocks don't agree).
  DateTime get endsAt => receivedAt.add(Duration(milliseconds: remainingMs));
}

class PlayerScore {
  PlayerScore.fromJson(Map<String, dynamic> json)
      : name = json['name'] as String,
        score = json['score'] as int,
        lastPoints = json['lastPoints'] as int,
        streak = json['streak'] as int,
        connected = json['connected'] as bool;

  final String name;
  final int score;
  final int lastPoints;
  final int streak;
  final bool connected;
}

class HostView {
  HostView.fromJson(Map<String, dynamic> json, DateTime receivedAt)
      : code = json['code'] as String,
        phase = _phase(json['phase']),
        questionCount = json['questionCount'] as int,
        players = (json['players'] as List)
            .map((p) => PlayerScore.fromJson(p as Map<String, dynamic>))
            .toList(),
        question = json['question'] == null
            ? null
            : QuestionView.fromJson(json['question'] as Map<String, dynamic>, receivedAt),
        answeredCount = json['answeredCount'] as int,
        correctIndex = (json['reveal'] as Map?)?['correctIndex'] as int?,
        facePhotoId = (json['reveal'] as Map?)?['facePhotoId'] as String?,
        cutoutPhotoId = (json['reveal'] as Map?)?['cutoutPhotoId'] as String?,
        faceBox = FaceBox.fromJson((json['reveal'] as Map?)?['faceBox']),
        counts = ((json['reveal'] as Map?)?['counts'] as List?)?.cast<int>();

  final String code;
  final Phase phase;
  final int questionCount;
  /// Ranked, best first.
  final List<PlayerScore> players;
  final QuestionView? question;
  final int answeredCount;
  final int? correctIndex;
  /// The full face, sent only at the reveal.
  final String? facePhotoId;
  /// The face alone, background removed (reveal only).
  final String? cutoutPhotoId;
  /// Where the eyes are in [facePhotoId] (reveal only).
  final FaceBox? faceBox;
  /// How many players picked each choice (reveal only).
  final List<int>? counts;
}

class PlayerView {
  PlayerView.fromJson(Map<String, dynamic> json, DateTime receivedAt)
      : code = json['code'] as String,
        phase = _phase(json['phase']),
        name = json['me']['name'] as String,
        score = json['me']['score'] as int,
        rank = json['me']['rank'] as int,
        streak = json['me']['streak'] as int,
        playerCount = json['playerCount'] as int,
        question = json['question'] == null
            ? null
            : QuestionView.fromJson(json['question'] as Map<String, dynamic>, receivedAt),
        myChoice = json['myChoice'] as int?,
        correctIndex = (json['reveal'] as Map?)?['correctIndex'] as int?,
        facePhotoId = (json['reveal'] as Map?)?['facePhotoId'] as String?,
        cutoutPhotoId = (json['reveal'] as Map?)?['cutoutPhotoId'] as String?,
        faceBox = FaceBox.fromJson((json['reveal'] as Map?)?['faceBox']),
        wasCorrect = (json['reveal'] as Map?)?['correct'] as bool? ?? false,
        pointsWon = (json['reveal'] as Map?)?['points'] as int? ?? 0;

  final String code;
  final Phase phase;
  final String name;
  final int score;
  final int rank;
  final int streak;
  final int playerCount;
  final QuestionView? question;
  final int? myChoice;
  final int? correctIndex;
  final String? facePhotoId;
  final String? cutoutPhotoId;
  final FaceBox? faceBox;
  final bool wasCorrect;
  final int pointsWon;
}
