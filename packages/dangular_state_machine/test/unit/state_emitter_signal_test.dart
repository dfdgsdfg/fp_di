import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:test/test.dart';

final _doubledToken = StateSelector<int?, int>(
  (source) => source.map((v) => (v ?? 0) * 2),
);

final class _OverrideOnInitMachine extends CommandStateMachine<int, int> {
  _OverrideOnInitMachine({
    super.initialState,
    super.selectorOverrides,
    this.initOverride,
  });

  final Signal<int>? initOverride;

  @override
  void onInit() {
    if (initOverride != null) {
      overrideSelector(_doubledToken, initOverride!);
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
        final machine = _OverrideOnInitMachine(
          initialState: 2,
          selectorOverrides: [_doubledToken.overrideWith(Signals.constant(50))],
          initOverride: Signals.constant(77),
        );
        await machine.init();
        expect(machine.state.selectBy(_doubledToken).value, 77);

        // Close clears caches and post-close selectBy does not retain entries.
        plain.close();
        expect(plain.selectBy(token).value, 6);
        await machine.dispose();
      },
    );

    test(
      'back-to-back updates dispatched during listener flush keep both fields '
      '(SM-H3)',
      () async {
        final machine = _PairMachine();
        await machine.init();
        var triggered = false;
        machine.state.listen((state) {
          if (!triggered && state == (1, 0)) {
            triggered = true;
            machine.add('setA2');
            machine.add('setB1');
          }
        });
        await machine.addCompletable('setA1');
        expect(machine.state.value, (2, 1));
        await machine.dispose();
      },
    );

    test('throwing state.listen is isolated to Zone without suppressing signal '
        'notifications or failing emitter (SM-M3, F-14)', () async {
      final zoneErrors = <Object>[];
      final signalValues = <int?>[];
      final listenerValues = <int>[];
      final emitter = StateEmitter<int>(initialState: 0);
      emitter.signal.addListener(() => signalValues.add(emitter.signal.value));
      emitter.listen((_) => throw StateError('listener-boom'));
      emitter.listen(listenerValues.add);

      runZonedGuarded(() => emitter.emit(5), (error, _) {
        zoneErrors.add(error);
      });
      expect(zoneErrors.whereType<StateError>(), hasLength(1));
      expect(signalValues, [5]);
      expect(listenerValues, [5]);
      emitter.close();

      // Unobserved emitter clears pending emit flag and still updates value.
      final unobserved = StateEmitter<int>(initialState: 0);
      unobserved.emit(10);
      final late = <int>[];
      unobserved.listen(late.add);
      expect(late, isEmpty);
      expect(unobserved.value, 10);
      unobserved.close();
    });
  });
}

final class _PairCommand extends Command<(int, int), String> {
  @override
  Type get eventType => String;
  @override
  void execute(CommandContext<(int, int), String> context) {
    final current = context.currentState;
    switch (context.event) {
      case 'setA1':
        context.emit((1, current.$2));
      case 'setA2':
        context.emit((2, current.$2));
      case 'setB1':
        context.emit((current.$1, 1));
    }
  }
}

final class _PairMachine extends CommandStateMachine<(int, int), String> {
  _PairMachine() : super(initialState: (0, 0)) {
    on(_PairCommand());
  }
}
