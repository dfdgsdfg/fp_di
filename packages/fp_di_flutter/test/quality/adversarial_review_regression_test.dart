import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_di/fp_di.dart';
import 'package:fp_di_flutter/fp_di_flutter.dart';

const _kVal = TypedIdentityKey<String>.named('val');

void main() {
  testWidgets(
    'U-09: mounting ScopeBuilder under held disposeRequested parent succeeds '
    'and reports DisposedScopeError in snapshot',
    (tester) async {
      final parent = await Scope().initialize();
      final hold = parent.disposeHold(debugLabel: 'route-exit');
      unawaited(parent.dispose());
      expect(parent.state.phase, ScopePhase.disposeRequested);

      ScopeSnapshot? seenSnapshot;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ScopeProvider.fixed(
            scope: parent,
            child: ScopeBuilder(
              create: (p) => p.child(
                module: Module(
                  components: [Component.value(value: 'x', key: _kVal)],
                ),
              ),
              builder: (context, snapshot, child) {
                seenSnapshot = snapshot;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(seenSnapshot, isNotNull);
      expect(seenSnapshot!.phase, ScopePhase.disposeRequested);
      expect(seenSnapshot!.error, isA<DisposedScopeError>());

      hold.close();
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'U-11: A-B-A listenable swap during build notifies dependents and '
    'restores final scope value',
    (tester) async {
      final scopeA = await Scope(
        module: Module(
          components: [Component.value(value: 'A', key: _kVal)],
        ),
      ).initialize();
      final scopeB = await Scope(
        module: Module(
          components: [Component.value(value: 'B', key: _kVal)],
        ),
      ).initialize();
      final notifier = ValueNotifier<Scope>(scopeA);
      var swapDuringBuild = false;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ScopeProvider.listenable(
            scope: notifier,
            child: Builder(
              key: const ValueKey('outer'),
              builder: (context) {
                if (notifier.value == scopeA && swapDuringBuild) {
                  swapDuringBuild = false;
                  notifier.value = scopeB;
                }
                final v = context.watchDi<String>(key: _kVal);
                if (notifier.value == scopeB) {
                  notifier.value = scopeA;
                }
                return Text('v:$v');
              },
            ),
          ),
        ),
      );
      expect(find.text('v:A'), findsOneWidget);

      swapDuringBuild = true;
      tester.element(find.byType(Builder)).markNeedsBuild();
      await tester.pump();
      await tester.pump();
      expect(find.text('v:A'), findsOneWidget);

      await scopeA.dispose();
      await scopeB.dispose();
    },
  );

  testWidgets(
    'U-15: ScopeBuilder retries create() on change after throwing once',
    (tester) async {
      final parentA = await Scope().initialize();
      final parentB = await Scope().initialize();
      final parentC = await Scope().initialize();
      final notifier = ValueNotifier<Scope>(parentA);
      var bCalls = 0;
      var throwOnB = true;
      var swapInBuild = false;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ScopeProvider.listenable(
            scope: notifier,
            child: Builder(
              key: const ValueKey('outer'),
              builder: (context) {
                if (swapInBuild) {
                  swapInBuild = false;
                  notifier.value = parentC;
                  notifier.value = parentB;
                }
                return ScopeBuilder(
                  create: (p) {
                    if (identical(p, parentB)) {
                      bCalls++;
                      if (throwOnB) {
                        throwOnB = false;
                        throw StateError('transient create boom');
                      }
                    }
                    return p.child(
                      module: Module(
                        components: [Component.value(value: 'ok', key: _kVal)],
                      ),
                    );
                  },
                  builder: (context, snapshot, child) =>
                      Text(snapshot.scope.isInitialized ? 'ready' : 'loading'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('ready'), findsOneWidget);

      // Switch parentA -> parentB where create(parentB) throws once.
      final capturedErrors = <Object>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = (details) => capturedErrors.add(details.exception);
      try {
        notifier.value = parentB;
        await tester.pump();
      } finally {
        FlutterError.onError = previousOnError;
      }
      expect(capturedErrors, contains(isA<StateError>()));
      expect(bCalls, 1);

      // Re-notify dependents with parentB via mid-frame parentC -> parentB:
      // _parent stayed parentA, so create(parentB) retries and succeeds.
      swapInBuild = true;
      tester.element(find.byKey(const ValueKey('outer'))).markNeedsBuild();
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(bCalls, 2);
      expect(find.text('ready'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await parentA.dispose();
      await parentB.dispose();
      await parentC.dispose();
    },
  );
}
