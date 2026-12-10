import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

typedef _UiSpec = TemporalSpec<String, String, String, void, void>;

Future<E> _captureThrown<E extends Object>(Future<void> Function() body) async {
  try {
    await body();
  } on E catch (err) {
    return err;
  }
  fail('Expected $E to be thrown');
}

final class _DetailRouteVM
    with TemporalHostMixin<String, String, String, void, void> {
  final bool ignoreWorkAfterExit;
  bool exited = false;
  bool disposed = false;
  String status = 'ready';

  _DetailRouteVM({required this.ignoreWorkAfterExit}) {
    initTemporalMonitor(initialState: status);
  }

  @override
  _UiSpec get temporalSpec => _UiSpec.all([
    FlutterTemporalSpecs.noWorkAfterRoutePop(),
    FlutterTemporalSpecs.noDoubleModal(),
    FlutterTemporalSpecs.noBuildPhaseSideEffects(),
    FlutterTemporalSpecs.noPostFrameAfterDispose(),
  ]);

  void markExited() {
    exited = true;
  }

  void completeFetch(String payload) {
    if (ignoreWorkAfterExit && (exited || disposed)) return;
    status = payload;
    recordTemporal((m) => m.onStateChange(status, event: 'FetchDone'));
  }

  void dispose() {
    disposed = true;
    disposeTemporalMonitor();
  }
}

final class _RouteHarness {
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  final TemporalNavigatorObserver observer = TemporalNavigatorObserver();
  final _DetailRouteVM vm;
  bool detailPushed = true;
  bool detailPopped = false;

  _RouteHarness({required bool ignoreWorkAfterExit})
    : vm = _DetailRouteVM(ignoreWorkAfterExit: ignoreWorkAfterExit);
}

final class _ModalHarness {
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
  final TemporalNavigatorObserver observer = TemporalNavigatorObserver();
  final _ModalVM vm = _ModalVM();
  BuildContext? pageContext;
}

final class _ModalVM
    with TemporalHostMixin<String, String, String, void, void> {
  _ModalVM() {
    initTemporalMonitor(initialState: 'idle');
  }

  @override
  _UiSpec get temporalSpec => FlutterTemporalSpecs.standard();

  void dispose() => disposeTemporalMonitor();
}

final class _SimpleUiVM
    with TemporalHostMixin<String, String, String, void, void> {
  final bool includeBackgroundTimers;
  final Set<Timer> _timers = <Timer>{};

  _SimpleUiVM({this.includeBackgroundTimers = false}) {
    initTemporalMonitor(initialState: 'idle');
  }

  @override
  _UiSpec get temporalSpec => includeBackgroundTimers
      ? FlutterTemporalSpecs.standard<String, String, String, void, void>() +
            FlutterTemporalSpecs.noBackgroundTimers()
      : FlutterTemporalSpecs.standard<String, String, String, void, void>();

  void startTimer() {
    TemporalAsyncZone.run<void, String, String, String, void, void>(this, () {
      late final Timer timer;
      timer = Timer(const Duration(seconds: 1), () => _timers.remove(timer));
      _timers.add(timer);
    });
  }

  void disposeTimers() {
    for (final t in _timers.toList(growable: false)) {
      t.cancel();
    }
    _timers.clear();
  }

  void emitInBuild() => recordTemporal((m) => m.onNotification('inBuild'));

  void dispose() => disposeTemporalMonitor();
}

void main() {
  group('temporal_prop_flutter temporal UI & widgetPropertyTest suite', () {
    testWidgets(
      'catches and shrinks async completion during 300ms route pop gap',
      (tester) async {
        Future<_RouteHarness> setupHarness({
          required bool ignoreWorkAfterExit,
        }) async {
          final h = _RouteHarness(ignoreWorkAfterExit: ignoreWorkAfterExit);
          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: h.navigatorKey,
              navigatorObservers: [h.observer],
              home: Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      h.navigatorKey.currentState!.push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              TemporalWidgetScope<
                                String,
                                String,
                                String,
                                void,
                                void
                              >(
                                host: h.vm,
                                navigatorObserver: h.observer,
                                disposeHostMonitorOnUnmount: true,
                                builder: (_) =>
                                    const Scaffold(body: Text('DetailPage')),
                              ),
                        ),
                      );
                    },
                    child: const Text('OpenDetail'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('OpenDetail'));
          await tester.pumpAndSettle();
          expect(find.text('DetailPage'), findsOneWidget);
          return h;
        }

        Future<void> teardownHarness(_RouteHarness h) async {
          h.vm.dispose();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 500));
        }

        List<WidgetPbtAction<_RouteHarness>> routeActions() => [
          WidgetPbtAction<_RouteHarness>(
            name: 'StartFetch',
            guard: (h) => !h.vm.disposed,
            run: (h, _, fuzz) {
              unawaited(
                fuzz
                    .schedule<String>('fetch', () => 'fetched')
                    .then(
                      (value) => h.vm.completeFetch(value),
                      onError: (_) {},
                    ),
              );
            },
          ),
          WidgetPbtAction<_RouteHarness>.sync('PopDetail', (h) {
            h.detailPopped = true;
            h.detailPushed = false;
            h.vm.markExited();
            h.navigatorKey.currentState!.pop();
          }, guard: (h) => h.detailPushed && !h.detailPopped),
        ];

        // Safe VM passes and triggers NoWorkAfterRoutePop without vacuity.
        final safeReport = await widgetPropertyTest<_RouteHarness>(
          setup: (_, _) => setupHarness(ignoreWorkAfterExit: true),
          pump: ([duration]) => tester.pump(duration),
          teardown: teardownHarness,
          actions: routeActions(),
          runs: 15,
          maxSteps: 10,
          seed: 2026,
          requireTriggered: const ['NoWorkAfterRoutePop'],
        );
        expect(safeReport.runsCompleted, 15);
        expect(
          safeReport.coverage['NoWorkAfterRoutePop']?.wasTriggered,
          isTrue,
        );

        // Buggy VM updates state while popped route is still exiting.
        final failure = await _captureThrown<WidgetPropertyFailure>(
          () => widgetPropertyTest<_RouteHarness>(
            setup: (_, _) => setupHarness(ignoreWorkAfterExit: false),
            pump: ([duration]) => tester.pump(duration),
            teardown: teardownHarness,
            actions: routeActions(),
            runs: 25,
            maxSteps: 12,
            seed: 2026,
          ),
        );
        expect(failure.violation.propertyName, 'NoWorkAfterRoutePop');
        expect(failure.minimalSteps, contains('PopDetail'));
      },
    );

    testWidgets('catches and shrinks double modal stack explosion', (
      tester,
    ) async {
      Future<_ModalHarness> setupModal() async {
        final h = _ModalHarness();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: h.navigatorKey,
            navigatorObservers: [h.observer],
            home: TemporalWidgetScope<String, String, String, void, void>(
              host: h.vm,
              navigatorObserver: h.observer,
              disposeHostMonitorOnUnmount: true,
              builder: (context) {
                h.pageContext = context;
                return const Scaffold(body: Text('Home'));
              },
            ),
          ),
        );
        return h;
      }

      Future<void> teardownModal(_ModalHarness h) async {
        h.vm.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 500));
      }

      List<WidgetPbtAction<_ModalHarness>> modalActions({
        required bool guardDoubleModal,
      }) => [
        WidgetPbtAction<_ModalHarness>.sync('OpenModal', (h) {
          if (guardDoubleModal && h.observer.activeModalCount >= 1) return;
          unawaited(
            showDialog<void>(
              context: h.pageContext!,
              builder: (_) => const AlertDialog(title: Text('Alert')),
            ),
          );
        }, guard: (h) => h.pageContext != null),
        WidgetPbtAction<_ModalHarness>.sync(
          'CloseModal',
          (h) => h.navigatorKey.currentState!.pop(),
          guard: (h) => h.observer.activeModalCount > 0,
        ),
      ];

      final safeReport = await widgetPropertyTest<_ModalHarness>(
        setup: (_, _) => setupModal(),
        pump: ([duration]) => tester.pump(duration),
        teardown: teardownModal,
        actions: modalActions(guardDoubleModal: true),
        runs: 15,
        maxSteps: 10,
        seed: 2026,
        requireTriggered: const ['NoDoubleModal'],
      );
      expect(safeReport.runsCompleted, 15);

      final failure = await _captureThrown<WidgetPropertyFailure>(
        () => widgetPropertyTest<_ModalHarness>(
          setup: (_, _) => setupModal(),
          pump: ([duration]) => tester.pump(duration),
          teardown: teardownModal,
          actions: modalActions(guardDoubleModal: false),
          runs: 20,
          maxSteps: 10,
          seed: 2026,
        ),
      );
      expect(failure.violation.propertyName, 'NoDoubleModal');
      expect(
        failure.minimalSteps.where((s) => s == 'OpenModal').length,
        greaterThanOrEqualTo(2),
      );
    });

    testWidgets('catches ghost post-frame callback after widget disposal via '
        'TemporalWidgetScope.schedulePostFrame', (tester) async {
      final safeViolations = await TemporalTestZone.capture(() async {
        final vm = _SimpleUiVM();
        late BuildContext captured;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: TemporalWidgetScope<String, String, String, void, void>(
              host: vm,
              disposeHostMonitorOnUnmount: true,
              builder: (context) {
                captured = context;
                return const Text('Mounted');
              },
            ),
          ),
        );
        var ran = false;
        TemporalWidgetScope.schedulePostFrame(captured, () => ran = true);
        SchedulerBinding.instance.scheduleFrame();
        await tester.pump();
        expect(ran, isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
      });
      expect(safeViolations, isEmpty);

      final ghostViolations = await TemporalTestZone.capture(() async {
        final vm = _SimpleUiVM();
        late BuildContext captured;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: TemporalWidgetScope<String, String, String, void, void>(
              host: vm,
              disposeHostMonitorOnUnmount: true,
              builder: (context) {
                captured = context;
                return const Text('Mounted');
              },
            ),
          ),
        );
        TemporalWidgetScope.schedulePostFrame(captured, () {});
        // Dispose during the frame before post-frame callbacks execute.
        await tester.pumpWidget(const SizedBox.shrink());
      });
      expect(
        ghostViolations,
        containsTemporalViolation(propertyName: 'NoPostFrameAfterDispose'),
      );
    });

    testWidgets(
      'catches build-phase side effects, background timers, and leaked timers',
      (tester) async {
        final buildViolations = await TemporalTestZone.capture(() async {
          final vm = _SimpleUiVM();
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: TemporalWidgetScope<String, String, String, void, void>(
                host: vm,
                disposeHostMonitorOnUnmount: true,
                builder: (_) {
                  vm.emitInBuild();
                  return const Text('BadBuild');
                },
              ),
            ),
          );
          await tester.pumpWidget(const SizedBox.shrink());
        });
        expect(
          buildViolations,
          containsTemporalViolation(propertyName: 'NoBuildPhaseSideEffects'),
        );

        final lifecycleViolations = await TemporalTestZone.capture(() async {
          final vm = _SimpleUiVM(includeBackgroundTimers: true);
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: TemporalWidgetScope<String, String, String, void, void>(
                host: vm,
                disposeHostMonitorOnUnmount: true,
                builder: (_) => const Text('TimerWidget'),
              ),
            ),
          );
          vm.startTimer();
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pumpWidget(const SizedBox.shrink());
          vm.disposeTimers();
        });
        expect(
          lifecycleViolations,
          containsTemporalViolation(propertyName: 'NoBackgroundTimers'),
        );
        expect(
          lifecycleViolations,
          containsTemporalViolation(propertyName: 'NoLeakedTimerOnDispose'),
        );
      },
    );

    testWidgets(
      'widgetPropertyTest throws TemporalVacuityFailure when required property '
      'never triggers',
      (tester) async {
        await _captureThrown<TemporalVacuityFailure>(
          () => widgetPropertyTest<_SimpleUiVM>(
            setup: (_, _) async {
              final vm = _SimpleUiVM();
              await tester.pumpWidget(
                Directionality(
                  textDirection: TextDirection.ltr,
                  child:
                      TemporalWidgetScope<String, String, String, void, void>(
                        host: vm,
                        disposeHostMonitorOnUnmount: true,
                        builder: (_) => const Text('Ok'),
                      ),
                ),
              );
              return vm;
            },
            pump: ([duration]) => tester.pump(duration),
            teardown: (vm) async {
              vm.dispose();
              await tester.pumpWidget(const SizedBox.shrink());
            },
            actions: [WidgetPbtAction<_SimpleUiVM>.sync('Noop', (_) {})],
            runs: 3,
            maxSteps: 3,
            seed: 2026,
            requireTriggered: const ['NonExistentProperty'],
          ),
        );
      },
    );
  });
}
