import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:dangular_view_model/testing.dart';
import 'package:flutter_test/flutter_test.dart';

final class _BumpCmd extends ViewCommand<int, String, String> {
  @override
  Type get eventType => String;

  @override
  void execute(ViewCommandContext<int, String, String> context) {
    if (context.event == 'fail') {
      context.emitTransition(TransitionStatus.failure);
      throw StateError('vm-failure');
    }
    if (context.event == 'neg') {
      context.emit(-1);
      return;
    }
    context.emitTransition(TransitionStatus.busy);
    context.emit(context.currentState + 1);
    context.emitNotification('count:${context.currentState}');
    context.emitTransition(TransitionStatus.idle);
  }
}

final class _SpecVm extends CommandViewModel<int, String, String>
    with ExternalChannelMixin<int, bool, int, String>
    implements ViewModelTemporalSpecifiable<int, String, String, int, bool> {
  _SpecVm() : super(initialState: 0) {
    on(_BumpCmd());
  }

  @override
  TemporalSpec<int, String, String, int, bool> get temporalSpec =>
      TemporalSpec<int, String, String, int, bool>.all([
        TemporalSpec<int, String, String, int, bool>.invariant(
          'non-negative',
          holds: (s) => !s.hasState || s.state! >= 0,
        ),
        TemporalSpec<int, String, String, int, bool>.leadsTo(
          'ext-reply',
          trigger: (s) => s.externalEvent != null,
          target: (s) => s.externalNotification == true,
          allowDispose: true,
        ),
      ]);

  @override
  void handleExternalEvent(int event) {
    emitExternalNotification(event > 0);
  }
}

final _doubledSelector = StateSelector<int?, int>(
  (s) => s.map((v) => (v ?? 0) * 2),
);

void main() {
  setUp(() => TemporalRegistry.enabled = true);
  tearDown(() => TemporalRegistry.enabled = false);

  test(
    'V-T-SM-TMP-007: ViewModelTemporalObserver attachHost records 6+2 channels '
    'and isolates TemporalViolation',
    () async {
      final violations = await TemporalTestZone.capture(() async {
        final vm = _SpecVm();
        final observer =
            ViewModelTemporalObserver.attachHost<
              int,
              String,
              String,
              int,
              bool
            >(vm, registerInRegistry: true)!;
        await vm.init();
        await vm.addCompletable('inc');
        vm.onExternalEvent(5);
        await vm.addCompletable('neg');
        await vm.addCompletable('fail');
        await vm.dispose();
        expect(observer.isDisposed, isTrue);
        expect(
          observer.monitor.trace.map((s) => s.kind),
          containsAll([
            TemporalStepKind.create,
            TemporalStepKind.event,
            TemporalStepKind.transitionStatus,
            TemporalStepKind.stateChange,
            TemporalStepKind.notification,
            TemporalStepKind.externalEvent,
            TemporalStepKind.externalNotification,
            TemporalStepKind.failure,
            TemporalStepKind.dispose,
          ]),
        );
      });

      expect(
        violations.where((v) => v.propertyName == 'non-negative'),
        isNotEmpty,
      );

      final surfaced = <Object>[];
      await runZonedGuarded(() async {
        final vm = _SpecVm();
        ViewModelTemporalObserver.attachHost<int, String, String, int, bool>(
          vm,
        );
        await vm.init();
        await vm.addCompletable('neg');
        await vm.dispose();
      }, (error, _) => surfaced.add(error));
      expect(surfaced.whereType<TemporalViolation>(), isNotEmpty);
    },
  );

  test('V-T-SM-TMP-007: ViewModelTemporalSpecs.fromSignal/fromTransitionSignal '
      'and ListenableTemporalObserver bridges work cleanly', () async {
    final vmSpec = ViewModelTemporalSpec<int, String, String>.all([
      ViewModelTemporalSpecs.fromSignal<int, String, String>(
        SignalTemporalSpecs.invariant<int>('vm-pos', holds: (v) => v >= 0),
      ),
      ViewModelTemporalSpecs.fromTransitionSignal<int, String, String>(
        SignalTemporalSpecs.never<TransitionStatus>(
          'no-failure-status',
          (status) => status.isFailure,
        ),
      ),
      ViewModelTemporalSpecs.fromSelector<int, int, String, String>(
        (s) => s * 2,
        SignalTemporalSpecs.invariant<int>(
          'vm-doubled-pos',
          holds: (v) => v >= 0,
        ),
      ),
    ]);

    final violations = await TemporalTestZone.capture(() async {
      final vm = _SpecVm();
      final vmObs =
          ViewModelTemporalObserver.attach<int, String, String, Never, Never>(
            vm,
            spec: vmSpec,
          );
      final stateListenableObs =
          ViewModelTemporalObserver.attachStateListenable<int>(
            vm,
            spec: SignalTemporalSpecs.invariant<int?>(
              'state-listenable',
              holds: (v) => v == null || v >= 0,
            ),
          );
      final transitionListenableObs =
          ViewModelTemporalObserver.attachTransitionListenable(
            vm,
            spec: SignalTemporalSpecs.never<TransitionStatus>(
              'transition-listenable-no-fail',
              (status) => status.isFailure,
            ),
          );
      final selectorListenableObs =
          ViewModelTemporalObserver.attachSelectorListenable<int, int>(
            vm,
            _doubledSelector,
            spec: SignalTemporalSpecs.invariant<int>(
              'selector-listenable',
              holds: (v) => v >= 0,
            ),
          );

      await vm.init();
      await vm.addCompletable('inc');
      await vm.addCompletable('neg');
      await vm.addCompletable('fail');

      stateListenableObs.dispose();
      transitionListenableObs.dispose();
      selectorListenableObs.dispose();
      vmObs.dispose();
      await vm.dispose();
    });

    expect(
      violations.map((v) => v.propertyName),
      containsAll([
        'vm-pos',
        'no-failure-status',
        'vm-doubled-pos',
        'state-listenable',
        'transition-listenable-no-fail',
        'selector-listenable',
      ]),
    );
  });

  test('type-inferred Never-channel spec ignores unmatched notifications and '
      'external channels without TypeError (F-02)', () async {
    final violations = await TemporalTestZone.capture(() async {
      final vm = _SpecVm();
      final narrowSpec = StateMachineTemporalSpecs.invariant<int, String>(
        'non-negative',
        holds: (s) => !s.hasState || s.state! >= 0,
      );
      final observer =
          ViewModelTemporalObserver.attach<
            int,
            dynamic,
            String,
            dynamic,
            dynamic
          >(vm, spec: narrowSpec);
      await vm.init();
      await vm.addCompletable('inc');
      vm.onExternalEvent(5);
      await vm.dispose();
      expect(observer.isDisposed, isTrue);
    });
    expect(violations, isEmpty);
  });

  test('ViewModelTemporalSpecs.fromTransitionSignal checks consecutive status '
      'pairs non-vacuously (F-02)', () async {
    final spec =
        ViewModelTemporalSpecs.fromTransitionSignal<int, String, String>(
          SignalTemporalSpecs.transition<TransitionStatus>(
            'no_init_to_failure',
            (prev, next, _) => !(prev.isInit && next.isFailure),
          ),
        );

    // Illegal direct init -> failure must fire a violation.
    late ViewModelTemporalObserver<int, String, String, Never, Never> badObs;
    final badViolations = await TemporalTestZone.capture(() async {
      final vm = _SpecVm();
      badObs =
          ViewModelTemporalObserver.attach<int, String, String, Never, Never>(
            vm,
            spec: spec,
          );
      await vm.init();
      vm.emitTransition(TransitionStatus.failure);
      badObs.dispose();
      await vm.dispose();
    });
    expect(
      badViolations.map((v) => v.propertyName),
      contains('no_init_to_failure'),
    );
    expect(
      badObs.monitor.coverage['no_init_to_failure']?.triggers,
      greaterThan(0),
    );

    // Legal init -> busy -> failure must pass with non-zero trigger coverage.
    late ViewModelTemporalObserver<int, String, String, Never, Never> goodObs;
    final goodViolations = await TemporalTestZone.capture(() async {
      final vm = _SpecVm();
      goodObs =
          ViewModelTemporalObserver.attach<int, String, String, Never, Never>(
            vm,
            spec: spec,
          );
      await vm.init();
      vm.emitTransition(TransitionStatus.busy);
      vm.emitTransition(TransitionStatus.failure);
      goodObs.dispose();
      await vm.dispose();
    });
    expect(goodViolations, isEmpty);
    expect(
      goodObs.monitor.coverage['no_init_to_failure']?.triggers,
      greaterThan(0),
    );
  });

  test('attachHost rejects mismatched channel types and attach on disposed VM '
      'stays inert (L8/F-15)', () async {
    final vm = _SpecVm();
    await vm.init();
    expect(
      () =>
          ViewModelTemporalObserver.attachHost<
            int,
            String,
            String,
            Never,
            Never
          >(vm),
      throwsArgumentError,
    );
    await vm.dispose();

    final deadObs =
        ViewModelTemporalObserver.attach<int, String, String, int, bool>(
          vm,
          spec: vm.temporalSpec,
          registerInRegistry: true,
        );
    expect(deadObs.isDisposed, isTrue);
    expect(deadObs.monitor.trace, isEmpty);
  });

  test(
    'ViewModelTemporalSpecs.fromTransitionSignal lifts leadsTo non-vacuously '
    'and detects unresolved busy at dispose',
    () async {
      final spec =
          ViewModelTemporalSpecs.fromTransitionSignal<int, String, String>(
            SignalTemporalSpecs.leadsTo<TransitionStatus>(
              'busy_leads_to_idle',
              trigger: (status) => status.isBusy,
              target: (status) => status.isIdle,
            ),
          );

      late ViewModelTemporalObserver<int, String, String, Never, Never> badObs;
      final badViolations = await TemporalTestZone.capture(() async {
        final vm = _SpecVm();
        badObs =
            ViewModelTemporalObserver.attach<int, String, String, Never, Never>(
              vm,
              spec: spec,
            );
        await vm.init();
        vm.emitTransition(TransitionStatus.busy);
        await vm.dispose();
        badObs.dispose();
      });
      expect(
        badViolations.map((v) => v.propertyName),
        contains('busy_leads_to_idle'),
      );
      expect(
        badObs.monitor.coverage['busy_leads_to_idle']?.triggers,
        greaterThan(0),
      );

      late ViewModelTemporalObserver<int, String, String, Never, Never> goodObs;
      final goodViolations = await TemporalTestZone.capture(() async {
        final vm = _SpecVm();
        goodObs =
            ViewModelTemporalObserver.attach<int, String, String, Never, Never>(
              vm,
              spec: spec,
            );
        await vm.init();
        vm.emitTransition(TransitionStatus.busy);
        vm.emitTransition(TransitionStatus.idle);
        goodObs.dispose();
        await vm.dispose();
      });
      expect(goodViolations, isEmpty);
      expect(
        goodObs.monitor.coverage['busy_leads_to_idle']?.triggers,
        greaterThan(0),
      );
    },
  );

  group('Type-inference x Never-channel matrix', () {
    test('unannotated attachHost works on narrow Never-channel ViewModels '
        'and still catches real state violations', () async {
      final violations = await TemporalTestZone.capture(() async {
        final narrow = _NarrowVm();
        // ignore: inference_failure_on_function_invocation
        final obs = ViewModelTemporalObserver.attachHost(narrow)!;
        await narrow.init();
        await narrow.addCompletable('inc');
        narrow.emitTransition(TransitionStatus.busy);
        narrow.emitNotification('notice');
        narrow.emitTransition(TransitionStatus.idle);
        await narrow.addCompletable('neg');
        await narrow.dispose();
        expect(obs.isDisposed, isTrue);
      });
      expect(
        violations.map((v) => v.propertyName),
        contains('narrow-non-negative'),
      );

      final extViolations = await TemporalTestZone.capture(() async {
        final narrowExt = _NarrowExtVm();
        // ignore: inference_failure_on_function_invocation
        final obs = ViewModelTemporalObserver.attachHost(narrowExt)!;
        await narrowExt.init();
        await narrowExt.addCompletable('inc');
        narrowExt.emitTransition(TransitionStatus.busy);
        narrowExt.emitNotification('notice');
        narrowExt.onExternalEvent(7);
        narrowExt.emitTransition(TransitionStatus.idle);
        await narrowExt.addCompletable('neg');
        await narrowExt.dispose();
        expect(obs.isDisposed, isTrue);
      });
      expect(
        extViolations.map((v) => v.propertyName),
        contains('narrow-ext-non-negative'),
      );
    });
  });
}

final class _NarrowVm extends CommandViewModel<int, String, String>
    implements ViewModelTemporalSpecifiable<int, Never, String, Never, Never> {
  _NarrowVm() : super(initialState: 0) {
    on(_BumpCmd());
  }

  @override
  StateMachineTemporalSpec<int, String> get temporalSpec =>
      StateMachineTemporalSpecs.invariant<int, String>(
        'narrow-non-negative',
        holds: (s) => !s.hasState || s.state! >= 0,
      );
}

final class _NarrowExtVm extends CommandViewModel<int, String, String>
    with ExternalChannelMixin<int, bool, int, String>
    implements ViewModelTemporalSpecifiable<int, Never, String, Never, Never> {
  _NarrowExtVm() : super(initialState: 0) {
    on(_BumpCmd());
  }

  @override
  void handleExternalEvent(int event) => emitExternalNotification(event > 0);

  @override
  StateMachineTemporalSpec<int, String> get temporalSpec =>
      StateMachineTemporalSpecs.invariant<int, String>(
        'narrow-ext-non-negative',
        holds: (s) => !s.hasState || s.state! >= 0,
      );
}
