import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

import '../example/controller_leak_detection.dart';

final class _SearchFieldHarness {
  final ValueNotifier<({int version, bool unmounted})> state =
      ValueNotifier<({int version, bool unmounted})>((
        version: 0,
        unmounted: false,
      ));
  final bool fixLeak;

  _SearchFieldHarness({required this.fixLeak});

  void updateQuery() {
    final cur = state.value;
    state.value = (version: cur.version + 1, unmounted: cur.unmounted);
  }

  void dispose() {
    state.value = (version: state.value.version, unmounted: true);
  }

  void release() => state.dispose();
}

final class _AsyncLoaderHarness {
  VoidCallback? pendingComplete;
  bool unmounted = false;
}

void main() {
  group('FlutterMemoryAllocations controller leak tracking', () {
    testWidgets(
      'V-T-RT-FL-003 widgetPropertyTest catches and shrinks didUpdateWidget '
      'TextEditingController overwrite leak',
      (tester) async {
        Future<_SearchFieldHarness> setupSearch({required bool fixLeak}) async {
          final h = _SearchFieldHarness(fixLeak: fixLeak);
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ValueListenableBuilder<({int version, bool unmounted})>(
                  valueListenable: h.state,
                  builder: (_, val, _) => val.unmounted
                      ? const SizedBox.shrink()
                      : LeakyQuerySearchField(
                          queryKey: 'q${val.version}',
                          fixLeak: h.fixLeak,
                        ),
                ),
              ),
            ),
          );
          return h;
        }

        Future<void> teardownSearch(_SearchFieldHarness h) async {
          h.release();
          await tester.pumpWidget(const SizedBox.shrink());
        }

        Future<WidgetPropertyTestReport> runSearch({required bool fixLeak}) =>
            widgetPropertyTest<_SearchFieldHarness>(
              setup: (_, _) => setupSearch(fixLeak: fixLeak),
              pump: ([d]) => tester.pump(d),
              teardown: teardownSearch,
              trackDisposedObjects: true,
              actions: [
                WidgetPbtAction.sync(
                  'UpdateQuery',
                  (h) => h.updateQuery(),
                  guard: (h) => !h.state.value.unmounted,
                ),
              ],
              runs: 5,
              maxSteps: 6,
              seed: 2026,
            );

        // Disposing the previous controller in didUpdateWidget passes cleanly
        // even on a cold WidgetsBinding before any subsequent MaterialApp test.
        final report = await runSearch(fixLeak: true);
        expect(report.coverage['NoLeakedDisposables']?.violations, 0);
        expect(report.coverage['NoLeakedDisposables']?.wasTriggered, isTrue);

        // Buggy controller replacement is caught and shrunk to a minimal trace
        // containing UpdateQuery.
        late WidgetPropertyFailure caught;
        await expectLater(() async {
          try {
            await runSearch(fixLeak: false);
          } on WidgetPropertyFailure catch (e) {
            caught = e;
            rethrow;
          }
        }, throwsA(isA<WidgetPropertyFailure>()));
        expect(caught.violation.propertyName, 'NoLeakedDisposables');
        expect(caught.violation.reason, contains('TextEditingController'));
        expect(caught.minimalSteps, contains('UpdateQuery'));
        expect(caught.minimalSteps.length, lessThanOrEqualTo(2));
      },
    );

    testWidgets(
      'catches and shrinks async create-after-dispose ValueNotifier leak',
      (tester) async {
        Future<WidgetPropertyTestReport> runLoader({required bool fixLeak}) =>
            widgetPropertyTest<_AsyncLoaderHarness>(
              setup: (_, fuzz) async {
                final h = _AsyncLoaderHarness();
                await tester.pumpWidget(
                  MaterialApp(
                    home: Scaffold(
                      body: AsyncNotifierLoader(
                        fixLeak: fixLeak,
                        onBindComplete: (complete) {
                          fuzz.schedule('load', complete);
                        },
                      ),
                    ),
                  ),
                );
                return h;
              },
              pump: ([d]) => tester.pump(d),
              teardown: (_) => tester.pumpWidget(const SizedBox.shrink()),
              trackDisposedObjects: true,
              actions: [
                WidgetPbtAction<_AsyncLoaderHarness>(
                  name: 'UnmountLoader',
                  run: (h, _, _) async {
                    h.unmounted = true;
                    await tester.pumpWidget(const SizedBox.shrink());
                  },
                  guard: (h) => !h.unmounted,
                ),
              ],
              runs: 6,
              maxSteps: 4,
              seed: 77,
            );

        late WidgetPropertyFailure caught;
        await expectLater(() async {
          try {
            await runLoader(fixLeak: false);
          } on WidgetPropertyFailure catch (e) {
            caught = e;
            rethrow;
          }
        }, throwsA(isA<WidgetPropertyFailure>()));
        expect(caught.violation.propertyName, 'NoLeakedDisposables');
        expect(caught.violation.reason, contains('ValueNotifier<String>'));

        final report = await runLoader(fixLeak: true);
        expect(report.coverage['NoLeakedDisposables']?.violations, 0);
      },
    );

    test(
      'TemporalAllocationTracker.track records step metadata and detaches',
      () async {
        late ValueNotifier<int> leaked;
        final leaks = await TemporalAllocationTracker.track((tracker) async {
          final clean = ValueNotifier<int>(1);
          clean.dispose();

          tracker.markStep(2, 'ReplaceController');
          leaked = ValueNotifier<int>(2);
          expect(tracker.createdCount, 2);
          expect(tracker.disposedCount, 1);
          expect(tracker.activeCount, 1);
        });

        expect(leaks, hasLength(1));
        expect(leaks.single.className, 'ChangeNotifier');
        expect(leaks.single.runtimeTypeName, 'ValueNotifier<int>');
        expect(leaks.single.createdStep, 2);
        expect(leaks.single.createdAction, 'ReplaceController');
        leaked.dispose();

        // Stopped tracker retains no listeners across subsequent allocations.
        final cleanCheck = await TemporalAllocationTracker.track((_) async {
          final n = ValueNotifier<int>(9)..dispose();
          expect(n.value, 9);
        }, filter: (e) => e.object is ChangeNotifier);
        expect(cleanCheck, isEmpty);
      },
    );
  });
}
