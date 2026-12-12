import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zyeux/widgets/venn_diagram.dart';

void main() {
  const kids = VennSet(name: 'Enfants', members: {'Milan', 'Éliott', 'Henri'}, color: Colors.red);
  const dogs = VennSet(name: 'Chiens', members: {'Frimousse', 'Lily'}, color: Colors.blue);
  const family = VennSet(name: 'Famille', members: {'Ald', 'Môd', 'Milan', 'Éliott', 'Henri'}, color: Colors.green);

  for (final sets in const [
    [kids],
    [kids, dogs],
    [kids, dogs, family],
  ]) {
    for (final width in const [360.0, 900.0]) {
      testWidgets('${sets.length} group(s), $width wide: every name written once', (tester) async {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: SizedBox(width: width, child: VennDiagram(sets: sets)))),
        ));
        expect(tester.takeException(), isNull);
        for (final s in sets) {
          expect(find.text(s.name), findsOneWidget);
        }
        final text = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').join('\n');
        for (final name in {for (final s in sets) ...s.members}) {
          expect(RegExp('(^|\\n)${RegExp.escape(name)}(\\n|\$)').allMatches(text), hasLength(1), reason: name);
        }
      });
    }
  }

  testWidgets('people can be shown as something else (their eyes)', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 600,
          child: VennDiagram(
            sets: const [kids, family],
            person: (name) => SizedBox(width: 64, height: 27, child: Text('eyes:$name')),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('eyes:Milan'), findsOneWidget);
    expect(find.text('eyes:Ald'), findsOneWidget);
  });
}
