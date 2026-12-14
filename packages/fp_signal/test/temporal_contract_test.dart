import 'package:fp_signal/temporal.dart';
import 'package:temporal_prop_core/runtime.dart';
import 'package:test/test.dart';

final class _CounterContract implements SignalTemporalSpecifiable<int> {
  @override
  SignalTemporalSpec<int> get temporalSpec =>
      SignalTemporalSpecs.invariant<int>('nonNegative', holds: (v) => v >= 0);
}

final class _HostState {
  const _HostState({required this.selectedId, required this.label});

  final int? selectedId;
  final String label;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _HostState &&
          other.selectedId == selectedId &&
          other.label == label;

  @override
  int get hashCode => Object.hash(selectedId, label);
}

TemporalSnapshot<_HostState, String, String, String, String> _hostSnap(
  int stepIndex,
  _HostState state, {
  _HostState? prevState,
  TemporalStepKind kind = TemporalStepKind.stateChange,
}) => TemporalSnapshot<_HostState, String, String, String, String>(
  stepIndex: stepIndex,
  kind: kind,
  prevState: prevState,
  hasPrevState: prevState != null,
  state: state,
  hasState: true,
);

void main() {
  group('V-T-SG-TMP-001 SignalTemporalSpecs & lifting contracts', () {
    test('empty, all, invariant, never, transition, always, leadsTo, '
        'eventually compose algebraically', () {
      final baseSpec = SignalTemporalSpecs.all<int>([
        SignalTemporalSpecs.empty<int>(),
        SignalTemporalSpecs.invariant<int>(
          'positiveWhenNonZero',
          when: (v) => v != 0,
          holds: (v) => v > 0,
        ),
        SignalTemporalSpecs.never<int>('neverSentinel', (v) => v == 999),
        SignalTemporalSpecs.transition<int>(
          'boundedStep',
          (prev, next, _) => (next - prev).abs() <= 10,
        ),
        SignalTemporalSpecs.always<int>(
          'settledImpliesOnceZero',
          (t) => t
              .prop((s) => s.hasState && s.state == 5)
              .implies(t.once((s) => s.hasState && s.state == 0)),
        ),
        SignalTemporalSpecs.leadsTo<int>(
          'startLeadsToDone',
          trigger: (v) => v == 0,
          target: (v) => v == 5,
          withinSteps: 3,
        ),
        SignalTemporalSpecs.eventually<int>(
          'reachesFive',
          (v) => v == 5,
          withinSteps: 4,
        ),
      ], debugLabel: 'counterSpec');

      final edited = baseSpec
          .without({'neverSentinel'})
          .where((p) => p.name != 'reachesFive')
          .overriddenBy(
            SignalTemporalSpecs.invariant<int>(
              'positiveWhenNonZero',
              holds: (v) => v >= 0,
            ),
          );

      expect(edited.propertyNames, {
        'positiveWhenNonZero',
        'boundedStep',
        'settledImpliesOnceZero',
        'startLeadsToDone',
      });
      expect(_CounterContract().temporalSpec.propertyNames, {'nonNegative'});
    });

    test('nullable Signal<int?> specs guard via hasState and liftTo projects '
        'nullable host fields without Never contravariance errors', () async {
      final observed = <(int?, int?)>[];
      final nullableSpec = SignalTemporalSpecs.all<int?>([
        SignalTemporalSpecs.invariant<int?>(
          'nullOrPositive',
          holds: (v) => v == null || v > 0,
        ),
        SignalTemporalSpecs.never<int?>('neverMinusOne', (v) => v == -1),
        SignalTemporalSpecs.transition<int?>('nullCannotJumpToTen', (
          prev,
          next,
          _,
        ) {
          observed.add((prev, next));
          return !(prev == null && next == 10);
        }),
      ]);

      final directProject = nullableSpec.projectState<({int? id, bool flag})>(
        (s) => s.id,
      );
      expect(directProject.propertyNames, {
        'nullOrPositive',
        'neverMinusOne',
        'nullCannotJumpToTen',
      });

      final hostSpec = nullableSpec
          .liftTo<_HostState, String, String, String, String>(
            (h) => h.selectedId,
            debugLabel: 'liftedHost',
          );
      expect(hostSpec.debugLabel, 'liftedHost');
      expect(hostSpec.propertyNames, {
        'nullOrPositive',
        'neverMinusOne',
        'nullCannotJumpToTen',
      });

      final violations = await TemporalTestZone.capture(() {
        final monitor = hostSpec.createMonitor(name: 'LiftedHost')
          ..onCreate(
            initialState: const _HostState(selectedId: null, label: 'a'),
          )
          // Unrelated field change: stutter suppressed on selectedId == null.
          ..onStateChange(const _HostState(selectedId: null, label: 'b'))
          // Nullable child null -> 10 transition fires & violates.
          ..onStateChange(const _HostState(selectedId: 10, label: 'b'));
        monitor.disposeMonitor();
      });

      expect(observed, [(null, 10)]);
      expect(violations.single.propertyName, 'nullCannotJumpToTen');
      expect(
        _hostSnap(0, const _HostState(selectedId: 1, label: 'x')).hasState,
        isTrue,
      );
    });
  });
}
