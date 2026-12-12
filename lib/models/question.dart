import 'dart:ui' show Offset, Rect;

import 'choice_group.dart';

/// A question as the admin defines it: a face photo, where the eyes are in
/// it, the Christmas character they peek through, the right name and the
/// other names offered as choices (see backend/migrations/0003_*.sql).
class Question {
  const Question({
    required this.id,
    required this.answer,
    required this.choices,
    this.photoId,
    this.facePhotoId,
    this.cutoutPhotoId,
    this.eyeRect,
    this.eyeAngle = 0,
    this.eyeShape,
    this.eyeSpacing = 0.5,
    this.faceAspect,
    this.cutoutAspect,
    this.noseAt,
    this.lipAt,
    this.character,
    this.quizId,
    this.randomFrom = RandomFrom.auto,
  });

  /// Where its random wrong choices come from (when [choices] is empty).
  final RandomFrom randomFrom;

  final int id;

  /// The quiz it belongs to.
  final int? quizId;
  final String answer;

  /// The other names offered (at most 3). Empty: picked at random from the
  /// names used in the other questions when a game starts.
  final List<String> choices;

  /// The cropped eyes, shown during the question.
  final String? photoId;

  /// The full face photo.
  final String? facePhotoId;

  /// The face alone, background removed (PNG): pasted on the character's
  /// head at the reveal. Null on questions from before it existed - the
  /// admin screen makes one.
  final String? cutoutPhotoId;

  /// Where the eyes are in the face photo, in fractions of its size. Null
  /// for questions from before the crop existed: the eyes are the whole
  /// photo until cropped.
  final Rect? eyeRect;

  /// Tilt of the eye box, in degrees clockwise (for tilted heads).
  final double eyeAngle;

  /// An EyeShape name: "pill" (one window) or "circles" (two round holes).
  final String? eyeShape;

  /// Distance between the two eye circles (circles shape), as a fraction
  /// of the eye box's width.
  final double eyeSpacing;

  /// The face photo's width / height (for the reveal). Null on questions
  /// saved before it was recorded - the admin screen fills it in.
  final double? faceAspect;

  /// The cut-out face's width / height, and where its nose tip and upper
  /// lip are in it (fractions of its size): the reveal puts Rudolph's nose,
  /// Santa's moustache... there. Null on older questions until the admin
  /// screen remakes their cut-out.
  final double? cutoutAspect;
  final Offset? noseAt;
  final Offset? lipAt;

  /// A ChristmasCharacter name; null = a random one each game.
  final String? character;

  bool get hasPhoto => photoId != null;
  bool get needsCrop => facePhotoId != null && eyeRect == null;

  factory Question.fromJson(Map<String, dynamic> json) {
    final rect = json['eyeRect'] as Map<String, dynamic>?;
    return Question(
      id: json['id'] as int,
      answer: json['answer'] as String,
      choices: (json['choices'] as List).cast<String>(),
      photoId: json['photoId'] as String?,
      facePhotoId: json['facePhotoId'] as String?,
      cutoutPhotoId: json['cutoutPhotoId'] as String?,
      eyeRect: rect == null
          ? null
          : Rect.fromLTWH(
              (rect['x'] as num).toDouble(),
              (rect['y'] as num).toDouble(),
              (rect['w'] as num).toDouble(),
              (rect['h'] as num).toDouble(),
            ),
      eyeAngle: (rect?['angle'] as num?)?.toDouble() ?? 0,
      eyeShape: rect?['shape'] as String?,
      eyeSpacing: (rect?['spacing'] as num?)?.toDouble() ?? 0.5,
      faceAspect: (rect?['faceAspect'] as num?)?.toDouble(),
      cutoutAspect: (rect?['cutoutAspect'] as num?)?.toDouble(),
      noseAt: pointFromJson(rect?['nose']),
      lipAt: pointFromJson(rect?['lip']),
      character: json['character'] as String?,
      quizId: json['quizId'] as int?,
      randomFrom: RandomFrom.fromName(json['randomFrom'] as String?),
    );
  }
}

/// A point saved as [x, y].
Offset? pointFromJson(Object? json) {
  if (json is! List || json.length != 2) return null;
  final x = json[0], y = json[1];
  return x is num && y is num ? Offset(x.toDouble(), y.toDouble()) : null;
}

List<double> pointToJson(Offset p) => [p.dx, p.dy];
