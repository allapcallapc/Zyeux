import 'package:flutter/material.dart';

import '../models/game_views.dart';
import '../theme/app_colors.dart';

/// Top [limit] players, best first, with last question's "+N".
class LeaderboardList extends StatelessWidget {
  const LeaderboardList({super.key, required this.players, this.limit = 5});

  final List<PlayerScore> players;
  final int limit;

  @override
  Widget build(BuildContext context) {
    final top = players.take(limit).toList();
    // A game run on the TV alone (no phones joined).
    if (top.isEmpty) {
      return const Text('Aucun joueur sur téléphone', textAlign: TextAlign.center, style: TextStyle(fontSize: 24));
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, p) in top.indexed)
          Card(
            color: i == 0 ? AppColors.gold : AppColors.nightLight,
            child: ListTile(
              leading: Text('${i + 1}', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
              title: Text(p.name, style: const TextStyle(fontSize: 24)),
              subtitle: p.streak >= 2 ? Text('🔥 ${p.streak} de suite') : null,
              trailing: Text(
                '${p.score}${p.lastPoints > 0 ? '  (+${p.lastPoints})' : ''}',
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),
            ),
          ),
      ],
    );
  }
}
