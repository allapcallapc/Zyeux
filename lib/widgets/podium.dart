import 'package:flutter/material.dart';

import '../models/game_views.dart';
import '../theme/app_colors.dart';

/// The end of the game on the TV: three real podium steps (2nd, 1st, 3rd)
/// that rise one after the other, from 3rd place to the winner, then
/// everyone else ranked underneath. Players with the same score share a
/// place and a step (1st, 2nd, 2nd, 4th...).
class Podium extends StatefulWidget {
  const Podium({super.key, required this.players});

  /// Best first (the server's ranking).
  final List<PlayerScore> players;

  @override
  State<Podium> createState() => _PodiumState();
}

/// The players sharing one place.
class _Place {
  _Place(this.rank, this.score);
  final int rank;
  final int score;
  final names = <String>[];
}

class _PodiumState extends State<Podium> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 4200))
    ..forward();

  /// Gold, silver, bronze - by place, so a tie for 1st is followed by a
  /// bronze 3rd, not a silver one.
  static Color _stepColor(int rank) => switch (rank) {
        1 => AppColors.gold,
        2 => const Color(0xFFB0BEC5),
        3 => const Color(0xFFC47F45),
        _ => const Color(0xFF8FA3C8),
      };
  static const _stepHeights = [1.0, 0.72, 0.52];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<_Place> get _places {
    final places = <_Place>[];
    for (final (i, p) in widget.players.indexed) {
      if (places.isEmpty || places.last.score != p.score) places.add(_Place(i + 1, p.score));
      places.last.names.add(p.name);
    }
    return places;
  }

  /// [index] 0 = winner. The 3rd step rises first, the winner's last.
  Animation<double> _rise(int index) {
    final start = [0.42, 0.18, 0.0][index];
    return CurvedAnimation(
      parent: _controller,
      curve: Interval(start, start + 0.3, curve: Curves.easeOutBack),
    );
  }

  @override
  Widget build(BuildContext context) {
    final places = _places;
    if (places.isEmpty) {
      return Center(
        child: Text('Merci d\'avoir joué! 🎄', style: Theme.of(context).textTheme.displayMedium),
      );
    }
    final podium = places.take(3).toList();
    final rest = [
      for (final place in places.skip(3))
        for (final name in place.names) (rank: place.rank, name: name, score: place.score),
    ];
    final winners = podium.first.names;
    final ending = CurvedAnimation(parent: _controller, curve: const Interval(0.75, 1, curve: Curves.easeOut));

    return LayoutBuilder(builder: (context, constraints) {
      final stepWidth = (constraints.maxWidth / 4.2).clamp(140.0, 300.0);
      final maxStep = (constraints.maxHeight * (rest.isEmpty ? 0.42 : 0.32)).clamp(80.0, 320.0);
      return Column(children: [
        FadeTransition(
          opacity: ending,
          child: Text(
            'Joyeux Noël, ${_names(winners)}!',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.displaySmall?.copyWith(color: const Color(0xFFFFE9A8)),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          // Shrinks as a whole on a small laptop screen instead of overflowing.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.bottomCenter,
            child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // 2nd, 1st, 3rd, like a real podium.
              for (final index in [1, 0, 2])
                if (index < podium.length)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: _step(context, podium[index], index, stepWidth, maxStep),
                  )
                else
                  SizedBox(width: stepWidth + 12),
            ],
          ),
          ),
        ),
        if (rest.isNotEmpty) ...[
          const SizedBox(height: 16),
          FadeTransition(
            opacity: ending,
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in rest)
                  Container(
                    width: 260,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppColors.nightLight.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(children: [
                      SizedBox(
                        width: 44,
                        child: Text('${p.rank}ᵉ',
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.white70)),
                      ),
                      Expanded(
                        child: Text(p.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20)),
                      ),
                      Text('${p.score}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                    ]),
                  ),
              ],
            ),
          ),
        ],
        // Room for the "Retour aux questions" button.
        const SizedBox(height: 64),
      ]);
    });
  }

  Widget _step(BuildContext context, _Place place, int index, double width, double maxStep) {
    final rise = _rise(index);
    final winner = index == 0;
    return AnimatedBuilder(
      animation: rise,
      builder: (context, _) {
        final t = rise.value;
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: SizedBox(
            width: width,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (winner) const Text('👑', style: TextStyle(fontSize: 44)),
              for (final name in place.names.take(4))
                Text(
                  name,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: winner ? 34 : 26,
                    fontWeight: FontWeight.bold,
                    color: winner ? AppColors.gold : Colors.white,
                  ),
                ),
              if (place.names.length > 4)
                Text('+ ${place.names.length - 4} ${place.names.length == 5 ? 'autre' : 'autres'}',
                    style: const TextStyle(fontSize: 18)),
              Text('${place.score} points', style: const TextStyle(fontSize: 18, color: Color(0xFFC9D6EA))),
              const SizedBox(height: 6),
              Container(
                width: width,
                height: (maxStep * _stepHeights[index] * t).clamp(0.0, double.infinity),
                alignment: Alignment.topCenter,
                padding: const EdgeInsets.only(top: 8),
                decoration: BoxDecoration(
                  color: _stepColor(place.rank),
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
                ),
                child: Text(
                  '${place.rank}',
                  style: TextStyle(
                    fontSize: winner ? 64 : 48,
                    fontWeight: FontWeight.bold,
                    color: AppColors.night,
                    height: 1,
                  ),
                ),
              ),
            ]),
          ),
        );
      },
    );
  }

  static String _names(List<String> names) => names.length == 1
      ? names.first
      : '${names.take(names.length - 1).join(', ')} et ${names.last}';
}
