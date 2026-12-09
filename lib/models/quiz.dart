/// A set of questions played together: the party's real quiz, a test
/// one... Every question belongs to one (see backend/migrations/0006_*.sql).
class Quiz {
  const Quiz({required this.id, required this.name, this.questionCount = 0});

  final int id;
  final String name;
  final int questionCount;

  factory Quiz.fromJson(Map<String, dynamic> json) => Quiz(
        id: json['id'] as int,
        name: json['name'] as String,
        questionCount: json['questionCount'] as int? ?? 0,
      );
}
