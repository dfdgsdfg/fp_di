import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_di/fp_di.dart';
import 'package:fp_di/testing.dart';
import 'package:fp_di_flutter/fp_di_flutter.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

const _messageKey = TypedIdentityKey<String>.named('message');

final class _WidgetScopeHarness {
  _WidgetScopeHarness({required this.scope, required this.mountedNotifier});

  final TemporalScope scope;
  final ValueNotifier<bool> mountedNotifier;
  bool initialized = false;
  bool disposed = false;
}

void main() {
  group('V-T-DI-TMP-005 fp_di_flutter & widgetPropertyTest integration', () {
    testWidgets(
      'TemporalScope works inside ScopeProvider and ScopeBoundary without '
      'fp_di_flutter modifications',
      (tester) async {
        final violations = await TemporalTestZone.capture(() async {
          final scope = TemporalScope(
            Scope(
              module: Module(
                components: [
                  Component.value(value: 'hello di', key: _messageKey),
                ],
              ),
            ),
            spec: DiTemporalSpecs.lifecycle(disposalWithinSteps: 6),
          );
          await scope.initialize();

          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: ScopeProvider.fixed(
                scope: scope,
                child: ScopeBoundary(
                  scope: scope,
                  debugLabel: 'boundary-hold',
                  builder: (context, state, _) {
                    final value = context.di<String>(key: _messageKey);
                    return Text('$value:${state.phase.name}');
                  },
                ),
              ),
            ),
          );
          expect(find.text('hello di:initialized'), findsOneWidget);
          expect(
            scope.monitor.trace.any((s) => s.event is ScopeHoldOpened),
            isTrue,
          );

          // Unmount ScopeBoundary -> releases boundary hold cleanly.
          await tester.pumpWidget(const SizedBox.shrink());
          expect(
            scope.monitor.trace.any(
              (s) =>
                  s.event is ScopeHoldClosed &&
                  (s.event as ScopeHoldClosed).openHoldCount == 0,
            ),
            isTrue,
          );

          await scope.dispose();
          scope.checkQuiescence();
        });
        expect(violations, isEmpty);
      },
    );

    testWidgets(
      'widgetPropertyTest verifies randomized ScopeBoundary mount/unmount '
      'sequences against DiTemporalSpecs.lifecycle()',
      (tester) async {
        await widgetPropertyTest<_WidgetScopeHarness>(
          setup: (_, _) async {
            final scope = TemporalScope(
              Scope(
                module: Module(
                  components: [Component.value(value: 'pbt', key: _messageKey)],
                ),
              ),
              spec: DiTemporalSpecs.lifecycle(disposalWithinSteps: 6),
            );
            final mounted = ValueNotifier<bool>(false);
            await tester.pumpWidget(
              Directionality(
                textDirection: TextDirection.ltr,
                child: ValueListenableBuilder<bool>(
                  valueListenable: mounted,
                  builder: (_, isMounted, _) {
                    if (!isMounted) return const SizedBox.shrink();
                    return ScopeBoundary(
                      scope: scope,
                      debugLabel: 'pbt-hold',
                      builder: (context, _, _) =>
                          Text(context.di<String>(key: _messageKey)),
                    );
                  },
                ),
              ),
            );
            return _WidgetScopeHarness(scope: scope, mountedNotifier: mounted);
          },
          pump: ([duration]) => tester.pump(duration),
          actions: [
            WidgetPbtAction<_WidgetScopeHarness>(
              name: 'initialize',
              guard: (h) => !h.initialized && !h.disposed,
              run: (h, _, _) async {
                await h.scope.initialize();
                h.initialized = true;
              },
            ),
            WidgetPbtAction<_WidgetScopeHarness>.sync(
              'mountBoundary',
              guard: (h) =>
                  h.initialized && !h.disposed && !h.mountedNotifier.value,
              (h) => h.mountedNotifier.value = true,
            ),
            WidgetPbtAction<_WidgetScopeHarness>.sync(
              'unmountBoundary',
              guard: (h) => h.mountedNotifier.value,
              (h) => h.mountedNotifier.value = false,
            ),
          ],
          teardown: (h) async {
            h.mountedNotifier.value = false;
            await tester.pump();
            h.mountedNotifier.dispose();
            if (!h.disposed) {
              await h.scope.dispose();
              h.disposed = true;
            }
          },
          runs: 8,
          maxSteps: 6,
          seed: 42,
        );
      },
    );
  });
}
