import 'dart:async';

import 'package:fp_signal/fp_signal.dart';
import 'package:fp_signal/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _AccountHost implements SignalTemporalSpecifiable<int> {
  final MutableSignal<int> _balance = MutableSignal<int>(10);
  Signal<int> get balance => _balance.readOnly;
  set balance(int next) => _balance.value = next;
  void dispose() => _balance.dispose();

  @override
  SignalTemporalSpec<int> get temporalSpec =>
      SignalTemporalSpecs.invariant<int>(
        'nonNegativeBalance',
        holds: (v) => v >= 0,
      );
}

final class _ThrowingAttachSignal implements Signal<int> {
  @override
  int get value => 1;

  @override
  void addListener(SignalListener listener) {
    throw StateError('attach boom');
  }

  @override
  void removeListener(SignalListener listener) {}
}

final class _SignalVmHarness {
  _SignalVmHarness(this.signal, this.observer);

  final MutableSignal<int> signal;
  final SignalTemporalObserver<int> observer;
}

void main() {
  group('V-T-SG-TMP-003 SignalTemporalObserver & TemporalGenerator', () {
    test(
      'observes initial null and null <-> non-null transitions cleanly',
      () async {
        final selected = MutableSignal<int?>(null);
        final observedTransitions = <(int?, int?)>[];
        final spec = SignalTemporalSpecs.all<int?>([
          SignalTemporalSpecs.invariant<int?>(
            'initialNullForbiddenWhenTriggered',
            holds: (v) => v == null || v >= 0,
          ),
          SignalTemporalSpecs.transition<int?>('trackTransitions', (
            prev,
            next,
            _,
          ) {
            observedTransitions.add((prev, next));
            return !(prev == null && next == -1);
          }),
        ]);

        final violations = await TemporalTestZone.capture(() {
          final obs = SignalTemporalObserver.attach<int?>(selected, spec: spec);
          expect(selected.hasListeners, isTrue);
          expect(obs.monitor.trace.single.hasState, isTrue);
          expect(obs.monitor.trace.single.state, isNull);

          selected.value = 5;
          selected.value = null;
          selected.value = -1;

          obs.dispose();
          obs.dispose();
          obs.recordDispose();
          expect(obs.isDisposed, isTrue);
          expect(selected.hasListeners, isFalse);
        });

        expect(observedTransitions, [(null, 5), (5, null), (null, -1)]);
        expect(violations.map((v) => v.propertyName), [
          'initialNullForbiddenWhenTriggered',
          'trackTransitions',
        ]);
      },
    );

    test('evaluates post-commit glitch-free zipped invariants '
        'under SignalBatch.run', () async {
      final a = MutableSignal<int>(1);
      final b = MutableSignal<int>(1);
      final pair = (a, b).zip;
      final spec = SignalTemporalSpecs.invariant<(int, int)>(
        'pairMatches',
        holds: (v) => v.$1 == v.$2,
      );

      final violations = await TemporalTestZone.capture(() {
        final obs = SignalTemporalObserver.attach<(int, int)>(pair, spec: spec);
        SignalBatch.run(() {
          a.value = 2;
          b.value = 3;
          b.value = 2;
        });
        expect(obs.monitor.trace.length, 2);

        SignalBatch.run(() {
          a.value = 10;
          b.value = 20;
        });
        obs.dispose();
        expect(a.hasListeners, isFalse);
        expect(b.hasListeners, isFalse);
      });

      expect(violations, hasLength(1));
      expect(violations.single.propertyName, 'pairMatches');
    });

    test('supports Selective signals, attachHost, liveness quiescence, and '
        'attach failure rollback', () async {
      final host = _AccountHost();
      final attachViolations = await TemporalTestZone.capture(() {
        final obs = SignalTemporalObserver.attachHost<int>(host, host.balance)!;
        host.balance = 5;
        host.balance = -2;
        host.balance = 1;
        host.dispose();
        obs.recordDispose();
        obs.dispose();
      });
      expect(attachViolations.single.propertyName, 'nonNegativeBalance');

      // Liveness + selective inactive branch check.
      final active = MutableSignal<bool>(false);
      final left = MutableSignal<int>(1);
      final right = MutableSignal<int>(2);
      final chosen = active.choose(onTrue: left, onFalse: right);
      final liveSpec = SignalTemporalSpecs.leadsTo<int>(
        'oneLeadsToTwo',
        trigger: (v) => v == 1,
        target: (v) => v == 2,
        withinSteps: 2,
        allowDispose: false,
      );
      final liveViolations = await TemporalTestZone.capture(() {
        final obs = SignalTemporalObserver.attach<int>(chosen, spec: liveSpec);
        expect(right.hasListeners, isTrue);
        expect(left.hasListeners, isFalse);
        active.value = true;
        expect(() => obs.checkQuiescence(), returnsNormally);
        obs.dispose();
      });
      expect(liveViolations, hasLength(1));
      expect(liveViolations.single.propertyName, 'oneLeadsToTwo');

      // Attach failure rollback: zero orphaned monitor/timers remain.
      await TemporalTestZone.capture(() async {
        final specWithTimer = SignalTemporalSpecs.eventually<int>(
          'needsTen',
          (v) => v == 10,
          within: const Duration(milliseconds: 20),
        );
        expect(
          () => SignalTemporalObserver.attach<int>(
            _ThrowingAttachSignal(),
            spec: specWithTimer,
          ),
          throwsStateError,
        );
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(
          TemporalRegistry.monitorOf<int, Never, Never, Never, Never>(
            _ThrowingAttachSignal(),
          ),
          isNull,
        );
      });
    });

    test(
      'integrates with TemporalGenerator stateful PBT & shrinking',
      () async {
        final spec = SignalTemporalSpecs.invariant<int>(
          'boundedBelowFive',
          holds: (v) => v < 5,
        );

        final gen = TemporalGenerator<_SignalVmHarness>(
          name: 'SignalCounterPbt',
          create: (_, _) {
            final s = MutableSignal<int>(0);
            final obs = SignalTemporalObserver.attach<int>(s, spec: spec);
            return _SignalVmHarness(s, obs);
          },
          actions: [
            PbtAction<_SignalVmHarness>(
              name: 'increment',
              run: (vm, _, _) {
                vm.signal.value = vm.signal.value + 1;
              },
            ),
            PbtAction<_SignalVmHarness>(
              name: 'noop',
              run: (vm, _, _) {
                vm.signal.value = vm.signal.value;
              },
            ),
          ],
          dispose: (vm) {
            vm.signal.dispose();
            vm.observer.recordDispose();
            vm.observer.dispose();
          },
          checkQuiescence: true,
          defaultRuns: 30,
          defaultMaxSteps: 8,
        );

        final result = await runTemporalGenerator(gen, seed: 42, shrink: true);
        expect(result.passed, isFalse);
        expect(result.counterexample, isNotNull);
        expect(result.counterexample!.propertyName, 'boundedBelowFive');
        expect(result.counterexample!.steps.length, 5);
      },
    );

    test('invokes onTemporalViolation callback directly outside capture', () {
      final s = MutableSignal<int>(0);
      TemporalViolation? seen;
      final obs = SignalTemporalObserver.attach<int>(
        s,
        spec: SignalTemporalSpecs.invariant<int>(
          'stayZero',
          holds: (v) => v == 0,
        ),
        onTemporalViolation: (v, _) => seen = v,
      );
      s.value = 1;
      expect(seen?.propertyName, 'stayZero');
      obs.dispose();
    });

    test(
      'M4: recordDispose and checkQuiescence route violations and freeze steps',
      () {
        final violations = <String>[];
        final s1 = MutableSignal<int>(1);
        final obs1 = SignalTemporalObserver.attach<int>(
          s1,
          spec: SignalTemporalSpecs.leadsTo<int>(
            'mustFinish',
            trigger: (v) => v == 1,
            target: (v) => v == 2,
            allowDispose: false,
          ),
          onTemporalViolation: (v, _) => violations.add(v.propertyName),
        );
        obs1.recordDispose();
        expect(violations, <String>['mustFinish']);

        // Subsequent updates or duplicate recordDispose calls are ignored.
        s1.value = 3;
        obs1.recordDispose();
        expect(violations, hasLength(1));
        obs1.dispose();
        s1.dispose();

        // checkQuiescence routes through onTemporalViolation too.
        final qViolations = <String>[];
        final s2 = MutableSignal<int>(1);
        final obs2 = SignalTemporalObserver.attach<int>(
          s2,
          spec: SignalTemporalSpecs.leadsTo<int>(
            'mustReachTwo',
            trigger: (v) => v == 1,
            target: (v) => v == 2,
          ),
          onTemporalViolation: (v, _) => qViolations.add(v.propertyName),
        );
        obs2.checkQuiescence();
        expect(qViolations, <String>['mustReachTwo']);
        obs2.dispose();
        s2.dispose();
      },
    );
  });
}
