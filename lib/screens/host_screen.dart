import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/game_views.dart';
import '../services/admin_auth.dart';
import '../services/fullscreen.dart';
import '../services/game_socket.dart';
import '../theme/app_colors.dart';
import '../widgets/answer_tile.dart';
import '../widgets/characters.dart';
import '../widgets/countdown.dart';
import '../widgets/eye_photo.dart';
import '../widgets/leaderboard_list.dart';
import '../widgets/podium.dart';
import '../widgets/reveal.dart';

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
                  // A phone held sideways (mirrored to a TV) is short: less margin.
                  padding: EdgeInsets.all(MediaQuery.sizeOf(context).height < 500 ? 12 : 32),
                  child: view == null
                      ? const Center(child: CircularProgressIndicator())
                      // The screen above, a bar of its own below: the QR code
                      // and the buttons never cover anything.
                      : _body(view),
                ),
              ),
              // Floats in the bottom-right corner; the screens leave it room.
              floatingActionButton: view == null
                  ? null
                  : Row(mainAxisSize: MainAxisSize.min, children: [
                      if (Fullscreen.supported) ...[const _FullscreenButton(), const SizedBox(width: 8)],
                      _mainButton(context, view),
                    ]),
            );
          },
        ),
      ),
    );
  }

  Widget _mainButton(BuildContext context, HostView view) => view.phase == Phase.podium
                  // The game is over: back to the questions, to start another.
                  ? FloatingActionButton.extended(
                      onPressed: () => Navigator.pushNamedAndRemoveUntil(context, '/admin', (_) => false),
                      icon: const Icon(Icons.arrow_back),
                      label: const Text('Retour aux questions'),
                    )
                  : FloatingActionButton.extended(
                      onPressed: _next,
                      icon: const Icon(Icons.arrow_forward),
                      label: Text(_nextLabel(view)),
                    );

  String _nextLabel(HostView view) => switch (view.phase) {
        Phase.lobby => 'Commencer',
        Phase.howto => 'Essayer',
        Phase.question => 'Passer',
        Phase.reveal when view.question?.practice ?? false => "C'est parti!",
        Phase.reveal => view.question?.number == view.questionCount ? 'Podium' : 'Classement',
        _ => 'Question suivante',
      };

  Widget _body(HostView view) {
    final question = view.question;
    return switch (view.phase) {
      Phase.lobby => _Lobby(view: view),
      // Bottom room for the floating buttons.
      Phase.howto => const Padding(padding: EdgeInsets.only(bottom: 64), child: _HowTo()),
      Phase.question || Phase.reveal when question != null => _Question(view: view, question: question),
      Phase.leaderboard => Padding(
          padding: const EdgeInsets.only(bottom: 64),
          child: Center(child: SizedBox(width: 700, child: LeaderboardList(players: view.players))),
        ),
      Phase.podium => Podium(players: view.players),
      _ => const SizedBox.shrink(),
    };
  }
}

class _Lobby extends StatelessWidget {
  const _Lobby({required this.view});

  final HostView view;

  @override
  Widget build(BuildContext context) {
    final joinUrl = _joinUrl(view.code);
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

/// The QR code to join this game (hash URL: GitHub Pages can't route
/// /join/ABCD paths, but #/join/ABCD always loads index.html).
String _joinUrl(String code) => '${Uri.base.origin}${Uri.base.path}#/join/$code';

/// A small QR code and the game code in a corner of the TV during the
/// game, for guests who arrive late.
class _JoinCorner extends StatelessWidget {
  const _JoinCorner({required this.code, required this.size});

  final String code;
  /// Height of the QR code: as tall as the timer next to it.
  final double size;

  @override
  Widget build(BuildContext context) {
    // QR code and game code side by side: as flat as the header line.
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        QrImageView(data: _joinUrl(code), size: size - 8, padding: EdgeInsets.zero),
        const SizedBox(width: 6),
        Text(code,
            style: const TextStyle(color: AppColors.night, fontSize: 15, fontWeight: FontWeight.bold, letterSpacing: 2)),
        const SizedBox(width: 4),
      ]),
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
    // The header line's height (timer, QR code): less on a short screen.
    final header = MediaQuery.sizeOf(context).height < 500 ? 52.0 : 72.0;
    final character = CharacterFrame(
      character: question.character,
      shape: question.eyeShape,
      spacing: question.eyeSpacing,
      eyes: EyePhoto(photoId: question.photoId, radius: 0, fit: BoxFit.cover),
    );
    // TV layout: the picture takes the whole height on the left, the
    // answers are stacked on the right.
    final picture = revealing
        // The big moment: the person appears in the character, then the name.
        ? RevealingCharacter(
            key: ValueKey('reveal-${question.number}'),
            // The practice: the drawn eyes turn out to be Santa's.
            character: question.practice ? ChristmasCharacter.santa : question.character,
            shape: question.eyeShape,
            spacing: question.eyeSpacing,
            eyesPhotoId: question.photoId,
            facePhotoId: view.facePhotoId,
                cutoutPhotoId: view.cutoutPhotoId,
            faceBox: view.faceBox,
            name: question.choices[view.correctIndex ?? 0],
            showName: false,
          )
        : Center(child: character);
    final tiles = [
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
                  style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.bold))
              : null,
        ),
    ];
    // All the answers always fit: a column of tiles up to 84 high on a TV;
    // on a short screen (a phone held sideways, mirrored to a TV) a 2x2 grid,
    // so each tile stays tall enough for its name.
    final answers = LayoutBuilder(builder: (context, box) {
      final n = tiles.length;
      final gap = (box.maxHeight * 0.03).clamp(6.0, 14.0);
      final columnTile = (box.maxHeight - gap * (n - 1)) / n;
      if (columnTile >= 64 || n < 3) {
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, t) in tiles.indexed) ...[
              if (i > 0) SizedBox(height: gap),
              SizedBox(height: columnTile.clamp(48.0, 84.0), child: t),
            ],
          ],
        );
      }
      final rows = (n / 2).ceil();
      final tile = ((box.maxHeight - gap * (rows - 1)) / rows).clamp(48.0, 120.0);
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var r = 0; r < rows; r++) ...[
            if (r > 0) SizedBox(height: gap),
            SizedBox(
              height: tile,
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: tiles[r * 2]),
                SizedBox(width: gap),
                Expanded(child: r * 2 + 1 < n ? tiles[r * 2 + 1] : const SizedBox.shrink()),
              ]),
            ),
          ],
        ],
      );
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          if (question.practice) ...[
            const Text("Question d'essai", style: TextStyle(fontSize: 28)),
            const SizedBox(width: 16),
            const Chip(label: Text('Ne compte pas')),
          ] else
            Text('Question ${question.number}/${question.count}', style: const TextStyle(fontSize: 28)),
          const Spacer(),
          if (!revealing && view.players.isNotEmpty)
            Text('${view.answeredCount}/${view.players.length} réponses  ', style: const TextStyle(fontSize: 24)),
          // Latecomers can scan in at any time.
          _JoinCorner(code: view.code, size: header),
          if (!revealing) ...[
            const SizedBox(width: 16),
            Countdown(endsAt: question.endsAt, size: header),
          ],
        ]),
        const SizedBox(height: 16),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 6, child: picture),
            const SizedBox(width: 32),
            Expanded(
              flex: 4,
              // Room at the bottom for the floating buttons.
              child: Padding(padding: const EdgeInsets.only(bottom: 72), child: answers),
            ),
          ]),
        ),
        const SizedBox(height: 72), // room for the Next button
      ],
    );
  }
}


String _hostErrorText(Object? code, Object? fallback) => switch (code) {
      'no_players' => 'Il faut au moins un joueur pour commencer.',
      _ => '${fallback ?? 'Erreur'}',
    };

/// Full screen on/off, in the top corner (also the way to hide the phone's
/// bars when it is mirrored to a TV).
class _FullscreenButton extends StatefulWidget {
  const _FullscreenButton();

  @override
  State<_FullscreenButton> createState() => _FullscreenButtonState();
}

class _FullscreenButtonState extends State<_FullscreenButton> {
  late final void Function() _stop;

  @override
  void initState() {
    super.initState();
    _stop = Fullscreen.listen(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final on = Fullscreen.active;
    return IconButton.filledTonal(
      tooltip: on ? 'Quitter le plein écran' : 'Plein écran',
      icon: Icon(on ? Icons.fullscreen_exit : Icons.fullscreen),
      onPressed: Fullscreen.toggle,
    );
  }
}

/// "How to play", before the practice question: three big steps, readable
/// from the couch (scaled down to fit a short screen).
class _HowTo extends StatelessWidget {
  const _HowTo();

  static const _steps = [
    ('👀', 'Regarde les yeux\nsur la télé'),
    ('📱', 'Choisis le nom\nsur ton téléphone'),
    ('⚡', 'Plus tu es rapide,\nplus tu as de points'),
  ];

  @override
  Widget build(BuildContext context) => Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Comment jouer', style: TextStyle(fontSize: 56, fontWeight: FontWeight.bold)),
            const SizedBox(height: 48),
            Row(mainAxisSize: MainAxisSize.min, children: [
              for (final (i, (emoji, text)) in _steps.indexed) ...[
                if (i > 0) const SizedBox(width: 56),
                SizedBox(
                  width: 320,
                  child: Column(children: [
                    Text(emoji, style: const TextStyle(fontSize: 96)),
                    const SizedBox(height: 16),
                    Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 30, height: 1.3)),
                  ]),
                ),
              ],
            ]),
            const SizedBox(height: 48),
            const Text("On commence par une question d'essai.", style: TextStyle(fontSize: 26, color: Colors.white70)),
          ]),
        ),
      );
}
