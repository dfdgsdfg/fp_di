import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

import '../support/atomic_pbt_actions.dart';

final class _Host {
  _Host(int init, this.monitor)
    : source = MutableSignal<int>(init, debugLabel: 'src') {
    doubled = source.map((int x) => x * 2, debugLabel: 'doubled');
    monitor.onCreate(initialState: snapshot());
  }

  final MutableSignal<int> source;
  late final Signal<int> doubled;
  final TemporalMonitor<
    ({int src, int doubled, bool match}),
    void,
    String,
    void,
    void
  >
  monitor;
  final List<SignalListener> attached = <SignalListener>[];
  SignalTemporalObserver<int>? observer;
  bool readOk = true;
  bool rejectedOk = true;
  bool observerOk = true;
  bool armedFault = false;

  bool get isAttached => attached.isNotEmpty || observer != null;

  ({int src, int doubled, bool match}) snapshot() => (
    src: source.value,
    doubled: doubled.value,
    match: !isAttached || doubled.value == source.value * 2,
  );

  void record(String event) {
    monitor.onStateChange(snapshot(), event: event);
  }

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

void main() {
  test(
    'package:fp_signal/verification.dart SignalPbtActions smoke PBT',
    () async {
      final spec =
          TemporalSpec<
            ({int src, int doubled, bool match}),
            void,
            String,
            void,
            void
          >.invariant('attachedDoubledMatches', holds: (s) => s.state!.match);
      final observerSpec = SignalTemporalSpec<int>.invariant(
        'evenOutput',
        holds: (s) => s.state!.isEven,
      );
      var rejectedCount = 0;

      final gen = TemporalGenerator<_Host>(
        name: 'SignalVerificationBarrelSmoke',
        create: (_, _) => _Host(1, spec.createMonitor(name: 'SignalActions')),
        actions: [
          SignalPbtActions.write<_Host, int>(
            signalOf: (h) => h.source,
            valueOf: (_, ctx) => 1 + ctx.rng.nextInt(10),
            onAfter: (h, _) => h.record('write'),
          ),
          SignalPbtActions.attach<_Host>(
            signalOf: (h) => h.doubled,
            onAttached: (h, l) => h.attached.add(l),
            onAfter: (h) => h.record('attach'),
          ),
          SignalPbtActions.detach<_Host>(
            signalOf: (h) => h.doubled,
            guard: (h) => h.attached.isNotEmpty,
            takeListener: (h, _) => h.attached.removeLast(),
            onAfter: (h) => h.record('detach'),
          ),
          SignalPbtActions.removeUnregistered<_Host>(
            signalOf: (h) => h.doubled,
            onAfter: (h) => h.record('remove_unreg'),
          ),
          SignalPbtActions.read<_Host, int>(
            signalOf: (h) => h.doubled,
            onRead: (h, a, b) {
              if (a != b || a != h.source.value * 2) h.readOk = false;
            },
            onAfter: (h) => h.record('read'),
          ),
          SignalPbtActions.runBatch<_Host>(
            body: (h, ctx) {
              final v = 1 + ctx.rng.nextInt(10);
              h.source.value = v;
              if (h.armedFault) {
                h.armedFault = false;
              }
            },
            onAfter: (h) => h.record('batch'),
          ),
          SignalPbtActions.runAsyncRejectBatch<_Host>(
            body: (h, ctx) => h.source.value = 1 + ctx.rng.nextInt(10),
            onRejected: (_, _) => rejectedCount++,
            onAfter: (h) => h.record('async_reject'),
          ),
          SignalPbtActions.toggleObserver<_Host, int>(
            signalOf: (h) => h.doubled,
            specOf: (_) => observerSpec,
            observerOf: (h) => h.observer,
            setObserver: (h, next) => h.observer = next,
            onTemporalViolation: (_, _) {},
            onAfter: (h) => h.record('toggle_observer'),
          ),
          SignalPbtActions.armToggle<_Host, bool>(
            name: 'arm_flag',
            modeOf: (h, _) => !h.armedFault,
            apply: (h, m) => h.armedFault = m,
            onAfter: (h, _) => h.record('arm_flag'),
          ),
          SignalPbtActions.dispose<_Host>(
            signalOf: (h) => h.source,
            allowRepeat: true,
            onAfter: (h) => h.record('dispose'),
          ),
        ],
        dispose: (h) {
          expect(h.readOk, isTrue);
          expect(h.rejectedOk, isTrue);
          expect(h.observerOk, isTrue);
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
}
