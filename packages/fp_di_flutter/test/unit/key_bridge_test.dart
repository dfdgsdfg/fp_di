import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_di/fp_di.dart';
import 'package:fp_di_flutter/fp_di_flutter.dart';
import 'package:fp_di_flutter/src/runtime/watched_keys.dart';

void main() {
  group('fp_di_flutter direct IdentityKey/LocalKey interop', () {
    test(
      'round-trips TypedIdentityKey, DiSetKey, DiMapKey, and DiMapEntryKey',
      () {
        const plainKey = TypedIdentityKey<int>.named('count');
        const unnamedKey = TypedIdentityKey<int>();
        const setKey = DiSetKey<int>(name: 'tags');
        const mapKey = DiMapKey<String>(name: 'routes');
        final entryKey = mapKey.entryKey('home');
        const feature = ValueIdentityKey<String>('feature');
        const env = ValueIdentityKey<String>('prod');

        for (final diKey in <IdentityKey>[
          plainKey,
          unnamedKey,
          setKey,
          mapKey,
          entryKey,
          plainKey.under(feature).scoped(env),
          setKey.under(feature).scoped(env),
          mapKey.under(feature).scoped(env),
          entryKey.under(feature).scoped(env),
        ]) {
          final localKey = diKey.toLocalKey();
          expect(localKey, isNot(isA<GlobalKey>()));
          expect(localKey.tryToIdentityKey(), diKey);
        }

        expect(
          plainKey.toLocalKey(),
          const TypedIdentityKey<int>.named('count').toLocalKey(),
        );
        expect(
          plainKey.toLocalKey(),
          isNot(
            equals(const TypedIdentityKey<num>.named('count').toLocalKey()),
          ),
        );
        expect(
          mapKey.toLocalKey(),
          isNot(equals(const DiSetKey<String>(name: 'routes').toLocalKey())),
        );
      },
    );

    testWidgets(
      'preserves ScopeBuilder and StatefulWidget state across rebuilds',
      (tester) async {
        final root = Scope(
          module: Module(
            components: [
              Component.value(
                value: 10,
                key: const TypedIdentityKey<int>.named('base'),
              ),
            ],
          ),
        );
        await root.initialize();

        const scopeKey = TypedIdentityKey<String>.named('sessionScope');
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

    testWidgets(
      'rejects DiCollectionKey across ScopeProvider and BuildContext helpers '
      'without mutating watched keys',
      (tester) async {
        const setKey = DiSetKey<int>(name: 'tags');
        const mapKey = DiMapKey<String>(name: 'routes');

        final root = Scope(
          module: Module(
            components: [
              Component<int>.into(
                key: setKey,
                dependency: Dependency(create: () => 1),
              ),
              Component<String>.value(value: '/', key: mapKey.entryKey('home')),
            ],
          ),
        );
        await root.initialize();

        late BuildContext captured;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ScopeProvider.fixed(
              scope: root,
              child: Builder(
                builder: (context) {
                  captured = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        expect(
          () => ScopeProvider.of(captured, key: setKey),
          throwsArgumentError,
        );
        expect(
          () => ScopeProvider.maybeOf(captured, nodeKey: mapKey),
          throwsArgumentError,
        );
        expect(() => captured.di(key: setKey), throwsArgumentError);
        expect(() => captured.maybeDi(key: setKey), throwsArgumentError);
        expect(() => captured.watchDi(key: setKey), throwsArgumentError);
        expect(() => captured.watchMaybeDi(key: mapKey), throwsArgumentError);
        expect(() => captured.maybeDiNode(key: setKey), throwsArgumentError);
        expect(
          () => captured.watchMaybeDiNode(key: mapKey),
          throwsArgumentError,
        );
        expect(
          (tester.state(find.byType(ScopeProvider)) as WatchedKeys)
              .debugWatchedKeys,
          isEmpty,
        );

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
