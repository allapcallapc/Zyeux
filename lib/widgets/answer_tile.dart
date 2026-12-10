import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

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
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                // The right answer at the reveal: a white badge with a check
                // in the tile's color, before the name (away from the count).
                if (state == AnswerTileState.correct) ...[
                  Container(
                    width: 36,
                    height: 36,
                    decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                    child: Icon(Icons.check_rounded, color: color, size: 28, weight: 700),
                  ),
                  const SizedBox(width: 14),
                ],
                // A long name in a narrow tile shrinks rather than being cut.
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                if (trailing != null) ...[const SizedBox(width: 16), trailing!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum AnswerTileState { normal, correct, wrong, notChosen }
