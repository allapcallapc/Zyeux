/// People whose names can be offered as wrong choices for each other (the
/// kids, the dogs...), per quiz. A person can be in several groups; their
/// random wrong choices come from everyone sharing at least one group with
/// them (backend/src/game-logic.ts randomPool).
class ChoiceGroup {
  const ChoiceGroup({required this.name, required this.members});

  final String name;
  final List<String> members;

  factory ChoiceGroup.fromJson(Map<String, dynamic> json) => ChoiceGroup(
        name: json['name'] as String,
        members: (json['members'] as List).cast<String>(),
      );

  Map<String, Object?> toJson() => {'name': name, 'members': members};
}

/// Where a question's random wrong choices come from (Question.randomFrom).
enum RandomFrom {
  auto('Ses groupes (tout le monde s\'il n\'en a pas)'),
  all('Tout le monde'),
  ungrouped('Les personnes sans groupe');

  const RandomFrom(this.label);
  final String label;

  static RandomFrom fromName(String? name) =>
      RandomFrom.values.firstWhere((r) => r.name == name, orElse: () => RandomFrom.auto);
}
