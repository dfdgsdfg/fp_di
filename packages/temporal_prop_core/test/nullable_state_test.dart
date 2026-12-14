import 'package:temporal_prop_core/temporal_prop_core.dart';
import 'package:test/test.dart';

typedef _ParentSnap =
    TemporalSnapshot<
      ({int? selectedId, int unrelated}),
      String,
      String,
      Never,
      Never
    >;

void main() {
  group('Nullable state & transition tracking', () {
    test(
      'onCreate with hasInitialState: true evaluates initial null invariant',
      () async {
        final spec = TemporalSpec<int?, Never, Never, Never, Never>.invariant(
          'mustBeNonNullAtInit',
          holds: (s) => !s.hasState || s.state != null,
        );

        final violations = await TemporalTestZone.capture(() {
          final monitor = spec.createMonitor(name: 'NullableInit')
            ..onCreate(initialState: null, hasInitialState: true);
          expect(monitor.trace.single.hasState, isTrue);
          expect(monitor.trace.single.state, isNull);
          monitor.disposeMonitor();
        });

        expect(violations, hasLength(1));
        expect(violations.single.propertyName, 'mustBeNonNullAtInit');
      },
    );

    test(
      'evaluate null -> non-null -> null transitions via hasPrevState',
      () async {
        final observed = <(int?, int?)>[];
        final spec = TemporalSpec<int?, Never, Never, Never, Never>.transition(
          'nullableStep',
          (prev, next, _) {
            observed.add((prev, next));
            return !(prev == null && next == 99);
          },
        );

        final violations = await TemporalTestZone.capture(() {
          final monitor = spec.createMonitor(name: 'NullableTrans')
            ..onCreate(initialState: null, hasInitialState: true)
            ..onStateChange(1)
            ..onStateChange(null)
            ..onStateChange(99);
          monitor.disposeMonitor();
        });

        expect(observed, [(null, 1), (1, null), (null, 99)]);
        expect(violations, hasLength(1));
        expect(violations.single.propertyName, 'nullableStep');
        expect(violations.single.stepIndex, 3);
      },
    );

    test('mapChannels lifts nullable child field from non-null parent and '
        'suppresses stutter', () {
      final prevParent = (selectedId: null, unrelated: 1);
      final nextParent = (selectedId: 42, unrelated: 1);
      final stutterNext = (selectedId: null, unrelated: 2);

      final transitionSnap =
          TemporalSnapshot<
            ({int? selectedId, int unrelated}),
            String,
            String,
            Never,
            Never
          >(
            stepIndex: 1,
            kind: TemporalStepKind.stateChange,
            prevState: prevParent,
            hasPrevState: true,
            state: nextParent,
            hasState: true,
          );

      final mapped = transitionSnap
          .mapChannels<int?, String, String, Never, Never>(
            state: (s) => s.selectedId,
          );
      expect(mapped.prevState, isNull);
      expect(mapped.state, 42);
      expect(mapped.hasPrevState, isTrue);
      expect(mapped.hasState, isTrue);
      expect(mapped.isStateTransition, isTrue);

      final stutterSnap = _ParentSnap(
        stepIndex: 2,
        kind: TemporalStepKind.stateChange,
        prevState: prevParent,
        hasPrevState: true,
        state: stutterNext,
        hasState: true,
      );
      final mappedStutter = stutterSnap
          .mapChannels<int?, String, String, Never, Never>(
            state: (s) => s.selectedId,
          );
      expect(mappedStutter.hasState, isTrue);
      expect(mappedStutter.hasPrevState, isFalse);
      expect(mappedStutter.isStateTransition, isFalse);

      // Non-null S2 preserves null-filtering compatibility.
      final nonNullMapped = transitionSnap
          .mapChannels<int, String, String, Never, Never>(
            state: (s) => s.selectedId,
          );
      expect(nonNullMapped.hasPrevState, isFalse);
      expect(nonNullMapped.hasState, isTrue);
      expect(nonNullMapped.isStateTransition, isFalse);

      // Unset nullable state maps cleanly via total projection.
      final nullToZeroSnap =
          TemporalSnapshot<int?, String, String, Never, Never>(
            stepIndex: 0,
            kind: TemporalStepKind.create,
            state: null,
            hasState: true,
          );
      final coalesced = nullToZeroSnap
          .mapChannels<int, String, String, Never, Never>(state: (x) => x ?? 0);
      expect(coalesced.hasState, isTrue);
      expect(coalesced.state, 0);
    });

    test(
      'TemporalHostMixin.initTemporalMonitor forwards hasInitialState',
      () async {
        final spec = TemporalSpec<int?, Never, Never, Never, Never>.all([
          TemporalSpec<int?, Never, Never, Never, Never>.invariant(
            'nonNullInit',
            holds: (s) => !s.hasState || s.state != null,
          ),
          TemporalSpec<int?, Never, Never, Never, Never>.transition(
            'forbidNullToTen',
            (prev, next, _) => !(prev == null && next == 10),
          ),
        ]);

        final violations = await TemporalTestZone.capture(() {
          final host = _NullableMixinHost(spec);
          host.setValue(10);
          host.dispose();
        });

        expect(violations.map((v) => v.propertyName).toList(), [
          'nonNullInit',
          'forbidNullToTen',
        ]);
      },
    );

    test(
      'TemporalRegistry.attachSpec forwards hasInitialState for null state',
      () async {
        final host = Object();
        final spec = TemporalSpec<int?, Never, Never, Never, Never>.invariant(
          'mustBeSetAtInit',
          holds: (s) => !s.hasState || s.state != null,
        );

        final violations = await TemporalTestZone.capture(() {
          TemporalRegistry.attachSpec<int?, Never, Never, Never, Never>(
            host,
            spec: () => spec,
            initialState: null,
            hasInitialState: true,
          );
          final monitor =
              TemporalRegistry.monitorOf<int?, Never, Never, Never, Never>(
                host,
              );
          expect(monitor, isNotNull);
          expect(monitor!.trace.single.hasState, isTrue);
          expect(monitor.trace.single.state, isNull);
          TemporalRegistry.detach(host);
        });

        expect(violations, hasLength(1));
        expect(violations.single.propertyName, 'mustBeSetAtInit');
      },
    );

    test('onCreate throws ArgumentError when hasInitialState is true with null '
        'on non-nullable S', () {
      final monitor = TemporalSpec<int, Never, Never, Never, Never>.invariant(
        'positive',
        holds: (s) => !s.hasState || s.state! > 0,
      ).createMonitor(name: 'NonNullGuard');

      expect(
        () => monitor.onCreate(initialState: null, hasInitialState: true),
        throwsArgumentError,
      );
    });
  });
}

final class _NullableMixinHost
    with TemporalHostMixin<int?, Never, Never, Never, Never> {
  _NullableMixinHost(this._spec) {
    initTemporalMonitor(initialState: null, hasInitialState: true);
  }

  final TemporalSpec<int?, Never, Never, Never, Never> _spec;

  @override
  TemporalSpec<int?, Never, Never, Never, Never> get temporalSpec => _spec;

  void setValue(int? next) => recordTemporal((m) => m.onStateChange(next));

  void dispose() => disposeTemporalMonitor();
}
