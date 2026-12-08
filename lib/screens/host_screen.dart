import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/game_views.dart';
import '../services/admin_auth.dart';
import '../services/game_socket.dart';
import '../theme/app_colors.dart';
import '../widgets/answer_tile.dart';
import '../widgets/characters.dart';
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
          // Scales down as a whole on a small laptop screen instead of
          // cutting off the code at the bottom.
          child: FittedBox(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('À qui sont ces yeux? 👀', style: Theme.of(context).textTheme.displaySmall),
              const SizedBox(height: 24),
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(16),
                child: QrImageView(data: joinUrl, size: 280),
              ),
              const SizedBox(height: 16),
              Text('ou va sur ${_shortUrl()} et entre le code', style: const TextStyle(fontSize: 24)),
              Text(view.code,
                  style: const TextStyle(fontSize: 96, fontWeight: FontWeight.bold, letterSpacing: 16, color: AppColors.gold)),
            ]),
          ),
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

/// The app's address without "https://" and the "#/..." part, for people
/// who can't scan the QR code.
String _shortUrl() => '${Uri.base.host}${Uri.base.path}'.replaceAll(RegExp(r'/$'), '');

class _Question extends StatelessWidget {
  const _Question({required this.view, required this.question});

  final HostView view;
  final QuestionView question;

  @override
  Widget build(BuildContext context) {
    final revealing = view.phase == Phase.reveal;
    final character = CharacterFrame(
      character: question.character,
      shape: question.eyeShape,
      spacing: question.eyeSpacing,
      eyes: EyePhoto(photoId: question.photoId, radius: 0, fit: BoxFit.cover),
    );
    // TV layout: the picture takes the whole height on the left, the
    // answers are stacked on the right.
    final picture = revealing
        // The big moment: the character next to the full face and the name.
        ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Flexible(child: character),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Icon(Icons.arrow_forward, size: 48),
            ),
            Flexible(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Flexible(
                  child: AspectRatio(
                    aspectRatio: 3 / 4,
                    child: EyePhoto(photoId: view.facePhotoId ?? question.photoId, radius: 24, fit: BoxFit.cover),
                  ),
                ),
                const SizedBox(height: 8),
                FittedBox(
                  child: Text(
                    question.choices[view.correctIndex ?? 0],
                    style: const TextStyle(fontSize: 48, fontWeight: FontWeight.bold, color: AppColors.gold),
                  ),
                ),
              ]),
            ),
          ])
        : Center(child: character);
    final answers = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, name) in question.choices.indexed) ...[
          SizedBox(
            height: 84,
            child: AnswerTile(
              index: i,
              label: name,
              state: !revealing
                  ? AnswerTileState.normal
                  : i == view.correctIndex
                      ? AnswerTileState.correct
                      : AnswerTileState.wrong,
              trailing: revealing
                  ? Text('${view.counts?[i] ?? 0}',
                      style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold))
                  : null,
            ),
          ),
          const SizedBox(height: 14),
        ],
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Text('Question ${question.number}/${question.count}', style: const TextStyle(fontSize: 28)),
          const Spacer(),
          if (!revealing) ...[
            if (view.players.isNotEmpty)
              Text('${view.answeredCount}/${view.players.length} réponses  ', style: const TextStyle(fontSize: 24)),
            Countdown(endsAt: question.endsAt, size: 72),
          ],
        ]),
        const SizedBox(height: 16),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 6, child: picture),
            const SizedBox(width: 32),
            Expanded(flex: 4, child: SingleChildScrollView(child: answers)),
          ]),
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
