// A `ScopeProvider` stops to watch a key when no widget watches it.
//
// The framework keeps each aspect of a dependent until the dependent leaves
// the tree. The provider compares the node of each watched key at each
// transition of the runtime, so a key that no widget watches must leave the
// watched keys: after an unmount, and after a rebuild with other keys.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_di/fp_di.dart';
import 'package:fp_di_flutter/fp_di_flutter.dart';
import 'package:fp_di_flutter/src/runtime/watched_keys.dart';

const _a = TypedIdentityKey<int>.named('a');
const _b = TypedIdentityKey<int>.named('b');
const _c = TypedIdentityKey<int>.named('c');
const _d = TypedIdentityKey<int>.named('d');

Module _module() => Module(
  components: [
    for (final (key, value) in [(_a, 1), (_b, 2), (_c, 3), (_d, 4)])
      Component<int>.value(value: value, key: key),
  ],
);

/// The keys that the closest provider compares now.
Set<TypedIdentityKey<Object?>> _watched(WidgetTester tester) =>
    (tester.state(find.byType(ScopeProvider)) as WatchedKeys).debugWatchedKeys;

Widget _host(Scope scope, List<Widget> children) => Directionality(
  textDirection: TextDirection.ltr,
  child: ScopeProvider.fixed(
    scope: scope,
    child: Column(children: children),
  ),
);

Widget _watchDi(TypedIdentityKey<int> key) =>
    Builder(builder: (context) => Text('${context.watchDi<int>(key: key)}'));

Widget _watchMaybeDi(TypedIdentityKey<int> key) => Builder(
  builder: (context) => Text('${context.watchMaybeDi<int>(key: key)}'),
);

Widget _watchMaybeDiNode(TypedIdentityKey<int> key) => Builder(
  builder: (context) =>
      Text('${context.watchMaybeDiNode<int>(key: key)?.state.phase}'),
);

void main() {
  testWidgets('an unmount of each watcher reclaims its keys', (tester) async {
    final scope = await Scope(module: _module()).initialize();
    await tester.pumpWidget(
      _host(scope, [
        _watchDi(_a),
        _watchMaybeDi(_b),
        _watchMaybeDiNode(_c),
        // One widget that watches the value and the node of one key.
        Builder(
          builder: (context) => Text(
            '${context.watchMaybeDi<int>(key: _d)} '
            '${context.watchMaybeDiNode<int>(key: _d)?.state.phase}',
          ),
        ),
        // A read without a watch registers no key.
        Builder(builder: (context) => Text('${context.di<int>(key: _a)}')),
      ]),
    );
    expect(_watched(tester), {_a, _b, _c, _d});
    expect(() => _watched(tester).add(_a), throwsUnsupportedError);

    await tester.pumpWidget(
      _host(scope, [_watchDi(_a), _watchMaybeDiNode(_c)]),
    );
    expect(_watched(tester), {_a, _c});

    await tester.pumpWidget(_host(scope, const []));
    expect(_watched(tester), isEmpty);
  });

  testWidgets('a key stays watched while one of its watchers is mounted', (
    tester,
  ) async {
    final scope = await Scope(module: _module()).initialize();
    final first = _watchDi(_a);
    final second = _watchMaybeDiNode(_a);
    await tester.pumpWidget(_host(scope, [first, second]));
    expect(_watched(tester), {_a});

    await tester.pumpWidget(_host(scope, [second]));
    expect(_watched(tester), {_a});

    await tester.pumpWidget(_host(scope, const []));
    expect(_watched(tester), isEmpty);
  });

  testWidgets('a rebuild with another key reclaims the old key', (
    tester,
  ) async {
    final scope = await Scope(module: _module()).initialize();
    final keys = ValueNotifier<List<TypedIdentityKey<int>>>([_a]);
    addTearDown(keys.dispose);
    var builds = 0;
    await tester.pumpWidget(
      _host(scope, [
        ValueListenableBuilder<List<TypedIdentityKey<int>>>(
          valueListenable: keys,
          builder: (context, watched, _) {
            builds++;
            return Text(
              watched.map((key) => context.watchDi<int>(key: key)).join(' '),
            );
          },
        ),
      ]),
    );
    expect(_watched(tester), {_a});

    keys.value = [_b];
    await tester.pump();
    expect(builds, 2);
    expect(find.text('2'), findsOneWidget);
    expect(_watched(tester), {_b});

    // A rebuild that drops one key of several keeps the others.
    keys.value = [_b, _c];
    await tester.pump();
    expect(_watched(tester), {_b, _c});
    keys.value = [_c];
    await tester.pump();
    expect(_watched(tester), {_c});

    // A key that a rebuild registers again, after another key, stays.
    keys.value = [_d, _c];
    await tester.pump();
    expect(_watched(tester), {_c, _d});
    expect(builds, 5);
  });

  testWidgets('a lookup through the context of an ancestor keeps its keys', (
    tester,
  ) async {
    final scope = Scope(module: _module());
    final tick = ValueNotifier<int>(0);
    addTearDown(tick.dispose);
    var outerBuilds = 0;
    var innerBuilds = 0;
    await tester.pumpWidget(
      _host(scope, [
        Builder(
          builder: (outer) {
            outerBuilds++;
            final phase = outer.watchMaybeDiNode<int>(key: _a)?.state.phase;
            return ValueListenableBuilder<int>(
              valueListenable: tick,
              builder: (_, _, _) {
                innerBuilds++;
                // The inner builder reads the context of the outer widget.
                return Text('$phase ${outer.watchMaybeDi<int>(key: _b)}');
              },
            );
          },
        ),
      ]),
    );
    expect(_watched(tester), {_a, _b});

    // Only the inner builder rebuilds. The outer widget keeps both keys.
    tick.value++;
    await tester.pump();
    expect((outerBuilds, innerBuilds), (1, 2));
    expect(_watched(tester), {_a, _b});

    // A transition of the node of the first key still rebuilds the outer
    // widget.
    await scope.initialize();
    await tester.pump();
    expect(outerBuilds, 2);
    expect(find.text('${NodePhase.active} 2'), findsOneWidget);
    expect(_watched(tester), {_a, _b});
  });

  testWidgets('a watcher that moves to another parent keeps its key', (
    tester,
  ) async {
    final scope = await Scope(module: _module()).initialize();
    final key = GlobalKey();
    await tester.pumpWidget(
      _host(scope, [KeyedSubtree(key: key, child: _watchDi(_a))]),
    );
    expect(_watched(tester), {_a});

    await tester.pumpWidget(
      _host(scope, [
        SizedBox(
          child: KeyedSubtree(key: key, child: _watchDi(_a)),
        ),
      ]),
    );
    expect(_watched(tester), {_a});

    await tester.pumpWidget(_host(scope, const []));
    expect(_watched(tester), isEmpty);
  });

  testWidgets('a transition after the last unmount schedules no comparison', (
    tester,
  ) async {
    final scope = Scope(module: _module());
    await tester.pumpWidget(_host(scope, [_watchMaybeDiNode(_a)]));
    expect(_watched(tester), {_a});

    await tester.pumpWidget(_host(scope, const []));
    expect(_watched(tester), isEmpty);
    expect(tester.binding.hasScheduledFrame, isFalse);

    // The activation of each member is a transition of the runtime.
    await scope.initialize();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets(
    'a transition while a watcher is mounted schedules a comparison',
    (tester) async {
      final scope = Scope(module: _module());
      await tester.pumpWidget(_host(scope, [_watchMaybeDiNode(_a)]));
      expect(_watched(tester), {_a});
      expect(tester.binding.hasScheduledFrame, isFalse);

      await scope.initialize();
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pump();
      expect(find.text('${NodePhase.active}'), findsOneWidget);
    },
  );
}
