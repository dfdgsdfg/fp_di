import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:dangular_state_machine/src/machine/command_state_machine.dart'
    show attachMachineChannelTap;
import 'package:dangular_state_machine/src/mixins/external_channel_mixin.dart'
    show attachExternalNotificationTap;
import 'package:dangular_state_machine/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _TaggedPayload {
  _TaggedPayload(this.tag) : bytes = List<int>.filled(4096, tag.hashCode);

  final String tag;
  final List<int> bytes;
}

sealed class _LeakEvent {
  const _LeakEvent();
}

final class _SetStateEv extends _LeakEvent {
  const _SetStateEv(this.value);
  final Object? value;
}

final class _SeqEv extends _LeakEvent {
  const _SeqEv(this.payload);
  final _TaggedPayload payload;
}

final class _RestartEv extends _LeakEvent {
  _RestartEv(this.payload, this.gate, {this.started});
  final _TaggedPayload payload;
  final Completer<void> gate;
  final Completer<void>? started;
}

final class _DropEv extends _LeakEvent {
  _DropEv(this.payload, this.gate, {this.started});
  final _TaggedPayload payload;
  final Completer<void> gate;
  final Completer<void>? started;
}

final class _DebounceEv extends _LeakEvent {
  const _DebounceEv(this.payload);
  final _TaggedPayload payload;
}

final class _GroupEv extends _LeakEvent {
  _GroupEv(this.payload, this.gate, {this.started});
  final _TaggedPayload payload;
  final Completer<void> gate;
  final Completer<void>? started;
}

final class _CancelGroupEv extends _LeakEvent {
  const _CancelGroupEv();
}

final class _AfterLaneEv extends _LeakEvent {
  const _AfterLaneEv(this.payload);
  final _TaggedPayload payload;
}

final class _TimeoutEv extends _LeakEvent {
  _TimeoutEv(this.payload, this.gate);
  final _TaggedPayload payload;
  final Completer<void> gate;
}

final class _StreamEv extends _LeakEvent {
  const _StreamEv(this.stream, this.payload);
  final Stream<int> stream;
  final _TaggedPayload payload;
}

final class _PeriodicEv extends _LeakEvent {
  const _PeriodicEv(this.payload);
  final _TaggedPayload payload;
}

final _workGroup = CancelGroup('leak_work');
final _seqLane = CommandLane('leak_seq');

final class _PayloadCommand extends Command<Object?, _SetStateEv> {
  _PayloadCommand(this.retainedByCommand);
  final _TaggedPayload retainedByCommand;

  @override
  void execute(CommandContext<Object?, _SetStateEv> context) {
    context.emit(context.event.value);
  }
}

final class _SeqCmd extends Command<Object?, _SeqEv> {
  @override
  CommandPolicy get policy => const CommandPolicy.sequential();

  @override
  Future<void> execute(CommandContext<Object?, _SeqEv> context) async {
    await Future<void>.value();
    if (context.cancelToken.isCancelled) return;
    context.emit(context.event.payload.tag);
  }
}

final class _RestartCmd extends Command<Object?, _RestartEv> {
  @override
  CommandPolicy get policy => const CommandPolicy.restartable();

  @override
  Future<void> execute(CommandContext<Object?, _RestartEv> context) async {
    context.event.started?.complete();
    await context.event.gate.future;
    if (context.cancelToken.isCancelled) return;
    context.emit(context.event.payload.tag);
  }
}

final class _DropCmd extends Command<Object?, _DropEv> {
  @override
  CommandPolicy get policy => const CommandPolicy.droppable();

  @override
  Future<void> execute(CommandContext<Object?, _DropEv> context) async {
    context.event.started?.complete();
    await context.event.gate.future;
    if (context.cancelToken.isCancelled) return;
    context.emit(context.event.payload.tag);
  }
}

final class _DebounceCmd extends Command<Object?, _DebounceEv> {
  @override
  CommandPolicy get policy =>
      const CommandPolicy.debounceSequential(Duration(milliseconds: 5));

  @override
  void execute(CommandContext<Object?, _DebounceEv> context) {
    context.emit(context.event.payload.tag);
  }
}

final class _GroupCmd extends Command<Object?, _GroupEv> {
  @override
  CommandPolicy get policy => const CommandPolicy.concurrent();

  @override
  Future<void> execute(CommandContext<Object?, _GroupEv> context) async {
    context.event.started?.complete();
    await context.event.gate.future;
    if (context.cancelToken.isCancelled) return;
    context.emit(context.event.payload.tag);
  }
}

final class _CancelGroupCmd extends Command<Object?, _CancelGroupEv> {
  @override
  void execute(CommandContext<Object?, _CancelGroupEv> context) {}
}

final class _AfterLaneCmd extends Command<Object?, _AfterLaneEv> {
  @override
  void execute(CommandContext<Object?, _AfterLaneEv> context) {
    context.emit(context.event.payload.tag);
  }
}

final class _TimeoutInnerCmd extends Command<Object?, _TimeoutEv> {
  @override
  CommandPolicy get policy => const CommandPolicy.concurrent();

  @override
  Future<void> execute(CommandContext<Object?, _TimeoutEv> context) async {
    await context.event.gate.future;
    if (context.cancelToken.isCancelled) return;
    context.emit(context.event.payload.tag);
  }
}

final class _StreamCmd extends Command<Object?, _StreamEv> {
  @override
  CommandPolicy get policy => const CommandPolicy.concurrent();

  @override
  Future<void> execute(CommandContext<Object?, _StreamEv> context) =>
      context.emit.onEach<int>(
        context.event.stream,
        onData: (n) => context.emit('${context.event.payload.tag}:$n'),
      );
}

final class _PeriodicCmd extends Command<Object?, _PeriodicEv> {
  @override
  void execute(CommandContext<Object?, _PeriodicEv> context) {
    context.emit(context.event.payload.tag);
  }
}

final class _LeakMachine extends CommandStateMachine<Object?, _LeakEvent>
    with
        PeriodicEventMixin<Object?, _LeakEvent>,
        ExternalChannelMixin<
          _TaggedPayload,
          _TaggedPayload,
          Object?,
          _LeakEvent
        > {
  _LeakMachine({
    super.initialState,
    super.parentCancelToken,
    required _TaggedPayload commandPayload,
    this.failInit = false,
  }) {
    on(
      _PayloadCommand(commandPayload),
      dispatch: DispatchPolicy(lane: _seqLane),
    );
    on(_SeqCmd(), dispatch: DispatchPolicy(lane: _seqLane));
    on(_RestartCmd());
    on(_DropCmd());
    on(_DebounceCmd());
    on(_GroupCmd(), dispatch: DispatchPolicy.cancelGroups([_workGroup]));
    on(_CancelGroupCmd(), dispatch: DispatchPolicy.cancelsGroups([_workGroup]));
    on(_AfterLaneCmd(), dispatch: DispatchPolicy(afterLanes: {_seqLane}));
    on(_TimeoutInnerCmd().withTimeout(const Duration(hours: 1)));
    on(_StreamCmd());
    on(_PeriodicCmd());
  }

  final bool failInit;

  @override
  Future<void> onInit() async {
    if (failInit) {
      throw StateError('fail during init test');
    }
  }

  @override
  _LeakEvent periodicEvent() => _PeriodicEv(_TaggedPayload('periodicDefault'));

  @override
  void handleExternalEvent(_TaggedPayload event) {
    emitExternalNotification(event);
  }
}

final class _PayloadObserver implements StateMachineObserver {
  _PayloadObserver(this.payload);
  final _TaggedPayload payload;
  int events = 0;

  @override
  void onCreate(StateMachine<dynamic, dynamic> machine) {}
  @override
  void onEvent(StateMachine<dynamic, dynamic> machine, Object event) {
    events++;
  }

  @override
  void onChange(
    StateMachine<dynamic, dynamic> machine,
    Object? previous,
    Object? next,
  ) {}

  @override
  void onError(
    StateMachine<dynamic, dynamic> machine,
    Object error,
    StackTrace stackTrace,
  ) {}

  @override
  void onDispose(StateMachine<dynamic, dynamic> machine) {}
}

final class _ThrowingObserver implements StateMachineObserver {
  _ThrowingObserver(this.payload, {required this.throwOnDispose});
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
  void onError(
    StateMachine<dynamic, dynamic> machine,
    Object error,
    StackTrace stackTrace,
  ) {}

  @override
  void onDispose(StateMachine<dynamic, dynamic> machine) {
    disposals++;
    if (throwOnDispose) {
      throw StateError('dispose observer boom ${payload.tag}');
    }
  }
}

final class _ThrowingListenerCancelToken implements CancelToken {
  _ThrowingListenerCancelToken(this.payload);
  final _TaggedPayload payload;

  @override
  bool get isCancelled => false;

  @override
  CancelReason? get reason => null;

  @override
  Future<CancelReason> get whenCancelled => Completer<CancelReason>().future;

  @override
  CancelListener addListener(CancelListener onCancel) {
    throw StateError('bind listener failed ${payload.tag}');
  }
}

final class _ThrowingBindMachine extends CommandStateMachine<int, int> {
  _ThrowingBindMachine(
    _TaggedPayload timeoutPayload,
    _TaggedPayload tokenPayload,
  ) : super(initialState: 0) {
    on(
      _TimeoutInnerIntCmd(timeoutPayload)
          .withTimeout(const Duration(hours: 1))
          .withScopedCancel((_) => _ThrowingListenerCancelToken(tokenPayload)),
    );
  }

  final List<Object> errors = <Object>[];

  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}

final class _TimeoutInnerIntCmd extends Command<int, int> {
  const _TimeoutInnerIntCmd(this.payload);
  final _TaggedPayload payload;

  @override
  void execute(CommandContext<int, int> context) {
    context.emit(context.currentState + payload.tag.length);
  }
}

final class _SmChurnHarness {
  final CancelSource parent = CancelSource();
  final List<WeakReference<Object>> _refs = <WeakReference<Object>>[];
  int _counter = 0;

  void churnCycle() {
    final step = ++_counter;
    final payload = _TaggedPayload('smChurn_$step');
    final cap = _TaggedPayload('smChurnCap_$step');
    final machine = _LeakMachine(
      parentCancelToken: parent.token,
      commandPayload: payload,
    )..registerCapability<_TaggedPayload>(cap);
    final obs =
        StateMachineTemporalObserver.attach<
          Object?,
          Object?,
          _LeakEvent,
          _TaggedPayload,
          _TaggedPayload
        >(
          machine,
          spec:
              TemporalSpec<
                Object?,
                Object?,
                _LeakEvent,
                _TaggedPayload,
                _TaggedPayload
              >.invariant('nonEmpty', holds: (_) => payload.bytes.isNotEmpty),
        );
    final sel = StateSelector<Object?, int>(
      (src) => src.map((v) => v.hashCode),
    );
    final derived = machine.state.selectBy(sel);
    void listener() {}
    derived.addListener(listener);
    machine.init();
    machine.add(_SetStateEv('v_$step'));
    expect(derived.value, isNotNull);
    derived.removeListener(listener);
    obs.dispose();
    final disposed = machine.dispose();
    expect(disposed, isNull);
    _refs
      ..add(WeakReference<Object>(payload))
      ..add(WeakReference<Object>(cap))
      ..add(WeakReference<Object>(machine))
      ..add(WeakReference<Object>(obs))
      ..add(WeakReference<Object>(derived));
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

final class _ThrowingRegisterMachine extends _PayloadMachine {
  @override
  void registerObserver(StateMachineObserver observer) {
    throw StateError('registerObserver rejected');
  }
}

void _addSurvivingListener(_PayloadMachine machine, List<int> seenB) {
  machine.state.listen((v) => seenB.add(v));
  machine.state.stream.listen((v) => seenB.add(v));
}

void _addDisposedListeners(
  DisposalLeakTracker tracker,
  _PayloadMachine machine,
) {
  final pListen = _TaggedPayload('nonLifoListen');
  final pStream = _TaggedPayload('nonLifoStream');
  final offA = machine.state.listen((_) => pListen.tag);
  final subA = machine.state.stream.listen((_) => pStream.tag);
  offA();
  unawaited(subA.cancel());
  tracker
    ..trackCreated(pListen, label: pListen.tag)
    ..trackCreated(pStream, label: pStream.tag)
    ..trackDisposed(pListen)
    ..trackDisposed(pStream);
}

final class _ShadowCapMachine extends CommandStateMachine<int, int>
    with ShadowStateMixin<Object?, int, int>, PeriodicEventMixin<int, int> {
  _ShadowCapMachine() : super(initialState: 0) {
    on(_IncShadowCmd());
  }

  @override
  int periodicEvent() => 1;
}

final class _IncShadowCmd extends Command<int, int> {
  @override
  void execute(CommandContext<int, int> context) {
    context.emit(context.currentState + context.event);
  }
}

final class _PayloadMachine extends CommandStateMachine<int, int>
    with
        ExternalChannelMixin<int, _TaggedPayload, int, int>,
        PeriodicEventMixin<int, int> {
  _PayloadMachine() : super(initialState: 0) {
    on(_IncCmd(this));
  }

  @override
  int periodicEvent() => 1;

  @override
  void handleExternalEvent(int event) {}
}

final class _IncCmd extends Command<int, int> {
  const _IncCmd(this.host);
  final _PayloadMachine host;

  @override
  void execute(CommandContext<int, int> context) {
    host.notifyMachineTransition('busy');
    context.emit(context.currentState + context.event);
    host.notifyMachineNotification(context.currentState);
    host.notifyMachineTransition('idle');
  }
}

const StateSelector<int?, int> _constPlusTenSelector = StateSelector<int?, int>(
  _buildConstPlusTen,
);
Signal<int> _buildConstPlusTen(Signal<int?> s) => s.map((v) => (v ?? 0) + 10);

final StateSelector<int?, int> _staticPlusTwentySelector =
    StateSelector<int?, int>((s) => s.map((v) => (v ?? 0) + 20));

StateMachineTemporalObserver<int, int, int, int, _TaggedPayload>
_attachTemporalTapWithPayload(
  _PayloadMachine machine,
  _TaggedPayload payload,
) => StateMachineTemporalObserver.attach<int, int, int, int, _TaggedPayload>(
  machine,
  spec: TemporalSpec<int, int, int, int, _TaggedPayload>.invariant(
    'alwaysOk_${payload.tag}',
    holds: (_) => payload.bytes.isNotEmpty,
  ),
);

StateMachineTemporalObserver<int, int, int, int, _TaggedPayload>
_attachSurvivingTemporalTap(_PayloadMachine machine) {
  final payloadB = _TaggedPayload('tapPayloadB');
  return StateMachineTemporalObserver.attach<
    int,
    int,
    int,
    int,
    _TaggedPayload
  >(
    machine,
    spec: TemporalSpec<int, int, int, int, _TaggedPayload>.invariant(
      'alwaysOkB_${payloadB.tag}',
      holds: (_) => payloadB.bytes.isNotEmpty,
    ),
  );
}

StateMachineTemporalObserver<int, int, int, int, _TaggedPayload>
_setupOutOfOrderTemporalTap(
  DisposalLeakTracker tracker,
  _PayloadMachine machine,
) {
  final payloadA = _TaggedPayload('tapPayloadA');
  tracker.trackCreated(payloadA, label: payloadA.tag);

  final obsA = _attachTemporalTapWithPayload(machine, payloadA);
  tracker.trackCreated(obsA, label: 'obsA');

  final obsB = _attachSurvivingTemporalTap(machine);

  machine.add(1);
  // Dispose older observer first while machine and newer observer remain alive.
  obsA.dispose();
  tracker.trackDisposed(obsA);
  tracker.trackDisposed(payloadA);
  return obsB;
}

void Function() _attachDroppedExternalTap(
  _PayloadMachine machine,
  _TaggedPayload payloadA,
) =>
    attachExternalNotificationTap<_TaggedPayload>(machine, (_) => payloadA.tag);

(void Function(), List<String>) _attachSurvivingExternalTap(
  _PayloadMachine machine,
) {
  final seenB = <String>[];
  final detachB = attachExternalNotificationTap<_TaggedPayload>(
    machine,
    (n) => seenB.add(n.tag),
  );
  return (detachB, seenB);
}

(void Function(), List<String>) _setupOutOfOrderExternalTap(
  DisposalLeakTracker tracker,
  _PayloadMachine machine,
) {
  final payloadA = _TaggedPayload('extTapA');
  tracker.trackCreated(payloadA, label: payloadA.tag);

  final detachA = _attachDroppedExternalTap(machine, payloadA);
  final (detachB, seenB) = _attachSurvivingExternalTap(machine);

  detachA();
  tracker.trackDisposed(payloadA);
  return (detachB, seenB);
}

void _setupEphemeralSelectors(
  DisposalLeakTracker tracker,
  CommandStateMachine<int, int> machine,
) {
  for (var i = 0; i < 30; i++) {
    final payload = _TaggedPayload('ephemeral_$i');
    tracker.trackCreated(payload, label: payload.tag);
    final selector = StateSelector<int?, int>(
      (src) => src.map((v) => (v ?? 0) + payload.bytes.length),
    );
    tracker.trackCreated(selector, label: 'selector_$i');
    final derived = machine.state.selectBy(selector);
    tracker.trackCreated(derived, label: 'derived_$i');
    void listener() {}
    derived.addListener(listener);
    expect(derived.value, greaterThan(0));
    derived.removeListener(listener);
    tracker.trackDisposed(payload);
    tracker.trackDisposed(selector);
    tracker.trackDisposed(derived);
  }
}

Future<_LeakMachine> _setupDisposedRetainedShell(
  DisposalLeakTracker tracker,
) async {
  final cmdPayload = _TaggedPayload('shellCmd');
  final capPayload = _TaggedPayload('shellCap');
  final obsPayload = _TaggedPayload('shellObs');
  final hungPayload = _TaggedPayload('shellHung');
  final disposerPayload = _TaggedPayload('shellDisposer');
  final replacedStatePayload = _TaggedPayload('shellReplacedState');
  final stagedBatchPayload = _TaggedPayload('shellStagedBatch');
  final extPayload = _TaggedPayload('shellExt');
  final initEventPayload = _TaggedPayload('shellInitSeq');

  tracker
    ..trackCreated(cmdPayload, label: cmdPayload.tag)
    ..trackCreated(capPayload, label: capPayload.tag)
    ..trackCreated(obsPayload, label: obsPayload.tag)
    ..trackCreated(hungPayload, label: hungPayload.tag)
    ..trackCreated(disposerPayload, label: disposerPayload.tag)
    ..trackCreated(replacedStatePayload, label: replacedStatePayload.tag)
    ..trackCreated(stagedBatchPayload, label: stagedBatchPayload.tag)
    ..trackCreated(extPayload, label: extPayload.tag)
    ..trackCreated(initEventPayload, label: initEventPayload.tag);

  final machine = _LeakMachine(
    initialState: replacedStatePayload,
    commandPayload: cmdPayload,
  );
  machine.registerDisposer(() => disposerPayload.tag);
  machine.registerCapability<_TaggedPayload>(capPayload);
  machine.registerObserver(_PayloadObserver(obsPayload));
  await machine.init();

  final extSub = machine.externalNotifications.listen((_) {});
  machine.onExternalEvent(extPayload);
  machine.startPeriodicEvent(const Duration(seconds: 10));

  await machine.addCompletable(_SeqEv(initEventPayload));
  final hungStarted = Completer<void>();
  unawaited(
    machine.addCompletable(
      _RestartEv(hungPayload, Completer<void>(), started: hungStarted),
    ),
  );
  await hungStarted.future;

  // Stage a batch write and close the machine inside the aborted batch.
  SignalBatch.run(() {
    machine.add(_SetStateEv(stagedBatchPayload));
    final d = machine.dispose();
    if (d is Future<void>) unawaited(d);
  });
  await extSub.cancel();

  tracker
    ..trackDisposed(cmdPayload)
    ..trackDisposed(capPayload)
    ..trackDisposed(obsPayload)
    ..trackDisposed(hungPayload)
    ..trackDisposed(disposerPayload)
    ..trackDisposed(replacedStatePayload)
    ..trackDisposed(stagedBatchPayload)
    ..trackDisposed(extPayload)
    ..trackDisposed(initEventPayload);

  return machine;
}

Future<void> _setupChildMachineChurn(
  DisposalLeakTracker tracker,
  CancelToken parentToken,
) async {
  for (var i = 0; i < 20; i++) {
    final cmdPayload = _TaggedPayload('childCmd_$i');
    final capPayload = _TaggedPayload('childCap_$i');
    final evPayload = _TaggedPayload('childEv_$i');
    final machine = _LeakMachine(
      parentCancelToken: parentToken,
      commandPayload: cmdPayload,
    );
    machine.registerCapability<_TaggedPayload>(capPayload);
    tracker
      ..trackCreated(machine, label: 'child_$i')
      ..trackCreated(cmdPayload, label: cmdPayload.tag)
      ..trackCreated(capPayload, label: capPayload.tag)
      ..trackCreated(evPayload, label: evPayload.tag);

    if (i.isEven) {
      await machine.init();
      final sub = machine.externalNotifications.listen((_) {});
      machine.onExternalEvent(evPayload);
      final streamCtl = StreamController<int>.broadcast();
      unawaited(machine.addCompletable(_StreamEv(streamCtl.stream, evPayload)));
      await machine.addCompletable(_SeqEv(evPayload));
      await machine.addCompletable(_SetStateEv('settled_$i'));
      await machine.dispose();
      await sub.cancel();
      await streamCtl.close();
    } else {
      // Never initialized child machine still links to parentToken.
      await machine.dispose();
    }

    tracker
      ..trackDisposed(evPayload)
      ..trackDisposed(capPayload)
      ..trackDisposed(cmdPayload)
      ..trackDisposed(machine);
  }
}

Future<void> _setupTransientChurnOnLiveMachine(
  DisposalLeakTracker tracker,
  _LeakMachine machine,
) async {
  for (var i = 0; i < 25; i++) {
    final payload = _TaggedPayload('transient_$i');
    final observer = _PayloadObserver(payload);
    tracker
      ..trackCreated(payload, label: payload.tag)
      ..trackCreated(observer, label: 'transientObs_$i');

    machine.registerObserver(observer);
    final offListen = machine.state.listen((_) {});
    final streamSub = machine.state.stream.listen((_) {});

    // 1. Sync inline + queued sequential + afterLanes barrier
    await machine.addCompletable(_SeqEv(payload));
    await machine.addCompletable(_AfterLaneEv(payload));

    // 2. Restartable superseded mid-flight + completer resolved
    final g1 = Completer<void>();
    final g2 = Completer<void>();
    final s1 = Completer<void>();
    final f1 = machine.addCompletable(_RestartEv(payload, g1, started: s1));
    await s1.future;
    final f2 = machine.addCompletable(_RestartEv(payload, g2));
    g2.complete();
    await Future.wait([f1, f2]);
    g1.complete();
    await Future<void>.value();

    // 3. Droppable dropped while busy
    final dg = Completer<void>();
    final ds = Completer<void>();
    final df1 = machine.addCompletable(_DropEv(payload, dg, started: ds));
    await ds.future;
    final df2 = machine.addCompletable(_DropEv(payload, Completer<void>()));
    dg.complete();
    await Future.wait([df1, df2]);

    // 4. Cancelled group job & withTimeout job
    final gg = Completer<void>();
    final gs = Completer<void>();
    final gf = machine.addCompletable(_GroupEv(payload, gg, started: gs));
    await gs.future;
    await machine.addCompletable(const _CancelGroupEv());
    await gf;
    gg.complete();
    await Future<void>.value();

    final tg = Completer<void>();
    final tf = machine.addCompletable(_TimeoutEv(payload, tg));
    tg.complete();
    await tf;

    // 5. External channel & observer unregister
    machine.onExternalEvent(payload);
    await machine.addCompletable(_SetStateEv('done_$i'));

    offListen();
    await streamSub.cancel();
    machine.unregisterObserver(observer);

    tracker
      ..trackDisposed(observer)
      ..trackDisposed(payload);
  }
}

Future<StateMachineTemporalObserver<int, int, int, int, _TaggedPayload>>
_setupObserverDetachesMachine(DisposalLeakTracker tracker) async {
  final machinePayload = _TaggedPayload('obsMachineCap');
  final machine = _PayloadMachine()
    ..registerCapability<_TaggedPayload>(machinePayload);
  await machine.init();
  tracker
    ..trackCreated(machine, label: 'obsDetachedMachine')
    ..trackCreated(machinePayload, label: machinePayload.tag);

  final obs =
      StateMachineTemporalObserver.attach<int, int, int, int, _TaggedPayload>(
        machine,
        spec: TemporalSpec<int, int, int, int, _TaggedPayload>.invariant(
          'obsInvariant',
          holds: (_) => true,
        ),
      );
  machine.add(1);
  obs.dispose();
  await machine.dispose();

  tracker
    ..trackDisposed(machinePayload)
    ..trackDisposed(machine);

  // Also verify disposing and dropping an observer releases its spec closure,
  // and attaching to a disposed machine retains nothing.
  final droppedObsPayload = _TaggedPayload('obsDroppedSpecPayload');
  final droppedObs =
      StateMachineTemporalObserver.attach<int, int, int, int, _TaggedPayload>(
        machine,
        spec: TemporalSpec<int, int, int, int, _TaggedPayload>.invariant(
          'droppedObsInv',
          holds: (_) => droppedObsPayload.bytes.isNotEmpty,
        ),
      );
  tracker
    ..trackCreated(droppedObs, label: 'droppedObs')
    ..trackCreated(droppedObsPayload, label: droppedObsPayload.tag);
  droppedObs.dispose();
  tracker
    ..trackDisposed(droppedObs)
    ..trackDisposed(droppedObsPayload);

  return obs;
}

void _setupOverwriteProbe(
  DisposalLeakTracker tracker,
  _ShadowCapMachine machine,
  StateSelector<int?, Object?> selToken,
) {
  final cap1 = _TaggedPayload('capOld');
  final cap2 = _TaggedPayload('capNew');
  machine.registerCapability<_TaggedPayload>(cap1);
  machine.registerCapability<_TaggedPayload>(cap2);
  expect(identical(machine.capability<_TaggedPayload>(), cap2), isTrue);

  final shadow1 = _TaggedPayload('shadowOld');
  final shadow2 = _TaggedPayload('shadowNew');
  machine.shadowState = shadow1;
  machine.shadowState = shadow2;
  expect(identical(machine.shadowState, shadow2), isTrue);

  final overridePayload1 = _TaggedPayload('sigOld');
  final overrideSignal1 = MutableSignal<Object?>(overridePayload1);
  final overridePayload2 = _TaggedPayload('sigNew');
  final overrideSignal2 = MutableSignal<Object?>(overridePayload2);
  machine.overrideSelector(selToken, overrideSignal1.readOnly);
  machine.overrideSelector(selToken, overrideSignal2.readOnly);
  expect(
    identical(machine.state.selectBy(selToken).value, overridePayload2),
    isTrue,
  );

  tracker
    ..trackCreated(cap1, label: cap1.tag)
    ..trackCreated(shadow1, label: shadow1.tag)
    ..trackCreated(overridePayload1, label: overridePayload1.tag)
    ..trackDisposed(cap1)
    ..trackDisposed(shadow1)
    ..trackDisposed(overridePayload1);
}

StateMachineTemporalObserver<int, int, int, int, _TaggedPayload>
_setupRegistryOverwriteProbe(
  DisposalLeakTracker tracker,
  _PayloadMachine machine,
) {
  final oldPayload = _TaggedPayload('regOldSpec');
  final oldObs =
      StateMachineTemporalObserver.attach<int, int, int, int, _TaggedPayload>(
        machine,
        registerInRegistry: true,
        spec: TemporalSpec<int, int, int, int, _TaggedPayload>.invariant(
          'regOld',
          holds: (_) => oldPayload.bytes.isNotEmpty,
        ),
      );
  tracker
    ..trackCreated(oldObs, label: 'oldRegObs')
    ..trackCreated(oldPayload, label: oldPayload.tag);

  final newObs =
      StateMachineTemporalObserver.attach<int, int, int, int, _TaggedPayload>(
        machine,
        registerInRegistry: true,
        spec: TemporalSpec<int, int, int, int, _TaggedPayload>.invariant(
          'regNew',
          holds: (_) => true,
        ),
      );
  oldObs.dispose();
  tracker
    ..trackDisposed(oldObs)
    ..trackDisposed(oldPayload);
  return newObs;
}

Future<void> _setupExceptionTeardownProbe(DisposalLeakTracker tracker) async {
  final throwDispPayload = _TaggedPayload('throwDisposer');
  final siblingDispPayload = _TaggedPayload('siblingDisposer');
  final throwObsPayload = _TaggedPayload('throwObs');
  final siblingObsPayload = _TaggedPayload('siblingObs');
  final siblingObs = _ThrowingObserver(
    siblingObsPayload,
    throwOnDispose: false,
  );
  final throwingObs = _ThrowingObserver(throwObsPayload, throwOnDispose: true);

  final machine = _LeakMachine(
    initialState: 'boot',
    commandPayload: _TaggedPayload('exCmd'),
  );
  var siblingRan = 0;
  machine.registerDisposer(() {
    siblingRan += siblingDispPayload.tag.length;
  });
  machine.registerDisposer(() {
    throw StateError('disposer boom ${throwDispPayload.tag}');
  });
  machine.registerObserver(throwingObs);
  machine.registerObserver(siblingObs);
  await machine.init();
  await machine.dispose();
  expect(siblingRan, greaterThan(0));
  expect(siblingObs.disposals, 1);

  tracker
    ..trackCreated(throwDispPayload, label: throwDispPayload.tag)
    ..trackCreated(siblingDispPayload, label: siblingDispPayload.tag)
    ..trackCreated(throwObsPayload, label: throwObsPayload.tag)
    ..trackCreated(siblingObsPayload, label: siblingObsPayload.tag)
    ..trackDisposed(throwDispPayload)
    ..trackDisposed(siblingDispPayload)
    ..trackDisposed(throwObsPayload)
    ..trackDisposed(siblingObsPayload);

  // Inner .withTimeout(1h) must tear down when outer bindContext throws.
  final timeoutPayload = _TaggedPayload('innerTimeout');
  final tokenPayload = _TaggedPayload('outerThrowToken');
  final bindMachine = _ThrowingBindMachine(timeoutPayload, tokenPayload);
  await bindMachine.init();
  await bindMachine.addCompletable(1);
  expect(bindMachine.errors, hasLength(1));
  await bindMachine.dispose();

  tracker
    ..trackCreated(timeoutPayload, label: timeoutPayload.tag)
    ..trackCreated(tokenPayload, label: tokenPayload.tag)
    ..trackDisposed(timeoutPayload)
    ..trackDisposed(tokenPayload);

  // Observer attach rolling back when registerObserver throws synchronously.
  final failHost = _ThrowingRegisterMachine();
  await failHost.init();
  final failSpecPayload = _TaggedPayload('failRegisterSpec');
  tracker.trackCreated(failSpecPayload, label: failSpecPayload.tag);
  expect(
    () =>
        StateMachineTemporalObserver.attach<int, int, int, int, _TaggedPayload>(
          failHost,
          registerInRegistry: true,
          spec: TemporalSpec<int, int, int, int, _TaggedPayload>.invariant(
            'alwaysOkRollback',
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
  // Also verify throwing inside onTemporalViolation leaves machine intact and
  // detaches cleanly.
  final violationHost = _PayloadMachine();
  await violationHost.init();
  final obsViolation =
      StateMachineTemporalObserver.attach<int, int, int, int, _TaggedPayload>(
        violationHost,
        registerInRegistry: true,
        spec: TemporalSpec<int, int, int, int, _TaggedPayload>.invariant(
          'failOnCreate',
          holds: (_) => false,
        ),
        onTemporalViolation: (v, _) => throw v,
      );
  obsViolation.dispose();
  await violationHost.dispose();
  tracker.trackDisposed(failSpecPayload);
  await failHost.dispose();
}

void _setupNonLifoListeners(
  DisposalLeakTracker tracker,
  _PayloadMachine machine,
  List<int> seenB,
) {
  _addDisposedListeners(tracker, machine);
  _addSurvivingListener(machine, seenB);
}

void _setupLateAttachAfterDisposal(
  DisposalLeakTracker tracker,
  _PayloadMachine disposedMachine,
) {
  final lateCap = _TaggedPayload('lateCap');
  final lateObsPayload = _TaggedPayload('lateObs');
  final lateObs = _PayloadObserver(lateObsPayload);
  final lateDisposer = _TaggedPayload('lateDisposer');
  final lateListen = _TaggedPayload('lateListen');
  final lateStream = _TaggedPayload('lateStream');
  final lateChannel = _TaggedPayload('lateChannel');
  final lateExtTap = _TaggedPayload('lateExtTap');
  final lateSpecPayload = _TaggedPayload('lateSpec');

  disposedMachine.registerCapability<_TaggedPayload>(lateCap);
  expect(disposedMachine.capability<_TaggedPayload>(), isNull);
  disposedMachine.registerObserver(lateObs);
  disposedMachine.registerDisposer(() => lateDisposer.tag);
  final offListen = disposedMachine.state.listen((_) => lateListen.tag);
  final subStream = disposedMachine.state.stream.listen((_) => lateStream.tag);
  final offTap = attachMachineChannelTap(
    disposedMachine,
    onTransition: (_) => lateChannel.tag,
    onNotification: (_) => lateChannel.tag,
  );
  final offExt = attachExternalNotificationTap<_TaggedPayload>(
    disposedMachine,
    (_) => lateExtTap.tag,
  );
  disposedMachine.startPeriodicEvent(const Duration(milliseconds: 5));
  final lateTemporalObs =
      StateMachineTemporalObserver.attach<int, int, int, int, _TaggedPayload>(
        disposedMachine,
        registerInRegistry: true,
        spec: TemporalSpec<int, int, int, int, _TaggedPayload>.invariant(
          'lateInv',
          holds: (_) => lateSpecPayload.bytes.isNotEmpty,
        ),
      );
  lateTemporalObs.dispose();
  offListen();
  unawaited(subStream.cancel());
  offTap();
  offExt();

  tracker
    ..trackCreated(lateCap, label: lateCap.tag)
    ..trackCreated(lateObs, label: 'lateObs')
    ..trackCreated(lateObsPayload, label: lateObsPayload.tag)
    ..trackCreated(lateDisposer, label: lateDisposer.tag)
    ..trackCreated(lateListen, label: lateListen.tag)
    ..trackCreated(lateStream, label: lateStream.tag)
    ..trackCreated(lateChannel, label: lateChannel.tag)
    ..trackCreated(lateExtTap, label: lateExtTap.tag)
    ..trackCreated(lateSpecPayload, label: lateSpecPayload.tag)
    ..trackDisposed(lateCap)
    ..trackDisposed(lateObs)
    ..trackDisposed(lateObsPayload)
    ..trackDisposed(lateDisposer)
    ..trackDisposed(lateListen)
    ..trackDisposed(lateStream)
    ..trackDisposed(lateChannel)
    ..trackDisposed(lateExtTap)
    ..trackDisposed(lateSpecPayload);
}

Future<
  StateMachineTemporalObserver<
    Object?,
    Object?,
    _LeakEvent,
    _TaggedPayload,
    _TaggedPayload
  >
>
_setupRingBufferAndDebounceEviction(
  DisposalLeakTracker tracker,
  _LeakMachine machine,
) async {
  final obs =
      StateMachineTemporalObserver.attach<
        Object?,
        Object?,
        _LeakEvent,
        _TaggedPayload,
        _TaggedPayload
      >(
        machine,
        spec:
            TemporalSpec<
              Object?,
              Object?,
              _LeakEvent,
              _TaggedPayload,
              _TaggedPayload
            >.invariant('ringHistory', maxTraceHistory: 8, holds: (_) => true),
      );

  for (var i = 0; i < 60; i++) {
    final p = _TaggedPayload('ring_$i');
    await machine.addCompletable(_SetStateEv(p));
    machine.onExternalEvent(p);
    if (i < 48) {
      tracker
        ..trackCreated(p, label: p.tag)
        ..trackDisposed(p);
    }
  }
  expect(obs.monitor.trace.length, lessThanOrEqualTo(8));

  for (var i = 0; i < 30; i++) {
    final dp = _TaggedPayload('deb_$i');
    if (i < 29) {
      unawaited(machine.addCompletable(_DebounceEv(dp)));
      if (i < 20) {
        tracker
          ..trackCreated(dp, label: dp.tag)
          ..trackDisposed(dp);
      }
    } else {
      await machine.addCompletable(_DebounceEv(dp));
    }
  }
  return obs;
}

void main() {
  setUp(() => TemporalRegistry.enabled = true);
  tearDown(() => TemporalRegistry.enabled = false);

  group('dangular_state_machine memory leak hunting', () {
    test('Probe 1a: long-lived parentCancelToken releases disposed initialized '
        'and uninitialized child machines', () async {
      final tracker = DisposalLeakTracker();
      final parentSource = CancelSource();

      await _setupChildMachineChurn(tracker, parentSource.token);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
      parentSource.dispose();
    });

    test('Probe 1b: ephemeral StateSelector objects and transient jobs collect '
        'while maxGrowth remains 0', () async {
      final tracker = DisposalLeakTracker();
      final machine = _PayloadMachine();
      await machine.init();

      final c1 = machine.state.selectBy(_constPlusTenSelector);
      final c2 = machine.state.selectBy(_constPlusTenSelector);
      final s1 = machine.state.selectBy(_staticPlusTwentySelector);
      final s2 = machine.state.selectBy(_staticPlusTwentySelector);
      expect(identical(c1, c2), isTrue);
      expect(identical(s1, s2), isTrue);
      expect(c1.value, 10);
      expect(s1.value, 20);

      _setupEphemeralSelectors(tracker, machine);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      expect(
        identical(machine.state.selectBy(_constPlusTenSelector), c1),
        isTrue,
      );
      expect(
        identical(machine.state.selectBy(_staticPlusTwentySelector), s1),
        isTrue,
      );
      await machine.dispose();

      final cmdPayload = _TaggedPayload('liveRootCmd');
      final liveMachine = _LeakMachine(
        initialState: 'boot',
        commandPayload: cmdPayload,
      );
      await liveMachine.init();
      await _setupTransientChurnOnLiveMachine(tracker, liveMachine);

      final transientReport = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(
        transientReport.hasLeaks,
        isFalse,
        reason: transientReport.formatSummary(),
      );
      expect(transientReport.finalizedCount, transientReport.createdCount);
      expect(liveMachine.isDisposed, isFalse);
      await liveMachine.dispose();

      final retentionReport =
          await memoryRetentionPropertyTest<_SmChurnHarness>(
            generator: TemporalGenerator<_SmChurnHarness>(
              name: 'SmRepeatedChildChurn',
              create: (_, _) => _SmChurnHarness(),
              dispose: (h) => h.dispose(),
              actions: [PbtAction.sync('churnCycle', (h) => h.churnCycle())],
            ),
            measure: (h) => h.countAliveRefs(),
            metricName: 'aliveSmRefs',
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
    });

    test('Probe 2: held disposed CommandStateMachine shell and observer '
        'handle release retained graphs', () async {
      final tracker = DisposalLeakTracker();
      final retainedShell = await _setupDisposedRetainedShell(tracker);

      final shellReport = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(
        shellReport.hasLeaks,
        isFalse,
        reason: shellReport.formatSummary(),
      );
      expect(shellReport.finalizedCount, shellReport.createdCount);
      expect(retainedShell.isDisposed, isTrue);

      final obs = await _setupObserverDetachesMachine(tracker);
      final obsReport = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(obsReport.hasLeaks, isFalse, reason: obsReport.formatSummary());
      expect(obsReport.finalizedCount, obsReport.createdCount);
      expect(obs.isDisposed, isTrue);
    });

    test('Probe 3: capability, shadow state, selector override, and registry '
        'overwrites release replaced objects', () async {
      final tracker = DisposalLeakTracker();
      final machine = _ShadowCapMachine();
      await machine.init();
      final selToken = StateSelector<int?, Object?>(
        (s) => s.map((v) => v ?? 0),
      );

      _setupOverwriteProbe(tracker, machine, selToken);
      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
      await machine.dispose();

      final regMachine = _PayloadMachine();
      await regMachine.init();
      final newObs = _setupRegistryOverwriteProbe(tracker, regMachine);
      final regReport = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(regReport.hasLeaks, isFalse, reason: regReport.formatSummary());
      expect(regReport.finalizedCount, regReport.createdCount);
      expect(
        TemporalRegistry.monitorOf<dynamic, dynamic, dynamic, dynamic, dynamic>(
          regMachine,
        ),
        same(newObs.monitor),
      );
      newObs.dispose();
      await regMachine.dispose();
    });

    test('Probe 4: exceptions during dispose, bindContext, and onCreate '
        'complete remaining cleanups without leaks', () async {
      final tracker = DisposalLeakTracker();
      await _setupExceptionTeardownProbe(tracker);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
    });

    test('Probe 5: out-of-order temporal, external tap, and listener '
        'detaches release callbacks while siblings stay active', () async {
      final tracker = DisposalLeakTracker();
      final machine = _PayloadMachine();
      await machine.init();

      final obsB = _setupOutOfOrderTemporalTap(tracker, machine);
      final (detachB, seenB) = _setupOutOfOrderExternalTap(tracker, machine);
      final listenerValues = <int>[];
      _setupNonLifoListeners(tracker, machine, listenerValues);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);

      final survivingPayload = _TaggedPayload('stillAlive');
      machine.emitExternalNotification(survivingPayload);
      expect(seenB, ['stillAlive']);
      machine.add(7);
      await Future<void>.delayed(Duration.zero);
      expect(listenerValues, isNotEmpty);

      detachB();
      obsB.dispose();
      await machine.dispose();
    });

    test('Probe 6: late attach of capabilities, observers, listeners, taps, '
        'and timers after disposal retains nothing', () async {
      final tracker = DisposalLeakTracker();
      final disposedMachine = _PayloadMachine();
      await disposedMachine.init();
      await disposedMachine.dispose();

      _setupLateAttachAfterDisposal(tracker, disposedMachine);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
      expect(disposedMachine.isDisposed, isTrue);
    });

    test('Probe 7: steady-state observer ring-buffer and debounce eviction '
        'collect overwritten payloads', () async {
      final tracker = DisposalLeakTracker();
      final machine = _LeakMachine(
        initialState: 'boot',
        commandPayload: _TaggedPayload('ringRootCmd'),
      );
      await machine.init();

      final obs = await _setupRingBufferAndDebounceEviction(tracker, machine);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(report.finalizedCount, report.createdCount);
      expect(machine.isDisposed, isFalse);

      obs.dispose();
      await machine.dispose();
    });
  });

  group('Supervisor lifecycle 7-probe memory leak checks', () {
    test(
      'Probe S1: repeated transitions, failed rollbacks, reboots, and '
      'fromSignal disposals collect all retired child machines and payloads',
      () async {
        final tracker = DisposalLeakTracker();
        await _runSupervisedLifecycleChurn(tracker);

        final report = await tracker.collectLeaks(
          autoConnectVmService: false,
          gcCycles: 3,
        );
        expect(report.hasLeaks, isFalse, reason: report.formatSummary());
        expect(report.finalizedCount, report.createdCount);
      },
    );
  });

  group('Coordination & CommandPlan memory leak checks', () {
    test('Probe C1: CoordinationTemporalObserver detaches machine and runPlan '
        'ensure/cancel churn collects retired payloads', () async {
      final tracker = DisposalLeakTracker();
      final obs = await _setupCoordinationObserverDetachesMachine(tracker);
      final detachReport = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(
        detachReport.hasLeaks,
        isFalse,
        reason: detachReport.formatSummary(),
      );
      expect(detachReport.finalizedCount, detachReport.createdCount);
      expect(obs.isDisposed, isTrue);

      final liveMachine = _PlanLeakMachine();
      await liveMachine.init();
      await _runPlanChurnOnLiveMachine(tracker, liveMachine);
      final churnReport = await tracker.collectLeaks(
        autoConnectVmService: false,
        gcCycles: 3,
      );
      expect(
        churnReport.hasLeaks,
        isFalse,
        reason: churnReport.formatSummary(),
      );
      expect(churnReport.finalizedCount, churnReport.createdCount);
      await liveMachine.dispose();
    });
  });
}

final class _PlanLeakEv {
  const _PlanLeakEv(this.payload);
  final _TaggedPayload payload;
}

final class _PlanLeakCmd extends Command<Object?, _PlanLeakEv> {
  @override
  Type get eventType => _PlanLeakEv;
  @override
  void execute(CommandContext<Object?, _PlanLeakEv> context) {
    context.emit(context.event.payload.tag);
  }
}

final class _PlanLeakMachine extends CommandStateMachine<Object?, Object> {
  _PlanLeakMachine() : super(initialState: 'init') {
    on(_PlanLeakCmd(), dispatch: DispatchPolicy.onLane(lane));
    onPlan<CommandPlan<Object?, Object>>(
      (plan) => plan,
      dispatch: DispatchPolicy.onLane(lane),
    );
  }

  final lane = CommandLane('plan_leak');
}

Future<CoordinationTemporalObserver> _setupCoordinationObserverDetachesMachine(
  DisposalLeakTracker tracker,
) async {
  final cmdPayload = _TaggedPayload('coordObsCmd');
  final machine = _LeakMachine(
    initialState: 'boot',
    commandPayload: cmdPayload,
  );
  await machine.init();
  final observer = CoordinationTemporalObserver.attach(
    machine,
    includeLiveness: true,
  );
  tracker
    ..trackCreated(machine, label: 'coordObsMachine')
    ..trackCreated(cmdPayload, label: 'coordObsCmd');

  final stepPayload = _TaggedPayload('coordObsStep');
  await machine.runPlan(
    CommandPlan<Object?, _LeakEvent>.dispatch(_SetStateEv(stepPayload))
        .recover((_, _, _) => const CommandPlan.empty())
        .ensure(const CommandPlan.empty()),
  );

  observer.dispose();
  await machine.dispose();
  tracker
    ..trackDisposed(machine)
    ..trackDisposed(cmdPayload);
  return observer;
}

Future<void> _runPlanChurnOnLiveMachine(
  DisposalLeakTracker tracker,
  _PlanLeakMachine machine,
) async {
  for (var i = 0; i < 10; i++) {
    final payload = _TaggedPayload('planChurn_$i');
    final cleanupPayload = _TaggedPayload('planCleanup_$i');
    tracker
      ..trackCreated(payload, label: payload.tag)
      ..trackCreated(cleanupPayload, label: cleanupPayload.tag);
    if (i.isEven) {
      await machine.runPlan(
        CommandPlan<Object?, Object>.dispatch(
          _PlanLeakEv(payload),
        ).ensure(CommandPlan.dispatch(_PlanLeakEv(cleanupPayload))),
      );
    } else {
      final cancel = CancelSource();
      final gate = Completer<void>();
      final future = machine.runPlan(
        CommandPlan.awaitEffect<Object?, Object, void>((_) {
          // Reference payload inside effect closure until cancelled.
          payload.bytes.length;
          return gate.future;
        }).ensure(CommandPlan.dispatch(_PlanLeakEv(cleanupPayload))),
        cancelToken: cancel.token,
      );
      await Future<void>.delayed(Duration.zero);
      cancel.cancel(const ExternalCancelReason('churn'));
      await future;
      gate.complete();
      cancel.dispose();
    }
    tracker
      ..trackDisposed(payload)
      ..trackDisposed(cleanupPayload);
  }
  // Overwrite last emitted string cleanly so machine retains zero payloads.
  await machine.addCompletable(_PlanLeakEv(_TaggedPayload('final')));
}

Future<void> _runSupervisedLifecycleChurn(DisposalLeakTracker tracker) async {
  final plan = SupervisorPlan<int>(
    initial: 0,
    transitions: {
      0: {1},
      1: {0},
    },
  );
  final keySignal = MutableSignal<int>(0);
  var seq = 0;
  var failNext = false;

  final supervisor =
      StateMachineSupervisor<int, Object?, _LeakEvent>.fromSignal(
        keySignal: keySignal.readOnly,
        plan: plan,
        create: (key, token) {
          final idx = seq++;
          final cmdPayload = _TaggedPayload('supChildCmd_$idx');
          final child = _LeakMachine(
            initialState: 'boot_${key}_$idx',
            parentCancelToken: token,
            commandPayload: cmdPayload,
            failInit: failNext,
          );
          tracker
            ..trackCreated(cmdPayload, label: cmdPayload.tag)
            ..trackCreated(child, label: 'supChild_$idx')
            ..trackDisposed(cmdPayload)
            ..trackDisposed(child);
          return child;
        },
      );

  tracker.trackCreated(supervisor, label: 'smSupervisor');
  await supervisor.init();

  for (var i = 0; i < 6; i++) {
    keySignal.value = i.isEven ? 1 : 0;
    await supervisor.settled;
    await supervisor.reboot();
  }

  // Trigger failed incoming init rollback with disposeBeforeCreate: false.
  failNext = true;
  try {
    await supervisor.transitionTo(supervisor.currentKey == 0 ? 1 : 0);
  } on StateError {
    /* Expected rollback failure. */
  }
  failNext = false;

  await supervisor.dispose();
  keySignal.dispose();
  tracker.trackDisposed(supervisor);

  // Also test disposeBeforeCreate: true with failed incoming init + reboot.
  var failExclusive = false;
  final exclusiveSupervisor = StateMachineSupervisor<int, Object?, _LeakEvent>(
    plan: plan,
    disposeBeforeCreate: true,
    create: (key, token) {
      final idx = seq++;
      final cmdPayload = _TaggedPayload('supExclCmd_$idx');
      final child = _LeakMachine(
        initialState: 'excl_${key}_$idx',
        parentCancelToken: token,
        commandPayload: cmdPayload,
        failInit: failExclusive,
      );
      tracker
        ..trackCreated(cmdPayload, label: cmdPayload.tag)
        ..trackCreated(child, label: 'supExcl_$idx')
        ..trackDisposed(cmdPayload)
        ..trackDisposed(child);
      return child;
    },
  );

  tracker.trackCreated(exclusiveSupervisor, label: 'smExclusiveSupervisor');
  await exclusiveSupervisor.init();
  await exclusiveSupervisor.transitionTo(1);

  failExclusive = true;
  try {
    await exclusiveSupervisor.transitionTo(0);
  } on StateError {
    /* Expected exclusive teardown failure. */
  }
  failExclusive = false;

  await exclusiveSupervisor.reboot();
  await exclusiveSupervisor.dispose();
  tracker.trackDisposed(exclusiveSupervisor);
}
