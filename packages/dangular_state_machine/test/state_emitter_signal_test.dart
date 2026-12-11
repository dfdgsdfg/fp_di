import 'dart:async';

import 'package:dangular_state_machine/view_model.dart';
import 'package:test/test.dart';

final _doubledToken = StateSelector<int?, int>(
  (source) => source.map((v) => (v ?? 0) * 2),
);

final _busyToken = StateSelector<TransitionStatus, bool>(
  (source) => source.map((status) => status.isBusy),
);

final class _OverrideOnInitVm extends CommandViewModel<int, String, int> {
  _OverrideOnInitVm({
    super.initialState,
    super.selectorOverrides,
    this.initOverride,
    this.transitionInitOverride,
  });

  final Signal<int>? initOverride;
  final Signal<bool>? transitionInitOverride;

  @override
  void onInit() {
    if (initOverride != null) {
      overrideSelector(_doubledToken, initOverride!);
    }
    if (transitionInitOverride != null) {
      overrideTransitionSelector(_busyToken, transitionInitOverride!);
    }
  }
}

void main() {
  group('V-T-SM-CORE-006: fp_signal backing, replay stream, StateSelector', () {
    test('lazy replay stream delivers latest committed state once', () async {
      final emitter = StateEmitter<int>(initialState: 10);
      final lateValues = <int>[];
      final sub = emitter.stream.listen(lateValues.add);
      // Synchronous listen does not fire inline; replay runs asynchronously.
      expect(lateValues, isEmpty);
      emitter.emit(20);
      await Future<void>.delayed(Duration.zero);
      expect(lateValues, [10, 20]);

      // Equal consecutive commits still deliver to .stream without dropping.
      emitter.emit(20);
      await Future<void>.delayed(Duration.zero);
      expect(lateValues, [10, 20, 20]);

      await sub.cancel();
      emitter.close();
      expect(await emitter.stream.toList(), isEmpty);
    });

    test('pause and cancel on replay stream behave cleanly', () async {
      final emitter = StateEmitter<int>(initialState: 1);
      final received = <int>[];
      final sub = emitter.stream.listen(received.add)..pause();
      await Future<void>.delayed(Duration.zero);
      expect(received, isEmpty);
      sub.resume();
      await Future<void>.delayed(Duration.zero);
      expect(received, [1]);
      await sub.cancel();

      final cancelledImmediately = <int>[];
      final quick = emitter.stream.listen(cancelledImmediately.add);
      await quick.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(cancelledImmediately, isEmpty);
      emitter.close();
    });

    test(
      'unseeded nullable StateEmitter notifies on first emit(null)',
      () async {
        final emitter = StateEmitter<int?>();
        expect(emitter.hasValue, isFalse);
        expect(emitter.signal.value, isNull);
        var signalCalls = 0;
        emitter.signal.addListener(() => signalCalls++);
        final derived = emitter.selectBy(
          StateSelector<int?, String>(
            (s) => s.map((v) => emitter.hasValue ? 'v=$v' : 'unset'),
          ),
        );
        var derivedCalls = 0;
        derived.addListener(() => derivedCalls++);
        final listened = <int?>[];
        emitter.listen(listened.add);
        expect(derived.value, 'unset');

        emitter.emit(null);
        expect(emitter.hasValue, isTrue);
        expect(emitter.value, isNull);
        expect(listened, [null]);
        expect(signalCalls, 1);
        expect(derivedCalls, 1);
        expect(derived.value, 'v=null');

        // Second null emission skips signal/derived equality, notifies listen.
        emitter.emit(null);
        expect(listened, [null, null]);
        expect(signalCalls, 1);
        expect(derivedCalls, 1);

        emitter.close();
      },
    );

    test('unseeded nullable StateEmitter invalidates detached derived signal '
        'on first emit(null)', () {
      final emitter = StateEmitter<int?>();
      final derived = emitter.selectBy(
        StateSelector<int?, String>(
          (s) => s.map((v) => emitter.hasValue ? 'v=$v' : 'unset'),
        ),
      );
      expect(derived.value, 'unset');

      emitter.emit(null);
      expect(derived.value, 'v=null');

      emitter.close();
    });

    test('unseeded nullable StateEmitter inside SignalBatch.run invalidates '
        'detached derived signal on emit(null)', () {
      final emitter = StateEmitter<int?>();
      final derived = emitter.selectBy(
        StateSelector<int?, String>(
          (s) => s.map((v) => emitter.hasValue ? 'v=$v' : 'unset'),
        ),
      );
      expect(derived.value, 'unset');

      SignalBatch.run(() => emitter.emit(null));
      expect(derived.value, 'v=null');

      emitter.close();
    });

    test(
      'SignalBatch commits emitters in Phase 1a before Phase 2 diamond',
      () async {
        final a = StateEmitter<int>(initialState: 1);
        final b = StateEmitter<int>(initialState: 2);
        var evaluations = 0;
        final sum = (a.signal, b.signal).zip.mapN((x, y) {
          evaluations++;
          return (x ?? 0) + (y ?? 0);
        });
        final observed = <int>[];
        sum.addListener(() => observed.add(sum.value));
        expect(sum.value, 3);
        evaluations = 0;

        SignalBatch.run(() {
          a.emit(10);
          b.emit(20);
          expect(a.value, 10);
          expect(b.value, 20);
          expect(observed, isEmpty);
        });
        expect(observed, [30]);
        expect(evaluations, 1);

        // Rejected async batch discards staged state without leaking to stream.
        final streamed = <int>[];
        final sub = a.stream.listen(streamed.add);
        await Future<void>.delayed(Duration.zero);
        expect(streamed, [10]);
        expect(
          () => SignalBatch.run(() async {
            a.emit(99);
          }),
          throwsArgumentError,
        );
        await Future<void>.delayed(Duration.zero);
        expect(a.value, 10);
        expect(streamed, [10]);
        await sub.cancel();
        a.close();
        b.close();
      },
    );

    test(
      'StateSelector caches per emitter, honors overrides, asserts late',
      () async {
        var builds = 0;
        final token = StateSelector<int?, int>((source) {
          builds++;
          return source.map((v) => (v ?? 0) + 1);
        });

        final plain = StateEmitter<int>(initialState: 5);
        final first = plain.selectBy(token);
        final second = plain.selectBy(token);
        expect(identical(first, second), isTrue);
        expect(builds, 1);
        expect(first.value, 6);

        // Late override after first selectBy(token) read asserts in debug mode.
        expect(
          () => plain.overrideSelector(token, Signals.constant(99)),
          throwsA(isA<AssertionError>()),
        );
        expect(identical(plain.selectBy(token), first), isTrue);

        // Constructor override can still be overridden before first read.
        final vm = _OverrideOnInitVm(
          initialState: 2,
          selectorOverrides: [_doubledToken.overrideWith(Signals.constant(50))],
          initOverride: Signals.constant(77),
          transitionInitOverride: Signals.constant(true),
        )..init();
        expect(vm.state.selectBy(_doubledToken).value, 77);
        expect(vm.transition.selectSeeded(_busyToken).value, isTrue);

        // Transition selector overrides work via constructor as well.
        final ctorTransitionOverrideVm = _OverrideOnInitVm(initialState: 1);
        expect(
          ctorTransitionOverrideVm.transition.selectSeeded(_busyToken).value,
          isFalse,
        );
        await ctorTransitionOverrideVm.dispose();

        // Close clears caches and post-close selectBy does not retain entries.
        plain.close();
        expect(plain.selectBy(token).value, 6);
        await vm.dispose();
      },
    );
  });
}
