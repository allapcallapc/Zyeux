import 'package:flutter/material.dart';

import '../models/game_views.dart';
import '../services/game_socket.dart';
import '../services/player_session.dart';
import '../widgets/answer_tile.dart';
import '../widgets/characters.dart';
import '../widgets/countdown.dart';
import '../widgets/eye_photo.dart';
import '../widgets/reveal.dart';

/// A guest's phone for the whole game: waits in the lobby, shows the
/// answer buttons during a question, then how they did.
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.code});

  final String code;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  final _session = PlayerSession();
  GameSocket? _socket;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final saved = await _session.read(widget.code);
    if (saved.token == null && saved.name == null) {
      if (mounted) Navigator.pushReplacementNamed(context, '/join/${widget.code}');
      return;
    }
    final socket = GameSocket(
      code: widget.code,
      // Sent on every (re)connect: the token rejoins as the same player,
      // the name is only used the first time.
      onOpen: (s) async {
        final current = await _session.read(widget.code);
        s.send({'type': 'join', 'token': current.token, 'name': current.name});
      },
      onMessage: _onMessage,
    );
    setState(() => _socket = socket);
    socket.connect();
  }

  void _onMessage(Map<String, dynamic> message) async {
    if (message['type'] == 'joined') {
      await _session.saveToken(widget.code, message['token'] as String);
    } else if (message['type'] == 'error' &&
        const {'name_taken', 'name_empty', 'name_too_long', 'game_full', 'game_over'}
            .contains(message['code'])) {
      await _session.forget(widget.code);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_errorText(message['code']))));
      Navigator.pushReplacementNamed(context, '/join/${widget.code}');
    }
  }

  @override
  void dispose() {
    _socket?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final socket = _socket;
    if (socket == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return ListenableBuilder(
      listenable: socket,
      builder: (context, _) {
        final raw = socket.view;
        final view = raw == null ? null : PlayerView.fromJson(raw, socket.viewReceivedAt!);
        return Scaffold(
          appBar: AppBar(
            title: Text(view?.name ?? widget.code),
            actions: [
              if (view != null)
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Center(child: Text('${view.score} pts', style: const TextStyle(fontSize: 18))),
                ),
            ],
            bottom: socket.connected
                ? null
                : const PreferredSize(preferredSize: Size.fromHeight(4), child: LinearProgressIndicator()),
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: view == null ? const Center(child: CircularProgressIndicator()) : _body(view, socket),
            ),
          ),
        );
      },
    );
  }

  Widget _body(PlayerView view, GameSocket socket) {
    final question = view.question;
    switch (view.phase) {
      case Phase.lobby:
        return _message('Tu es dans la partie!', 'Regarde la télé, ça va commencer.');
      case Phase.howto:
        return _message('Prépare-toi!', "Regarde la télé : on commence par une question d'essai.");
      case Phase.question when question != null:
        if (view.myChoice != null) {
          return _message('Réponse envoyée', 'On attend les autres...');
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Text(question.practice ? "Question d'essai" : 'Question ${question.number}/${question.count}'),
              const Spacer(),
              Countdown(endsAt: question.endsAt, size: 40),
            ]),
            const SizedBox(height: 8),
            // Small copy of the TV's picture for guests far from the screen.
            Expanded(
              flex: 2,
              child: Center(
                child: CharacterFrame(
                  character: question.character,
      shape: question.eyeShape,
      spacing: question.eyeSpacing,
                  eyes: EyePhoto(photoId: question.photoId, radius: 0, fit: BoxFit.cover),
                ),
              ),
            ),
            const SizedBox(height: 12),
            for (final (i, name) in question.choices.indexed) ...[
              AnswerTile(index: i, label: name, onTap: () => socket.send({'type': 'answer', 'choice': i})),
              const SizedBox(height: 8),
            ],
          ],
        );
      case Phase.reveal:
        final rightName = question?.choices[view.correctIndex ?? 0] ?? '';
        return Column(children: [
          const SizedBox(height: 8),
          if (question != null)
            Expanded(
              child: RevealingCharacter(
                key: ValueKey('reveal-${question.number}'),
                character: question.practice ? ChristmasCharacter.santa : question.character,
                shape: question.eyeShape,
                spacing: question.eyeSpacing,
                eyesPhotoId: question.photoId,
                facePhotoId: view.facePhotoId,
                cutoutPhotoId: view.cutoutPhotoId,
                faceBox: view.faceBox,
                name: rightName,
                nameSize: 34,
              ),
            ),
          const SizedBox(height: 16),
          Text(
            question?.practice ?? false
                // The practice scores nothing: just say how it went.
                ? (view.wasCorrect
                    ? "Bravo! 🎉 Tu as compris. Ça compte pour vrai à partir de maintenant!"
                    : "C'était un essai : ça compte pour vrai à partir de maintenant!")
                : view.wasCorrect
                    ? 'Bravo! 🎉 +${view.pointsWon} points'
                    : (view.myChoice == null ? 'Trop tard! ⏰' : 'Raté! 🙈'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 16),
        ]);
      case Phase.leaderboard:
        return _message('${_ordinal(view.rank)} place', '${view.score} points');
      case Phase.podium:
        return _message(
          view.rank <= 3 ? '🏆 ${_ordinal(view.rank)} place!' : 'Fin de la partie',
          '${view.score} points · Joyeux Noël! 🎄',
          // Ready for the next game: back to the screen to enter its code.
          action: FilledButton.icon(
            onPressed: () => Navigator.pushNamedAndRemoveUntil(context, '/join', (_) => false),
            icon: const Icon(Icons.replay),
            label: const Text('Rejoindre une autre partie'),
          ),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _message(String title, String subtitle, {Widget? action}) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineLarge),
            const SizedBox(height: 12),
            Text(subtitle, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
            if (action != null) ...[const SizedBox(height: 32), action],
          ],
        ),
      );
}

String _ordinal(int rank) => rank == 1 ? '1re' : '$rankᵉ';

String _errorText(Object? code) => switch (code) {
      'name_taken' => 'Ce nom est déjà pris.',
      'name_too_long' => 'Nom trop long.',
      'game_full' => 'La partie est pleine.',
      'game_over' => 'La partie est terminée.',
      _ => 'Choisis un nom.',
    };
