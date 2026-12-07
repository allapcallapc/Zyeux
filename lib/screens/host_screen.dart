import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/game_views.dart';
import '../services/admin_auth.dart';
import '../services/game_socket.dart';
import '../theme/app_colors.dart';
import '../widgets/answer_tile.dart';
import '../widgets/countdown.dart';
import '../widgets/eye_photo.dart';
import '../widgets/leaderboard_list.dart';

/// The TV: meant for a laptop plugged into the television, full screen.
/// One "Next" button (or the space bar) drives the whole game.
class HostScreen extends StatefulWidget {
  const HostScreen({super.key, required this.code});

  final String code;

  @override
  State<HostScreen> createState() => _HostScreenState();
}

class _HostScreenState extends State<HostScreen> {
  GameSocket? _socket;
  bool _noKey = false;

  @override
  void initState() {
    super.initState();
    context.read<AdminAuth>().hostKey(widget.code).then((key) {
      if (!mounted) return;
      if (key == null) {
        setState(() => _noKey = true);
        return;
      }
      final socket = GameSocket(
        code: widget.code,
        hostKey: key,
        // Anything the game refuses (e.g. starting with no players) shows
        // up on the TV instead of silently doing nothing.
        onMessage: (message) {
          if (message['type'] == 'error' && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(_hostErrorText(message['code'], message['message']))),
            );
          }
        },
      );
      setState(() => _socket = socket);
      socket.connect();
    });
  }

  @override
  void dispose() {
    _socket?.dispose();
    super.dispose();
  }

  void _next() => _socket?.send({'type': 'next'});

  @override
  Widget build(BuildContext context) {
    if (_noKey) {
      return const Scaffold(body: Center(child: Text("Cette partie a été lancée depuis un autre appareil.")));
    }
    final socket = _socket;
    if (socket == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.space): _next},
      child: Focus(
        autofocus: true,
        child: ListenableBuilder(
          listenable: socket,
          builder: (context, _) {
            final raw = socket.view;
            final view = raw == null ? null : HostView.fromJson(raw, socket.viewReceivedAt!);
            return Scaffold(
              body: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: view == null
                      ? const Center(child: CircularProgressIndicator())
                      : _body(view),
                ),
              ),
              floatingActionButton: view == null || view.phase == Phase.podium
                  ? null
                  : view.phase == Phase.lobby && view.players.isEmpty
                      // A FloatingActionButton doesn't look disabled when
                      // onPressed is null, so "Commencer" seemed broken
                      // while nobody had joined. Say what it's waiting for.
                      ? FloatingActionButton.extended(
                          onPressed: null,
                          backgroundColor: Colors.white12,
                          foregroundColor: Colors.white70,
                          elevation: 0,
                          icon: const Icon(Icons.hourglass_empty),
                          label: const Text('En attente de joueurs…'),
                        )
                      : FloatingActionButton.extended(
                          onPressed: _next,
                          icon: const Icon(Icons.arrow_forward),
                          label: Text(_nextLabel(view)),
                        ),
            );
          },
        ),
      ),
    );
  }

  String _nextLabel(HostView view) => switch (view.phase) {
        Phase.lobby => 'Commencer',
        Phase.question => 'Passer',
        Phase.reveal => view.question?.number == view.questionCount ? 'Podium' : 'Classement',
        _ => 'Question suivante',
      };

  Widget _body(HostView view) {
    final question = view.question;
    return switch (view.phase) {
      Phase.lobby => _Lobby(view: view),
      Phase.question || Phase.reveal when question != null => _Question(view: view, question: question),
      Phase.leaderboard => Center(child: SizedBox(width: 700, child: LeaderboardList(players: view.players))),
      Phase.podium => _Podium(view: view),
      _ => const SizedBox.shrink(),
    };
  }
}

class _Lobby extends StatelessWidget {
  const _Lobby({required this.view});

  final HostView view;

  @override
  Widget build(BuildContext context) {
    // Hash URL: GitHub Pages can't route /join/ABCD paths, but #/join/ABCD
    // always loads index.html.
    final joinUrl = '${Uri.base.origin}${Uri.base.path}#/join/${view.code}';
    return Row(
      children: [
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text('À qui sont ces yeux? 👀', style: Theme.of(context).textTheme.displaySmall),
            const SizedBox(height: 24),
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(16),
              child: QrImageView(data: joinUrl, size: 280),
            ),
            const SizedBox(height: 16),
            const Text('ou entre le code', style: TextStyle(fontSize: 24)),
            Text(view.code,
                style: const TextStyle(fontSize: 96, fontWeight: FontWeight.bold, letterSpacing: 16, color: AppColors.gold)),
          ]),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${view.players.length} joueurs', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final p in view.players) Chip(label: Text(p.name, style: const TextStyle(fontSize: 20))),
            ]),
          ]),
        ),
      ],
    );
  }
}

class _Question extends StatelessWidget {
  const _Question({required this.view, required this.question});

  final HostView view;
  final QuestionView question;

  @override
  Widget build(BuildContext context) {
    final revealing = view.phase == Phase.reveal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Text('Question ${question.number}/${question.count}', style: const TextStyle(fontSize: 28)),
          const Spacer(),
          if (!revealing) ...[
            Text('${view.answeredCount}/${view.players.length} réponses  ', style: const TextStyle(fontSize: 24)),
            Countdown(endsAt: question.endsAt, size: 72),
          ],
        ]),
        const SizedBox(height: 16),
        Expanded(child: Center(child: EyePhoto(photoId: question.photoId, radius: 24))),
        const SizedBox(height: 16),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          childAspectRatio: 6,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          children: [
            for (final (i, name) in question.choices.indexed)
              AnswerTile(
                index: i,
                label: name,
                state: !revealing
                    ? AnswerTileState.normal
                    : i == view.correctIndex
                        ? AnswerTileState.correct
                        : AnswerTileState.wrong,
                trailing: revealing
                    ? Text('${view.counts?[i] ?? 0}',
                        style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold))
                    : null,
              ),
          ],
        ),
        const SizedBox(height: 72), // room for the Next button
      ],
    );
  }
}

class _Podium extends StatelessWidget {
  const _Podium({required this.view});

  final HostView view;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('🎄 Podium 🎄', style: Theme.of(context).textTheme.displayMedium),
        const SizedBox(height: 32),
        SizedBox(width: 700, child: LeaderboardList(players: view.players, limit: 3)),
      ]),
    );
  }
}

String _hostErrorText(Object? code, Object? fallback) => switch (code) {
      'no_players' => 'Il faut au moins un joueur pour commencer.',
      _ => '${fallback ?? 'Erreur'}',
    };
