/// A question as the admin defines it: an eye photo, the right name and the
/// other names offered as choices (see backend/migrations/0002_questions.sql).
class Question {
  const Question({required this.id, required this.answer, required this.choices, this.photoId});

  final int id;
  final String answer;

  /// The other names offered (at most 3). Empty: picked at random from the
  /// names used in the other questions when a game starts.
  final List<String> choices;
  final String? photoId;

  bool get hasPhoto => photoId != null;

  factory Question.fromJson(Map<String, dynamic> json) => Question(
        id: json['id'] as int,
        answer: json['answer'] as String,
        choices: (json['choices'] as List).cast<String>(),
        photoId: json['photoId'] as String?,
      );
}
