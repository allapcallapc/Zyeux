/// A party guest. Everyone can be an answer choice; guests with an eye
/// photo also get a question of their own.
class Person {
  const Person({required this.id, required this.name, this.photoId});

  final int id;
  final String name;
  final String? photoId;

  bool get hasPhoto => photoId != null;

  factory Person.fromJson(Map<String, dynamic> json) => Person(
        id: json['id'] as int,
        name: json['name'] as String,
        photoId: json['photoId'] as String?,
      );
}
