import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_di/fp_di.dart';
import 'package:fp_di_flutter/fp_di_flutter.dart';

void main() {
  group('DiKeyLocalKeyBridge', () {
    test('round-trips DiKey, DiSetKey, DiMapKey, and DiMapEntryKey', () {
      const plainKey = DiKey<int>(name: 'count');
      const unnamedKey = DiKey<int>();
      const setKey = DiSetKey<int>(name: 'tags');
      const mapKey = DiMapKey<String>(name: 'routes');
      final entryKey = mapKey.entryKey('home');

      for (final diKey in <DiKeyBase>[
        plainKey,
        unnamedKey,
        setKey,
        mapKey,
        entryKey,
      ]) {
        final localKey = diKey.toLocalKey();
        expect(localKey, isNot(isA<GlobalKey>()));
        expect(localKey.toIdentityKey(), diKey.identityKey);
      }

      expect(
        plainKey.toLocalKey(),
        const DiKey<int>(name: 'count').toLocalKey(),
      );
      expect(
        plainKey.toLocalKey(),
        isNot(equals(const DiKey<num>(name: 'count').toLocalKey())),
      );
      expect(
        mapKey.toLocalKey(),
        isNot(equals(const DiSetKey<String>(name: 'routes').toLocalKey())),
      );
    });

    testWidgets(
      'preserves ScopeBuilder and StatefulWidget state across rebuilds',
      (tester) async {
        final root = Scope(
          module: Module(
            components: [
              Component.value(value: 10, key: const DiKey<int>(name: 'base')),
            ],
          ),
        );
        await root.initialize();

        const scopeKey = DiKey<String>(name: 'sessionScope');
        var childCreates = 0;

        Widget buildTree(int outerTick) => Directionality(
          textDirection: TextDirection.ltr,
          child: ScopeProvider.fixed(
            scope: root,
            child: Column(
              children: [
                Text('tick:$outerTick'),
                ScopeBuilder(
                  key: scopeKey.toLocalKey(),
                  create: (parent) {
                    childCreates++;
                    return parent.child();
                  },
                  builder: (context, snapshot, child) =>
                      snapshot.scope.isInitialized
                      ? const _CounterBox()
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        );

        await tester.pumpWidget(buildTree(1));
        await tester.pump();
        expect(childCreates, 1);
        expect(find.text('count:0'), findsOneWidget);

        await tester.tap(find.byType(GestureDetector));
        await tester.pump();
        expect(find.text('count:1'), findsOneWidget);

        await tester.pumpWidget(buildTree(2));
        await tester.pump();
        expect(childCreates, 1);
        expect(find.text('tick:2'), findsOneWidget);
        expect(find.text('count:1'), findsOneWidget);

        await root.dispose();
      },
    );
  });
}

class _CounterBox extends StatefulWidget {
  const _CounterBox();

  @override
  State<_CounterBox> createState() => _CounterBoxState();
}

class _CounterBoxState extends State<_CounterBox> {
  int _count = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => setState(() => _count++),
    child: Text('count:$_count'),
  );
}
