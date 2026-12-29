import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

import '../support/atomic_pbt_actions.dart';
import '../support/listenable_widget_pbt_actions.dart';

final class _ForcedNotifier extends BatchValueNotifier<int> {
  _ForcedNotifier(super.value, {super.debugLabel});

  int forcedBumps = 0;

  void ping() {
    if (isDisposed) return;
    forcedBumps++;
    notifyListeners();
  }
}

final class _ListenableHarness {
  _ListenableHarness(int init, this.monitor)
    : source = _ForcedNotifier(init, debugLabel: 'src') {
    doubled = source.map(
      (int x) => x * 2 + source.forcedBumps,
      debugLabel: 'doubled',
    );
    monitor.onCreate(initialState: snapshot());
  }

  final _ForcedNotifier source;
  late final SignalValueListenable<int> doubled;
  final TemporalMonitor<
    ({int expected, int doubled, bool match}),
    void,
    String,
    void,
    void
  >
  monitor;
  final List<VoidCallback> attached = <VoidCallback>[];
  ListenableTemporalObserver<int>? observer;
  bool readOk = true;

  bool get isAttached => attached.isNotEmpty || observer != null;

  ({int expected, int doubled, bool match}) snapshot() {
    final exp = source.value * 2 + source.forcedBumps;
    final actual = doubled.value;
    return (
      expected: exp,
      doubled: actual,
      match: !isAttached || actual == exp,
    );
  }

  void record(String event) => monitor.onStateChange(snapshot(), event: event);

  void dispose() {
    observer?.dispose();
    observer = null;
    for (final l in attached) {
      doubled.removeListener(l);
    }
    attached.clear();
    source.dispose();
    monitor.onDispose();
    monitor.disposeMonitor();
  }
}

final class _WidgetHarness {
  _WidgetHarness(this.tester)
    : source = BatchValueNotifier<int>(1, debugLabel: 'widgetSrc');

  final WidgetTester tester;
  final BatchValueNotifier<int> source;
  bool mounted = false;
  int? rendered;

  Future<void> syncTree() => tester.pumpWidget(
    mounted
        ? Directionality(
            textDirection: TextDirection.ltr,
            child: ValueListenableSelector<int, int>(
              valueListenable: source,
              selector: (int v) => v * 10,
              builder: (_, int selected, _) {
                rendered = selected;
                return Text('$selected');
              },
            ),
          )
        : const SizedBox.shrink(),
  );

  Future<void> teardown() async {
    if (mounted) {
      mounted = false;
      await syncTree();
    }
    source.dispose();
  }
}

void main() {
  test(
    'package:fp_listenable/verification.dart ListenablePbtActions smoke PBT',
    () async {
      final spec =
          TemporalSpec<
            ({int expected, int doubled, bool match}),
            void,
            String,
            void,
            void
          >.invariant('attachedMatches', holds: (s) => s.state!.match);
      final observerSpec = SignalTemporalSpec<int>.invariant(
        'nonNegative',
        holds: (s) => s.state! >= 0,
      );
      var rejectedCount = 0;

      final gen = TemporalGenerator<_ListenableHarness>(
        name: 'ListenableVerificationBarrelSmoke',
        create: (_, _) => _ListenableHarness(
          1,
          spec.createMonitor(name: 'ListenableActions'),
        ),
        actions: [
          ListenablePbtActions.write<_ListenableHarness, int>(
            notifierOf: (h) => h.source,
            valueOf: (_, ctx) => 1 + ctx.rng.nextInt(10),
            onAfter: (h, _) => h.record('write'),
          ),
          ListenablePbtActions.forceNotify<_ListenableHarness, _ForcedNotifier>(
            targetOf: (h) => h.source,
            guard: (h) => !h.source.isDisposed,
            forceNotify: (n) => n.ping(),
            onAfter: (h) => h.record('force_notify'),
          ),
          ListenablePbtActions.attach<_ListenableHarness>(
            listenableOf: (h) => h.doubled,
            onAttached: (h, l) => h.attached.add(l),
            onAfter: (h) => h.record('attach'),
          ),
          ListenablePbtActions.detach<_ListenableHarness>(
            listenableOf: (h) => h.doubled,
            guard: (h) => h.attached.isNotEmpty,
            takeListener: (h, _) => h.attached.removeLast(),
            onAfter: (h) => h.record('detach'),
          ),
          ListenablePbtActions.removeUnregistered<_ListenableHarness>(
            listenableOf: (h) => h.doubled,
            onAfter: (h) => h.record('remove_unreg'),
          ),
          ListenablePbtActions.read<_ListenableHarness, int>(
            listenableOf: (h) => h.doubled,
            onRead: (h, a, b) {
              final exp = h.source.value * 2 + h.source.forcedBumps;
              if (a != b || a != exp) h.readOk = false;
            },
            onAfter: (h) => h.record('read'),
          ),
          ListenablePbtActions.runBatch<_ListenableHarness>(
            body: (h, ctx) {
              if (!h.source.isDisposed) {
                h.source.value = 1 + ctx.rng.nextInt(10);
              }
            },
            onAfter: (h) => h.record('batch'),
          ),
          ListenablePbtActions.runAsyncRejectBatch<_ListenableHarness>(
            body: (h, ctx) {
              if (!h.source.isDisposed) {
                h.source.value = 1 + ctx.rng.nextInt(10);
              }
            },
            onRejected: (_, _) => rejectedCount++,
            onAfter: (h) => h.record('async_reject'),
          ),
          ListenablePbtActions.toggleObserver<_ListenableHarness, int>(
            listenableOf: (h) => h.doubled,
            specOf: (_) => observerSpec,
            observerOf: (h) => h.observer,
            setObserver: (h, next) => h.observer = next,
            onTemporalViolation: (_, _) {},
            onAfter: (h) => h.record('toggle_observer'),
          ),
          ListenablePbtActions.dispose<_ListenableHarness>(
            notifierOf: (h) => h.source,
            allowRepeat: true,
            onAfter: (h) => h.record('dispose'),
          ),
        ],
        dispose: (h) {
          expect(h.readOk, isTrue);
          h.dispose();
        },
      );

      final result = await runTemporalGenerator(
        gen,
        runs: 25,
        maxSteps: 20,
        seed: 20261229,
        throwOnFailure: true,
      );
      expect(result.passed, isTrue);
      final report = result.report!;
      expect(report.vacuousProperties, isEmpty);
      for (final stat in report.actionStats.values) {
        expect(stat.executed, greaterThan(0));
      }
      expect(rejectedCount, greaterThan(0));
    },
  );

  testWidgets('ListenableWidgetPbtActions + runWidgetPropertyTest verifies '
      'ValueListenableSelector lifecycle and batches', (tester) async {
    final actions = <WidgetPbtAction<_WidgetHarness>>[
      ListenableWidgetPbtActions.pumpWidget<_WidgetHarness>(
        name: 'mount_selector',
        weight: 2,
        guard: (h) => !h.mounted,
        pumpWidget: (h, _) async {
          h.mounted = true;
          await h.syncTree();
        },
        onAfter: (h) => expect(h.rendered, h.source.value * 10),
      ),
      ListenableWidgetPbtActions.fromPbtAction<_WidgetHarness>(
        ListenablePbtActions.write<_WidgetHarness, int>(
          name: 'write_lifted',
          weight: 2,
          notifierOf: (h) => h.source,
          valueOf: (_, ctx) => 1 + ctx.rng.nextInt(10),
        ),
      ),
      ListenableWidgetPbtActions.writeAndPump<_WidgetHarness, int>(
        notifierOf: (h) => h.source,
        valueOf: (_, ctx) => 1 + ctx.rng.nextInt(10),
        pump: (h) => h.tester.pump(),
        onAfter: (h, next) {
          if (h.mounted) expect(h.rendered, next * 10);
        },
      ),
      ListenableWidgetPbtActions.runBatchAndPump<_WidgetHarness>(
        body: (h, ctx) => h.source.value = 1 + ctx.rng.nextInt(10),
        pump: (h) => h.tester.pump(),
        onAfter: (h) {
          if (h.mounted) expect(h.rendered, h.source.value * 10);
        },
      ),
      ListenableWidgetPbtActions.pump<_WidgetHarness>(
        guard: (h) => h.mounted,
        pump: (h, d) => h.tester.pump(d),
      ),
      ListenableWidgetPbtActions.pumpAndSettle<_WidgetHarness>(
        guard: (h) => h.mounted,
        pumpAndSettle: (h, _) => h.tester.pumpAndSettle(),
      ),
      ListenableWidgetPbtActions.pumpWidget<_WidgetHarness>(
        name: 'unmount_selector',
        weight: 1,
        guard: (h) => h.mounted,
        pumpWidget: (h, _) async {
          h.mounted = false;
          h.rendered = null;
          await h.syncTree();
        },
        onAfter: (h) => expect(h.source.hasListeners, isFalse),
      ),
    ];

    final result = await runWidgetPropertyTest<_WidgetHarness>(
      name: 'ListenableWidgetPbtActionsSuite',
      setup: (_, _) async => _WidgetHarness(tester),
      pump: ([duration]) => tester.pump(duration),
      teardown: (h) => h.teardown(),
      actions: actions,
      runs: 10,
      maxSteps: 14,
      seed: 20261229,
      throwOnFailure: true,
    );
    expect(result.passed, isTrue);
    for (final stat in result.report!.actionStats.values) {
      expect(stat.executed, greaterThan(0));
    }
  });
}
