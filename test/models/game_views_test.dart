import 'package:flutter_test/flutter_test.dart';
import 'package:zyeux/models/game_views.dart';
import 'package:zyeux/widgets/characters.dart';

// Payloads shaped like backend/src/game-logic.ts's hostView/playerView, so
// a change to either side that breaks the other fails here.
void main() {
  final now = DateTime(2026, 12, 24, 20);

  test('player view during a question', () {
    final view = PlayerView.fromJson({
      'role': 'player',
      'code': 'ABCD',
      'phase': 'question',
      'me': {'name': 'Alex', 'score': 1000, 'rank': 1, 'streak': 1},
      'playerCount': 3,
      'question': {
        'number': 2,
        'count': 10,
        'photoId': 'abc',
        'character': 'reindeer',
        'eyeShape': 'circles',
        'eyeSpacing': 0.6,
        'choices': ['Alex', 'Bea', 'Cam', 'Dom'],
        'remainingMs': 15000,
      },
      'myChoice': null,
      'reveal': null,
    }, now);
    expect(view.phase, Phase.question);
    expect(view.question!.choices, hasLength(4));
    expect(view.question!.endsAt, now.add(const Duration(seconds: 15)));
    expect(view.correctIndex, isNull);
    expect(view.facePhotoId, isNull);
    expect(view.question!.character, ChristmasCharacter.reindeer);
    expect(view.question!.eyeShape, EyeShape.circles);
    expect(view.question!.eyeSpacing, 0.6);
  });

  test('host view at the reveal', () {
    final view = HostView.fromJson({
      'role': 'host',
      'code': 'ABCD',
      'phase': 'reveal',
      'questionCount': 10,
      'players': [
        {'name': 'Alex', 'score': 1750, 'lastPoints': 750, 'streak': 2, 'connected': true},
      ],
      'question': {
        'number': 2,
        'count': 10,
        'photoId': 'abc',
        'character': 'elf',
        'choices': ['A', 'B'],
        'remainingMs': 0,
      },
      'answeredCount': 1,
      'reveal': {
        'correctIndex': 1,
        'facePhotoId': 'face',
        'cutoutPhotoId': 'cut',
        'faceBox': {'x': 0.2, 'y': 0.3, 'w': 0.6, 'h': 0.2, 'angle': 5, 'faceAspect': 0.75},
        'counts': [0, 1],
      },
    }, now);
    expect(view.correctIndex, 1);
    expect(view.counts, [0, 1]);
    expect(view.facePhotoId, 'face');
    expect(view.cutoutPhotoId, 'cut');
    expect(view.faceBox!.eyeRect.width, closeTo(0.6, 1e-9));
    expect(view.faceBox!.aspect, 0.75);
    expect(view.players.single.lastPoints, 750);
  });

  test('the tutorial: how-to slide, then the practice question', () {
    final howto = PlayerView.fromJson({
      'role': 'player',
      'code': 'ABCD',
      'phase': 'howto',
      'me': {'name': 'Alex', 'score': 0, 'rank': 1, 'streak': 0},
      'playerCount': 1,
      'question': null,
      'myChoice': null,
      'reveal': null,
    }, now);
    expect(howto.phase, Phase.howto);
    final practice = QuestionView.fromJson({
      'number': 0,
      'practice': true,
      'count': 10,
      'photoId': 'practice',
      'character': 'penguin',
      'eyeShape': 'circles',
      'eyeSpacing': 0.5,
      'choices': ['Le Père Noël', 'Un lutin'],
      'remainingMs': 30000,
    }, now);
    expect(practice.practice, isTrue);
    expect(practice.number, 0);
  });
}
