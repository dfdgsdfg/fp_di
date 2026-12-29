import 'dart:async';

import 'package:dangular_view_model/dangular_view_model.dart';
import 'package:dangular_view_model/testing.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:temporal_prop/temporal_prop.dart';

final class _TaggedPayload {
  _TaggedPayload(this.tag) : bytes = List<int>.filled(4096, tag.hashCode);

  final String tag;
  final List<int> bytes;
}

sealed class _VmEv {
  const _VmEv();
}

final class _SetStateEv extends _VmEv {
  const _SetStateEv(this.state);
  final Object? state;
}

final class _NotifyEv extends _VmEv {
  const _NotifyEv(this.notice);
  final Object? notice;
}

final class _SetCmd extends ViewCommand<Object?, Object?, _SetStateEv> {
  const _SetCmd(this.retainedByCmd);
  final _TaggedPayload retainedByCmd;

  @override
  void execute(ViewCommandContext<Object?, Object?, _SetStateEv> context) {
    context.emitTransition(TransitionStatus.busy);
    context.emit(context.event.state);
    context.emitTransition(TransitionStatus.idle);
  }
}

final class _NotifyCmd extends ViewCommand<Object?, Object?, _NotifyEv> {
  @override
  void execute(ViewCommandContext<Object?, Object?, _NotifyEv> context) {
    context.emitNotification(context.event.notice);
  }
}

final class _LeakViewModel extends CommandViewModel<Object?, Object?, _VmEv> {
  _LeakViewModel({
    super.initialState,
    super.parentCancelToken,
    required _TaggedPayload commandPayload,
    this.failInit = false,
  }) {
    on(_SetCmd(commandPayload));
    on(_NotifyCmd());
  }

  final bool failInit;

  @override
  Future<void> onInit() async {
    if (failInit) {
      throw StateError('fail during vm init');
    }
  }
}

final class _ThrowingVmObserver implements ViewModelObserver {
  _ThrowingVmObserver(this.payload, {required this.throwOnDispose});
  final _TaggedPayload payload;
  final bool throwOnDispose;
  int disposals = 0;

  @override
  void onCreate(StateMachine<dynamic, dynamic> machine) {}

  @override
  void onEvent(StateMachine<dynamic, dynamic> machine, Object event) {}

  @override
  void onChange(
    StateMachine<dynamic, dynamic> machine,
    Object? previous,
    Object? next,
  ) {}

  @override
  void onTransition(
    ViewModel<dynamic, dynamic, dynamic> viewModel,
    TransitionStatus status,
  ) {}

  @override
  void onNotification(
    ViewModel<dynamic, dynamic, dynamic> viewModel,
    Object notification,
  ) {}

  @override
  void onError(
    StateMachine<dynamic, dynamic> machine,
    Object error,
    StackTrace stackTrace,
  ) {}

  @override
  void onDispose(StateMachine<dynamic, dynamic> machine) {
    disposals++;
    if (throwOnDispose) {
      throw StateError('vm observer dispose boom ${payload.tag}');
    }
  }
}

final class _ThrowingRegisterVm extends _LeakViewModel {
  _ThrowingRegisterVm({required super.commandPayload})
    : super(initialState: 'boot');

  @override
  void registerObserver(StateMachineObserver observer) {
    throw StateError('vm registerObserver rejected');
  }
}

final class _VmChurnHarness {
  final CancelSource parent = CancelSource();
  final List<WeakReference<Object>> _refs = <WeakReference<Object>>[];
  int _counter = 0;

  Future<void> churnCycle() async {
    final step = ++_counter;
    final payload = _TaggedPayload('vmChurn_$step');
    final cap = _TaggedPayload('vmChurnCap_$step');
    final vm = _LeakViewModel(
      initialState: 'boot',
      parentCancelToken: parent.token,
      commandPayload: payload,
    )..registerCapability<_TaggedPayload>(cap);
    final slot = vm.registerNotifier<Object?>(null);
    slot.value = payload;
    slot.value = 'cleared_$step';

    final obs =
        ViewModelTemporalObserver.attach<
          Object?,
          Object?,
          _VmEv,
          Object?,
          Object?
        >(
          vm,
          spec:
              TemporalSpec<Object?, Object?, _VmEv, Object?, Object?>.invariant(
                'nonEmpty',
                holds: (_) => payload.bytes.isNotEmpty,
              ),
        );
    final sel = StateSelector<Object?, int>(
      (src) => src.map((v) => v.hashCode),
    );
    final vl = vm.state.selectListenable(sel);
    void listener() {}
    vl.addListener(listener);
    await vm.init();
    await vm.addCompletable(_SetStateEv('next_$step'));
    expect(vl.value, isNotNull);
    vl.removeListener(listener);
    obs.dispose();
    await vm.dispose();
    _refs
      ..add(WeakReference<Object>(payload))
      ..add(WeakReference<Object>(cap))
      ..add(WeakReference<Object>(vm))
      ..add(WeakReference<Object>(obs))
      ..add(WeakReference<Object>(vl))
      ..add(WeakReference<Object>(slot));
  }

  int countAliveRefs() {
    var alive = 0;
    for (final ref in _refs) {
      if (ref.target != null) alive++;
    }
    return alive;
  }

  void dispose() {
    parent.dispose();
  }
}

final StateSelector<Object?, int> _stableVmSelector =
    StateSelector<Object?, int>((s) => s.map((v) => v.hashCode));

Future<void> _setupChildVmChurn(
  DisposalLeakTracker tracker,
  CancelToken parentToken,
) async {
  for (var i = 0; i < 20; i++) {
    final cmdPayload = _TaggedPayload('childVmCmd_$i');
    final capPayload = _TaggedPayload('childVmCap_$i');
    final notifPayload = _TaggedPayload('childVmNotif_$i');
    final notifierPayload = _TaggedPayload('childVmNotifier_$i');

    final vm = _LeakViewModel(
      initialState: 'boot',
      parentCancelToken: parentToken,
      commandPayload: cmdPayload,
    )..registerCapability<_TaggedPayload>(capPayload);
    final notifier = vm.registerNotifier<Object?>(notifierPayload);
    final vl = vm.state.selectListenable(_stableVmSelector);
    void onVl() {}
    vl.addListener(onVl);

    final fake = FakeViewModel<Object?, Object?, _VmEv>(
      initialState: 'fakeBoot',
    );
    final fakePayload = _TaggedPayload('fakeVm_$i');

    tracker
      ..trackCreated(vm, label: 'vm_$i')
      ..trackCreated(fake, label: 'fake_$i')
      ..trackCreated(cmdPayload, label: cmdPayload.tag)
      ..trackCreated(capPayload, label: capPayload.tag)
      ..trackCreated(notifPayload, label: notifPayload.tag)
      ..trackCreated(notifierPayload, label: notifierPayload.tag)
      ..trackCreated(fakePayload, label: fakePayload.tag);

    if (i.isEven) {
      await vm.init();
      final sub = vm.notification.listen((_) {});
      vm.add(_SetStateEv('done_$i'));
      vm.emitNotification(notifPayload);
      vl.removeListener(onVl);
      notifier.value = 'overwritten_$i';
      await vm.dispose();
      await sub.cancel();

      fake.init();
      fake.emitState(fakePayload);
      fake.emitState('fakeDone_$i');
      await fake.dispose();
    } else {
      vl.removeListener(onVl);
      await vm.dispose();
      await fake.dispose();
    }

    tracker
      ..trackDisposed(fakePayload)
      ..trackDisposed(notifierPayload)
      ..trackDisposed(notifPayload)
      ..trackDisposed(capPayload)
      ..trackDisposed(cmdPayload)
      ..trackDisposed(fake)
      ..trackDisposed(vm);
  }
}

Future<
  (
    _LeakViewModel,
    ViewModelTemporalObserver<Object?, Object?, _VmEv, Object?, Object?>,
    ListenableStateEmitter<_TaggedPayload?>,
    SeededListenableStateEmitter<_TaggedPayload?>,
  )
>
_setupHeldDisposedHandles(DisposalLeakTracker tracker) async {
  final cmdPayload = _TaggedPayload('heldVmCmd');
  final capPayload = _TaggedPayload('heldVmCap');
  final obsPayload = _TaggedPayload('heldVmObs');
  final statePayload = _TaggedPayload('heldVmState');
  final vm = _LeakViewModel(
    initialState: statePayload,
    commandPayload: cmdPayload,
  );
  vm.registerCapability<_TaggedPayload>(capPayload);
  vm.registerObserver(_ThrowingVmObserver(obsPayload, throwOnDispose: false));
  await vm.init();
  final vl = vm.state.listenable;
  void noop() {}
  vl.addListener(noop);
  vl.removeListener(noop);
  await vm.dispose();

  tracker
    ..trackCreated(cmdPayload, label: cmdPayload.tag)
    ..trackCreated(capPayload, label: capPayload.tag)
    ..trackCreated(obsPayload, label: obsPayload.tag)
    ..trackDisposed(cmdPayload)
    ..trackDisposed(capPayload)
    ..trackDisposed(obsPayload);

  // Observer handle keeps disposed status without pinning the dropped VM.
  final droppedVmPayload = _TaggedPayload('droppedVmCap');
  final droppedVm = _LeakViewModel(
    initialState: 'boot',
    commandPayload: _TaggedPayload('droppedVmCmd'),
  )..registerCapability<_TaggedPayload>(droppedVmPayload);
  await droppedVm.init();
  final heldObs =
      ViewModelTemporalObserver.attach<
        Object?,
        Object?,
        _VmEv,
        Object?,
        Object?
      >(
        droppedVm,
        spec: TemporalSpec<Object?, Object?, _VmEv, Object?, Object?>.empty(),
      );
  heldObs.dispose();
  await droppedVm.dispose();
  tracker
    ..trackCreated(droppedVm, label: 'droppedVm')
    ..trackCreated(droppedVmPayload, label: droppedVmPayload.tag)
    ..trackDisposed(droppedVm)
    ..trackDisposed(droppedVmPayload);

  final listEmitter = ListenableStateEmitter<_TaggedPayload?>(
    initialState: null,
  );
  final seededEmitter = SeededListenableStateEmitter<_TaggedPayload?>(
    initialState: null,
  );
  listEmitter.listenable.addListener(noop);
  listEmitter.listenable.removeListener(noop);
  seededEmitter.listenable.addListener(noop);
  seededEmitter.listenable.removeListener(noop);
  listEmitter.close();
  seededEmitter.close();

  return (vm, heldObs, listEmitter, seededEmitter);
}

ViewModelTemporalObserver<Object?, Object?, _VmEv, Object?, Object?>
_setupVmOverwriteProbe(DisposalLeakTracker tracker, _LeakViewModel vm) {
  final oldStatePayload = _TaggedPayload('vmSelOld');
  final newStatePayload = _TaggedPayload('vmSelNew');
  final sel = StateSelector<Object?, Object?>((s) => s.map((v) => v));
  final sig1 = MutableSignal<Object?>(oldStatePayload);
  final sig2 = MutableSignal<Object?>(newStatePayload);
  vm.overrideSelector(sel, sig1.readOnly);
  vm.overrideSelector(sel, sig2.readOnly);
  expect(identical(vm.state.selectBy(sel).value, newStatePayload), isTrue);

  final oldTransPayload = _TaggedPayload('vmTransOld');
  final transSel = StateSelector<TransitionStatus, Object?>(
    (s) => s.map((v) => v.name),
  );
  final tSig1 = MutableSignal<Object?>(oldTransPayload);
  final tSig2 = MutableSignal<Object?>('transNew');
  vm.overrideTransitionSelector(transSel, tSig1.readOnly);
  vm.overrideTransitionSelector(transSel, tSig2.readOnly);
  expect(vm.transition.selectSeeded(transSel).value, 'transNew');

  final oldObsPayload = _TaggedPayload('vmRegOld');
  final oldObs =
      ViewModelTemporalObserver.attach<
        Object?,
        Object?,
        _VmEv,
        Object?,
        Object?
      >(
        vm,
        registerInRegistry: true,
        spec: TemporalSpec<Object?, Object?, _VmEv, Object?, Object?>.invariant(
          'vmRegOld',
          holds: (_) => oldObsPayload.bytes.isNotEmpty,
        ),
      );
  final newObs =
      ViewModelTemporalObserver.attach<
        Object?,
        Object?,
        _VmEv,
        Object?,
        Object?
      >(
        vm,
        registerInRegistry: true,
        spec: TemporalSpec<Object?, Object?, _VmEv, Object?, Object?>.empty(),
      );
  oldObs.dispose();

  tracker
    ..trackCreated(oldStatePayload, label: oldStatePayload.tag)
    ..trackCreated(oldTransPayload, label: oldTransPayload.tag)
    ..trackCreated(oldObs, label: 'vmOldRegObs')
    ..trackCreated(oldObsPayload, label: oldObsPayload.tag)
    ..trackDisposed(oldStatePayload)
    ..trackDisposed(oldTransPayload)
    ..trackDisposed(oldObs)
    ..trackDisposed(oldObsPayload);
  return newObs;
}

Future<void> _setupVmExceptionTeardownProbe(DisposalLeakTracker tracker) async {
  final throwDisp = _TaggedPayload('vmThrowDisp');
  final sibDisp = _TaggedPayload('vmSibDisp');
  final throwObsPayload = _TaggedPayload('vmThrowObs');
  final sibObsPayload = _TaggedPayload('vmSibObs');
  final sibObs = _ThrowingVmObserver(sibObsPayload, throwOnDispose: false);
  final throwObs = _ThrowingVmObserver(throwObsPayload, throwOnDispose: true);

  final vm = _LeakViewModel(
    initialState: 'boot',
    commandPayload: _TaggedPayload('vmExCmd'),
  );
  vm.registerDisposer(() => sibDisp.tag);
  vm.registerDisposer(() => throw StateError('vm disp ${throwDisp.tag}'));
  vm.registerObserver(throwObs);
  vm.registerObserver(sibObs);
  await vm.init();
  await vm.dispose();
  expect(sibObs.disposals, 1);

  final failHost = _ThrowingRegisterVm(
    commandPayload: _TaggedPayload('failRegCmd'),
  );
  await failHost.init();
  final failSpecPayload = _TaggedPayload('vmFailSpec');
  expect(
    () =>
        ViewModelTemporalObserver.attach<
          Object?,
          Object?,
          _VmEv,
          Object?,
          Object?
        >(
          failHost,
          registerInRegistry: true,
          spec:
              TemporalSpec<Object?, Object?, _VmEv, Object?, Object?>.invariant(
                'failAttach',
                holds: (_) => failSpecPayload.bytes.isNotEmpty,
              ),
        ),
    throwsStateError,
  );
  expect(
    TemporalRegistry.monitorOf<dynamic, dynamic, dynamic, dynamic, dynamic>(
      failHost,
    ),
    isNull,
  );
  await failHost.dispose();

  tracker
    ..trackCreated(throwDisp, label: throwDisp.tag)
    ..trackCreated(sibDisp, label: sibDisp.tag)
    ..trackCreated(throwObsPayload, label: throwObsPayload.tag)
    ..trackCreated(sibObsPayload, label: sibObsPayload.tag)
    ..trackCreated(failSpecPayload, label: failSpecPayload.tag)
    ..trackDisposed(throwDisp)
    ..trackDisposed(sibDisp)
    ..trackDisposed(throwObsPayload)
    ..trackDisposed(sibObsPayload)
    ..trackDisposed(failSpecPayload);
}

ViewModelTemporalObserver<Object?, Object?, _VmEv, Object?, Object?>
_attachDroppableVmObs(
  DisposalLeakTracker tracker,
  _LeakViewModel vm,
  _TaggedPayload payloadA,
) {
  final obs =
      ViewModelTemporalObserver.attach<
        Object?,
        Object?,
        _VmEv,
        Object?,
        Object?
      >(
        vm,
        spec: TemporalSpec<Object?, Object?, _VmEv, Object?, Object?>.invariant(
          'vmObsA',
          holds: (_) => payloadA.bytes.isNotEmpty,
        ),
      );
  tracker
    ..trackCreated(obs, label: 'vmObsA')
    ..trackCreated(payloadA, label: payloadA.tag);
  return obs;
}

void _attachAndDisposeVmObs(DisposalLeakTracker tracker, _LeakViewModel vm) {
  final payloadA = _TaggedPayload('vmNonLifoObsA');
  final obsA = _attachDroppableVmObs(tracker, vm, payloadA);
  obsA.dispose();
  tracker
    ..trackDisposed(obsA)
    ..trackDisposed(payloadA);
}

ViewModelTemporalObserver<Object?, Object?, _VmEv, Object?, Object?>
_attachSurvivingVmObs(_LeakViewModel vm) =>
    ViewModelTemporalObserver.attach<Object?, Object?, _VmEv, Object?, Object?>(
      vm,
      spec: TemporalSpec<Object?, Object?, _VmEv, Object?, Object?>.empty(),
    );

void _attachDroppedVmSubscriptions(
  DisposalLeakTracker tracker,
  _LeakViewModel vm,
  ValueListenable<int> derivedVl,
) {
  final pVl = _TaggedPayload('nonLifoVl');
  final pNotif = _TaggedPayload('nonLifoNotif');
  var droppedHits = 0;
  void cbA() {
    droppedHits += pVl.tag.length;
  }

  derivedVl.addListener(cbA);
  final subA = vm.notification.listen((_) => pNotif.tag);
  derivedVl.removeListener(cbA);
  unawaited(subA.cancel());
  expect(droppedHits, 0);
  tracker
    ..trackCreated(pVl, label: pVl.tag)
    ..trackCreated(pNotif, label: pNotif.tag)
    ..trackDisposed(pVl)
    ..trackDisposed(pNotif);
}

void _attachSurvivingVmSubscriptions(
  _LeakViewModel vm,
  ValueListenable<int> derivedVl,
  List<String> log,
) {
  derivedVl.addListener(() => log.add('vl:${derivedVl.value}'));
  vm.notification.listen((n) => log.add('n:$n'));
}

Future<void> _setupVmLateAttachAfterDisposal(
  DisposalLeakTracker tracker,
) async {
  final disposedVm = _LeakViewModel(
    initialState: 'boot',
    commandPayload: _TaggedPayload('lateCmd'),
  );
  await disposedVm.init();
  await disposedVm.dispose();

  final disposedFake = FakeViewModel<Object?, Object?, _VmEv>(
    initialState: 'fakeBoot',
  )..init();
  await disposedFake.dispose();

  final lateCap = _TaggedPayload('lateVmCap');
  final lateObsPayload = _TaggedPayload('lateVmObs');
  final lateNotifPayload = _TaggedPayload('lateVmNotif');
  final lateNotifierPayload = _TaggedPayload('lateVmNotifier');
  final lateSpecPayload = _TaggedPayload('lateVmSpec');
  final lateFakeSpecPayload = _TaggedPayload('lateFakeSpec');

  disposedVm.registerCapability<_TaggedPayload>(lateCap);
  expect(disposedVm.capability<_TaggedPayload>(), isNull);
  disposedVm.registerObserver(
    _ThrowingVmObserver(lateObsPayload, throwOnDispose: false),
  );
  disposedVm.registerNotifier<Object?>(lateNotifierPayload);
  disposedVm.emitNotification(lateNotifPayload);
  disposedVm.emitTransition(TransitionStatus.busy);
  final obsVm =
      ViewModelTemporalObserver.attach<
        Object?,
        Object?,
        _VmEv,
        Object?,
        Object?
      >(
        disposedVm,
        registerInRegistry: true,
        spec: TemporalSpec<Object?, Object?, _VmEv, Object?, Object?>.invariant(
          'lateVmSpec',
          holds: (_) => lateSpecPayload.bytes.isNotEmpty,
        ),
      );
  obsVm.dispose();

  disposedFake.emitNotification(lateNotifPayload);
  disposedFake.emitState(lateCap);
  final obsFake =
      ViewModelTemporalObserver.attach<
        Object?,
        Object?,
        _VmEv,
        Object?,
        Object?
      >(
        disposedFake,
        registerInRegistry: true,
        spec: TemporalSpec<Object?, Object?, _VmEv, Object?, Object?>.invariant(
          'lateFakeSpec',
          holds: (_) => lateFakeSpecPayload.bytes.isNotEmpty,
        ),
      );
  obsFake.dispose();

  expect(
    TemporalRegistry.monitorOf<dynamic, dynamic, dynamic, dynamic, dynamic>(
      disposedVm,
    ),
    isNull,
  );
  expect(
    TemporalRegistry.monitorOf<dynamic, dynamic, dynamic, dynamic, dynamic>(
      disposedFake,
    ),
    isNull,
  );

  tracker
    ..trackCreated(lateCap, label: lateCap.tag)
    ..trackCreated(lateObsPayload, label: lateObsPayload.tag)
    ..trackCreated(lateNotifPayload, label: lateNotifPayload.tag)
    ..trackCreated(lateNotifierPayload, label: lateNotifierPayload.tag)
    ..trackCreated(lateSpecPayload, label: lateSpecPayload.tag)
    ..trackCreated(lateFakeSpecPayload, label: lateFakeSpecPayload.tag)
    ..trackDisposed(lateCap)
    ..trackDisposed(lateObsPayload)
    ..trackDisposed(lateNotifPayload)
    ..trackDisposed(lateNotifierPayload)
    ..trackDisposed(lateSpecPayload)
    ..trackDisposed(lateFakeSpecPayload);
}

Future<ViewModelTemporalObserver<Object?, Object?, _VmEv, Object?, Object?>>
_setupVmRingBufferEviction(
  DisposalLeakTracker tracker,
  _LeakViewModel vm,
) async {
  final obs =
      ViewModelTemporalObserver.attach<
        Object?,
        Object?,
        _VmEv,
        Object?,
        Object?
      >(
        vm,
        spec: TemporalSpec<Object?, Object?, _VmEv, Object?, Object?>.invariant(
          'vmRing',
          maxTraceHistory: 8,
          holds: (_) => true,
        ),
      );

  for (var i = 0; i < 60; i++) {
    final p = _TaggedPayload('vmRing_$i');
    await vm.addCompletable(_SetStateEv(p));
    vm.emitNotification(p);
    if (i < 48) {
      tracker
        ..trackCreated(p, label: p.tag)
        ..trackDisposed(p);
    }
  }
  expect(obs.monitor.trace.length, lessThanOrEqualTo(8));
  return obs;
}

Widget _buildScopeSwapTree(_LeakViewModel vm) => Directionality(
  textDirection: TextDirection.ltr,
  child: ViewModelScope<_LeakViewModel>.value(
    viewModel: vm,
    child: ViewModelNotificationListener<Object?>(
      viewModel: vm,
      onNotification: (_, _) {},
      child: Builder(
        builder: (context) {
          final current = context.vmOf<_LeakViewModel>();
          return ValueListenableBuilder<Object?>(
            valueListenable: current.state.listenable,
            builder: (_, value, _) => Text('$value'),
          );
        },
      ),
    ),
  ),
);

final class _ScopeSwapHarness {
  _ScopeSwapHarness(DisposalLeakTracker tracker)
    : _tracker = tracker,
      vmB = _LeakViewModel(
        initialState: 'boot_B',
        commandPayload: _TaggedPayload('scopeCmd_B'),
      )..init() {
    final capA = _TaggedPayload('scopeCap_A');
    _vmA =
        _LeakViewModel(
            initialState: 'boot_A',
            commandPayload: _TaggedPayload('scopeCmd_A'),
          )
          ..registerCapability<_TaggedPayload>(capA)
          ..init();
    _tracker
      ..trackCreated(_vmA!, label: 'scopeVm_A')
      ..trackCreated(capA, label: capA.tag);
    _capA = capA;
  }

  final DisposalLeakTracker _tracker;
  _LeakViewModel? _vmA;
  _TaggedPayload? _capA;
  final _LeakViewModel vmB;

  Widget buildA() => _buildScopeSwapTree(_vmA!);
  Widget buildB() => _buildScopeSwapTree(vmB);

  Future<void> disposeA() async {
    final vm = _vmA;
    final cap = _capA;
    _vmA = null;
    _capA = null;
    if (vm != null) {
      await vm.dispose();
      _tracker.trackDisposed(vm);
    }
    if (cap != null) {
      _tracker.trackDisposed(cap);
    }
  }
}

void main() {
  setUp(() => TemporalRegistry.enabled = true);
  tearDown(() => TemporalRegistry.enabled = false);

  group('dangular_view_model 7-probe memory leak hunting', () {
    test(
      'Probe 1: long-lived parentCancelToken releases child CommandViewModel/'
      'FakeViewModel graphs and keeps maxGrowth at 0',
      () async {
        final tracker = DisposalLeakTracker();
        final parentSource = CancelSource();

        await _setupChildVmChurn(tracker, parentSource.token);

        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);
        parentSource.dispose();

        final retentionReport =
            await memoryRetentionPropertyTest<_VmChurnHarness>(
              generator: TemporalGenerator<_VmChurnHarness>(
                name: 'VmRepeatedChildChurn',
                create: (_, _) => _VmChurnHarness(),
                dispose: (h) => h.dispose(),
                actions: [
                  PbtAction(
                    name: 'churnCycle',
                    run: (h, _, _) => h.churnCycle(),
                  ),
                ],
              ),
              measure: (h) => h.countAliveRefs(),
              metricName: 'aliveVmRefs',
              unit: 'refs',
              runs: 8,
              maxSteps: 6,
              warmupCycles: 1,
              measureCycles: 3,
              onCycleEnd: (_) => DisposalLeakTracker.forceGc(cycles: 2),
              maxGrowth: 0,
              maxRetained: 0,
              seed: 2026,
            );
        expect(retentionReport.passed, isTrue);
        expect(retentionReport.maxObservedGrowth, 0);
      },
    );

    test('Probe 2: held disposed CommandViewModel shell, observer handle, '
        'and emitter wrappers release retained graphs', () async {
      final tracker = DisposalLeakTracker();
      final (vmShell, obsHandle, listEmitter, seededEmitter) =
          await _setupHeldDisposedHandles(tracker);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
      expect(vmShell.isDisposed, isTrue);
      expect(obsHandle.isDisposed, isTrue);
      expect(listEmitter.hasValue, isFalse);
      expect(seededEmitter.hasValue, isTrue);
    });

    test('Probe 3a: selector, transition selector, and TemporalRegistry '
        'overwrites collect replaced values', () async {
      final tracker = DisposalLeakTracker();
      final vm = _LeakViewModel(
        initialState: 'boot',
        commandPayload: _TaggedPayload('overwriteRoot'),
      );
      await vm.init();

      final survivingObs = _setupVmOverwriteProbe(tracker, vm);
      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
      expect(
        TemporalRegistry.monitorOf<dynamic, dynamic, dynamic, dynamic, dynamic>(
          vm,
        ),
        same(survivingObs.monitor),
      );

      survivingObs.dispose();
      await vm.dispose();
    });

    testWidgets(
      'Probe 3b: ViewModelScope.value and notification listener swaps release '
      'swapped-out ViewModel and capability payloads',
      (WidgetTester tester) async {
        final tracker = DisposalLeakTracker();
        final harness = _ScopeSwapHarness(tracker);

        await tester.pumpWidget(harness.buildA());
        expect(find.text('boot_A'), findsOneWidget);

        await tester.pumpWidget(harness.buildB());
        expect(find.text('boot_B'), findsOneWidget);
        await harness.disposeA();

        final report = await tester.runAsync(
          () => tracker.collectLeaks(autoConnectVmService: false, gcCycles: 3),
        );
        expect(report!.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);

        await tester.pumpWidget(const SizedBox.shrink());
        await harness.vmB.dispose();
      },
    );

    test('Probe 4: exceptions during dispose and registerObserver clean up '
        'remaining resources', () async {
      final tracker = DisposalLeakTracker();
      await _setupVmExceptionTeardownProbe(tracker);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
    });

    test(
      'Probe 5: out-of-order observer, listenable, and notification detaches '
      'collect while siblings stay active',
      () async {
        final tracker = DisposalLeakTracker();
        final vm = _LeakViewModel(
          initialState: 0,
          commandPayload: _TaggedPayload('nonLifoCmd'),
        );
        await vm.init();
        _attachAndDisposeVmObs(tracker, vm);
        final obsB = _attachSurvivingVmObs(vm);

        final derivedVl = vm.state.selectListenable(_stableVmSelector);
        final log = <String>[];
        _attachDroppedVmSubscriptions(tracker, vm, derivedVl);
        _attachSurvivingVmSubscriptions(vm, derivedVl, log);

        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);

        vm.add(const _SetStateEv(42));
        vm.emitNotification('ping');
        await Future<void>.delayed(Duration.zero);
        expect(log, containsAll(<String>['n:ping', 'vl:${42.hashCode}']));

        obsB.dispose();
        await vm.dispose();
      },
    );

    test('Probe 6: late attach of capabilities, observers, notifiers, '
        'notifications, and monitors after disposal retains nothing', () async {
      final tracker = DisposalLeakTracker();
      await _setupVmLateAttachAfterDisposal(tracker);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
    });

    test('Probe 7a: steady-state ViewModelTemporalObserver ring-buffer '
        'collects evicted state and notification payloads', () async {
      final tracker = DisposalLeakTracker();
      final vm = _LeakViewModel(
        initialState: 'boot',
        commandPayload: _TaggedPayload('vmRingRoot'),
      );
      await vm.init();

      final obs = await _setupVmRingBufferEviction(tracker, vm);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      obs.dispose();
      await vm.dispose();
    });

    testWidgets(
      'Probe 7b: mounted ViewEventTransformBuilder releases evicted debounce '
      'payloads and timer on unmount',
      (WidgetTester tester) async {
        final tracker = DisposalLeakTracker();
        final delivered = <String>[];
        late void Function(_TaggedPayload) emitEvent;

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ViewEventTransformBuilder<_TaggedPayload>.debounceDistinct(
              duration: const Duration(milliseconds: 50),
              onEvent: (p) => delivered.add(p.tag),
              builder: (_, emit) {
                emitEvent = emit;
                return const SizedBox();
              },
            ),
          ),
        );

        _pumpDebouncedPayloads(tracker, (p) => emitEvent(p));
        await tester.pump(const Duration(milliseconds: 60));
        expect(delivered, <String>['wDeb_19']);

        // Also stage one pending debounced payload right before unmount.
        _pumpPendingDebounceBeforeUnmount(tracker, (p) => emitEvent(p));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 60));

        final report = await tester.runAsync(
          () => tracker.collectLeaks(autoConnectVmService: false, gcCycles: 3),
        );
        expect(report!.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);
      },
    );
  });

  group('Supervisor lifecycle 7-probe memory leak checks', () {
    test(
      'Probe S1: repeated rotations, failed rollbacks, disposeBeforeCreate, '
      'and fromSignal disposals collect all retired ViewModel children',
      () async {
        final tracker = DisposalLeakTracker();
        await _runSupervisedVmChurn(tracker);

        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);
      },
    );
  });
}

void _pumpDebouncedPayloads(
  DisposalLeakTracker tracker,
  void Function(_TaggedPayload) emit,
) {
  for (var i = 0; i < 20; i++) {
    final p = _TaggedPayload('wDeb_$i');
    emit(p);
    if (i < 19) {
      tracker
        ..trackCreated(p, label: p.tag)
        ..trackDisposed(p);
    }
  }
}

void _pumpPendingDebounceBeforeUnmount(
  DisposalLeakTracker tracker,
  void Function(_TaggedPayload) emit,
) {
  final p = _TaggedPayload('wDebPendingUnmount');
  emit(p);
  tracker
    ..trackCreated(p, label: p.tag)
    ..trackDisposed(p);
}

Future<void> _runSupervisedVmChurn(DisposalLeakTracker tracker) async {
  final plan = SupervisorPlan<int>(
    initial: 0,
    transitions: {
      0: {1},
      1: {0},
    },
  );
  var seq = 0;
  var failNext = false;
  final supervisor = ViewModelSupervisor<int, Object?, Object?, _VmEv>(
    plan: plan,
    create: (key, token) {
      final idx = seq++;
      final cmdPayload = _TaggedPayload('supVmCmd_$idx');
      final vm = _LeakViewModel(
        initialState: 'boot_${key}_$idx',
        parentCancelToken: token,
        commandPayload: cmdPayload,
        failInit: failNext,
      );
      tracker
        ..trackCreated(cmdPayload, label: cmdPayload.tag)
        ..trackCreated(vm, label: 'supVm_$idx')
        ..trackDisposed(cmdPayload)
        ..trackDisposed(vm);
      return vm;
    },
  );

  tracker.trackCreated(supervisor, label: 'vmSupervisor');
  await supervisor.init();

  final received = <String>[];
  final sub = supervisor.notification.listen((n) {
    if (n is _TaggedPayload) received.add(n.tag);
  });

  for (var i = 0; i < 6; i++) {
    await supervisor.transitionTo(i.isEven ? 1 : 0);
    final noticePayload = _TaggedPayload('supVmNotice_$i');
    supervisor.add(_NotifyEv(noticePayload));
    tracker
      ..trackCreated(noticePayload, label: noticePayload.tag)
      ..trackDisposed(noticePayload);
    await supervisor.reboot();
  }

  // Trigger atomic rollback on failed incoming init.
  failNext = true;
  try {
    await supervisor.transitionTo(1);
  } on StateError {
    /* Expected rollback error. */
  }
  failNext = false;

  await sub.cancel();
  await supervisor.dispose();
  tracker.trackDisposed(supervisor);

  // Also exercise disposeBeforeCreate: true and fromSignal churn + failure.
  final keySignal = MutableSignal<int>(0);
  var failExclusive = false;
  final exclusiveSupervisor =
      ViewModelSupervisor<int, Object?, Object?, _VmEv>.fromSignal(
        keySignal: keySignal.readOnly,
        plan: plan,
        disposeBeforeCreate: true,
        create: (key, token) {
          final idx = seq++;
          final cmdPayload = _TaggedPayload('supVmExclCmd_$idx');
          final vm = _LeakViewModel(
            initialState: 'excl_${key}_$idx',
            parentCancelToken: token,
            commandPayload: cmdPayload,
            failInit: failExclusive,
          );
          tracker
            ..trackCreated(cmdPayload, label: cmdPayload.tag)
            ..trackCreated(vm, label: 'supVmExcl_$idx')
            ..trackDisposed(cmdPayload)
            ..trackDisposed(vm);
          return vm;
        },
      );

  tracker.trackCreated(exclusiveSupervisor, label: 'vmExclusiveSupervisor');
  await exclusiveSupervisor.init();

  keySignal.value = 1;
  await exclusiveSupervisor.settled;

  failExclusive = true;
  try {
    await exclusiveSupervisor.transitionTo(0);
  } on StateError {
    /* Expected failed init under disposeBeforeCreate. */
  }
  failExclusive = false;

  await exclusiveSupervisor.reboot();
  await exclusiveSupervisor.dispose();
  keySignal.dispose();
  tracker.trackDisposed(exclusiveSupervisor);
}
