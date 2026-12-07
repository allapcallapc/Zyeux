import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

const _shapes = [Icons.change_history, Icons.diamond, Icons.circle, Icons.square];

/// One of the (up to) four colored answer buttons. On the TV it's just a
/// label; on a phone it's the button. [state] dims/marks it at the reveal.
class AnswerTile extends StatelessWidget {
  const AnswerTile({
    super.key,
    required this.index,
    required this.label,
    this.onTap,
    this.state = AnswerTileState.normal,
    this.trailing,
  });

  final int index;
  final String label;
  final VoidCallback? onTap;
  final AnswerTileState state;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final color = AppColors.answers[index % AppColors.answers.length];
    final dimmed = state == AnswerTileState.wrong || state == AnswerTileState.notChosen;
    return Opacity(
      opacity: dimmed ? 0.35 : 1,
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Icon(_shapes[index % _shapes.length], color: Colors.white, size: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
                  ),
                ),
                if (state == AnswerTileState.correct) const Icon(Icons.check_circle, color: Colors.white, size: 32),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum AnswerTileState { normal, correct, wrong, notChosen }
