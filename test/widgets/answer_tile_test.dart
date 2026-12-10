import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zyeux/widgets/answer_tile.dart';

void main() {
  // The TV screen on a phone held sideways gives small tiles: the name must
  // shrink to fit, not overflow or be cut.
  for (final size in const [Size(150, 48), Size(330, 48), Size(400, 84)]) {
    testWidgets('a long name fits a ${size.width}x${size.height} tile', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox.fromSize(
              size: size,
              child: const AnswerTile(
                index: 0,
                label: 'Marie-Christine Lamoureux',
                state: AnswerTileState.correct,
                trailing: Text('12'),
              ),
            ),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
      expect(find.text('Marie-Christine Lamoureux'), findsOneWidget);
    });
  }
}
