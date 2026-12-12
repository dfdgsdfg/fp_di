import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _HostVm extends CommandStateMachine<int, String>
    with ExternalChannelMixin<int, bool, int, String> {
  _HostVm({
    required this.specFactory,
    this.onViolationOverride,
    super.onTemporalViolation,
  }) : super(initialState: 0) {
    registerCapability<_HostVm>(this);
    on(_Act());
  }

  final TemporalSpec<int, dynamic, String, int, bool> Function() specFactory;
  final void Function(TemporalViolation v, StackTrace st)? onViolationOverride;
  final domainErrors = <Object>[];

  @override
  TemporalSpec<int, dynamic, String, int, bool>? buildTemporalSpec() =>
      specFactory();

  @override
  void handleExternalEvent(int event) {
    if (event < 0) emitExternalNotification(false);
  }

  @override
  void onError(Object error, StackTrace stackTrace) {
    domainErrors.add(error);
  }

  @override
  void onTemporalViolation(TemporalViolation violation, StackTrace stackTrace) {
    final override = onViolationOverride;
    if (override != null) {
      override(violation, stackTrace);
      return;
    }
    super.onTemporalViolation(violation, stackTrace);
  }
}

final class _Act extends Command<int, String> {
  @override
  Type get eventType => String;

  @override
  void execute(CommandContext<int, String> context) {
    final host = context.capability<_HostVm>()!;
    switch (context.event) {
      case 'inc':
        context.emit(context.currentState + 1);
      case 'notify':
        host.recordTemporalNotification('bad');
      case 'busy':
        host.recordTemporalTransition(TemporalTransitionStatus.failure);
      case 'throw':
        throw StateError('domain-error');
    }
  }
}

TemporalSpec<int, dynamic, String, int, bool> _strictSpec() =>
    TemporalSpec<int, dynamic, String, int, bool>.invariant(
      'strict',
      holds: (s) =>
          (!s.hasState || s.state! == 0) &&
          s.event != 'bad-event' &&
          s.notification != 'bad' &&
          s.status != TemporalTransitionStatus.failure &&
          (s.externalEvent == null || s.externalEvent! >= 0) &&
          s.externalNotification != false &&
          !s.hasFailure,
    );

void main() {
  setUp(() => TemporalRegistry.enabled = true);
  tearDown(() => TemporalRegistry.enabled = false);

  test(
    'V-T-SM-TMP-002: TemporalTestZone.capture isolates violations from domain '
    'failure channel and machine onError',
    () async {
      late _HostVm vm;
      final violations = await TemporalTestZone.capture(() async {
        vm = _HostVm(specFactory: _strictSpec);
        await vm.init();
        await vm.addCompletable('inc');
        await vm.addCompletable('throw');
        await vm.dispose();
      });

      expect(violations.length, greaterThanOrEqualTo(2));
      expect(violations.every((v) => v.propertyName == 'strict'), isTrue);
      // Domain error reached onError once; TemporalViolations never did.
      expect(vm.domainErrors, hasLength(1));
      expect(vm.domainErrors.single, isA<StateError>());
    },
  );

  for (final trigger in [
    'inc',
    'notify',
    'busy',
    'throw',
    'ext',
    'bad-event',
  ]) {
    test('V-T-SM-TMP-002: outside capture routes $trigger violation via '
        'onTemporalViolation without recursing into onFailure', () async {
      final caught = <TemporalViolation>[];
      final vm = _HostVm(
        specFactory: _strictSpec,
        onTemporalViolation: (v, _) => caught.add(v),
      );
      final monitor =
          TemporalRegistry.monitorOf<int, dynamic, String, int, bool>(vm);
      expect(monitor, isNull);
      await vm.init();
      final liveMonitor =
          TemporalRegistry.monitorOf<int, dynamic, String, int, bool>(vm)!;
      if (trigger == 'ext') {
        vm.onExternalEvent(-1);
      } else {
        await vm.addCompletable(trigger);
      }
      expect(caught, isNotEmpty);
      expect(caught.every((v) => v.propertyName == 'strict'), isTrue);
      if (trigger == 'throw') {
        expect(vm.domainErrors, hasLength(1));
        expect(
          liveMonitor.trace.where((s) => s.kind == TemporalStepKind.failure),
          hasLength(1),
        );
      } else {
        expect(vm.domainErrors, isEmpty);
        expect(
          liveMonitor.trace.where((s) => s.kind == TemporalStepKind.failure),
          isEmpty,
        );
      }
      await vm.dispose();
    });
  }

  test('V-T-SM-TMP-002: overridden onTemporalViolation and uncaught zone error '
      'surface violations when constructor callback is absent', () async {
    final overridden = <TemporalViolation>[];
    final vm1 = _HostVm(
      specFactory: _strictSpec,
      onViolationOverride: (v, _) => overridden.add(v),
    );
    await vm1.init();
    await vm1.addCompletable('inc');
    expect(overridden, hasLength(1));
    await vm1.dispose();

    final uncaught = <Object>[];
    await runZonedGuarded(() async {
      final vm2 = _HostVm(specFactory: _strictSpec);
      await vm2.init();
      await vm2.addCompletable('inc');
      await vm2.dispose();
    }, (error, _) => uncaught.add(error));
    expect(uncaught, isNotEmpty);
    expect(uncaught.every((e) => e is TemporalViolation), isTrue);
  });

  test('runManaged(throwOnViolation: true) surfaces violations via '
      'onTemporalViolation', () async {
    final surfaced = <Object>[];
    await runZonedGuarded(() async {
      final outcome = await TemporalTestZone.runManaged(() async {
        final vm = _HostVm(specFactory: _strictSpec);
        await vm.init();
        await vm.addCompletable('inc');
        await vm.dispose();
      }, throwOnViolation: true);
      expect(outcome.session.violations, isNotEmpty);
    }, (error, _) => surfaced.add(error));
    expect(surfaced, isNotEmpty);
    expect(surfaced.every((e) => e is TemporalViolation), isTrue);
  });
}
