import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';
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
final _seqLane = ExecutionLane('leak_seq');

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
  EventPolicy get policy => const EventPolicy.sequential();

  @override
  Future<void> execute(CommandContext<Object?, _SeqEv> context) async {
    await Future<void>.value();
    if (context.cancelToken.isCancelled) return;
    context.emit(context.event.payload.tag);
  }
}

final class _RestartCmd extends Command<Object?, _RestartEv> {
  @override
  EventPolicy get policy => const EventPolicy.restartable();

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
  EventPolicy get policy => const EventPolicy.droppable();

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
  EventPolicy get policy =>
      const EventPolicy.debounceSequential(Duration(milliseconds: 5));

  @override
  void execute(CommandContext<Object?, _DebounceEv> context) {
    context.emit(context.event.payload.tag);
  }
}

final class _GroupCmd extends Command<Object?, _GroupEv> {
  @override
  EventPolicy get policy => const EventPolicy.concurrent();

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
  EventPolicy get policy => const EventPolicy.concurrent();

  @override
  Future<void> execute(CommandContext<Object?, _TimeoutEv> context) async {
    await context.event.gate.future;
    if (context.cancelToken.isCancelled) return;
    context.emit(context.event.payload.tag);
  }
}

final class _StreamCmd extends Command<Object?, _StreamEv> {
  @override
  EventPolicy get policy => const EventPolicy.concurrent();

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
  }) {
    on(
      _PayloadCommand(commandPayload),
      coordination: CommandCoordination(lane: _seqLane),
    );
    on(_SeqCmd(), coordination: CommandCoordination(lane: _seqLane));
    on(_RestartCmd());
    on(_DropCmd());
    on(_DebounceCmd());
    on(_GroupCmd(), cancelGroups: [_workGroup]);
    on(_CancelGroupCmd(), cancelsGroups: [_workGroup]);
    on(
      _AfterLaneCmd(),
      coordination: CommandCoordination(afterLanes: {_seqLane}),
    );
    on(_TimeoutInnerCmd().withTimeout(const Duration(hours: 1)));
    on(_StreamCmd());
    on(_PeriodicCmd());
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

final class _PayloadMachine extends CommandStateMachine<int, int>
    with ExternalChannelMixin<int, _TaggedPayload, int, int> {
  _PayloadMachine() : super(initialState: 0) {
    on(_IncCmd(this));
  }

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
    ..registerCapability<_TaggedPayload>(machinePayload)
    ..init();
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

void main() {
  group('dangular_state_machine memory leak hunting', () {
    test('out-of-order temporal and external taps detach cleanly without '
        'retaining disposed callbacks', () async {
      final tracker = DisposalLeakTracker();
      final machine = _PayloadMachine()..init();

      final obsB = _setupOutOfOrderTemporalTap(tracker, machine);
      final (detachB, seenB) = _setupOutOfOrderExternalTap(tracker, machine);

      final report = await tracker.collectLeaks(gcCycles: 3);
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());

      // Surviving tap B must still be connected and functional.
      final survivingPayload = _TaggedPayload('stillAlive');
      machine.emitExternalNotification(survivingPayload);
      expect(seenB, ['stillAlive']);

      detachB();
      obsB.dispose();
      await machine.dispose();
    });

    test('ephemeral StateSelector objects collect while const and static '
        'selectors remain identically cached', () async {
      final tracker = DisposalLeakTracker();
      final machine = _PayloadMachine()..init();

      final c1 = machine.state.selectBy(_constPlusTenSelector);
      final c2 = machine.state.selectBy(_constPlusTenSelector);
      final s1 = machine.state.selectBy(_staticPlusTwentySelector);
      final s2 = machine.state.selectBy(_staticPlusTwentySelector);
      expect(identical(c1, c2), isTrue);
      expect(identical(s1, s2), isTrue);
      expect(c1.value, 10);
      expect(s1.value, 20);

      _setupEphemeralSelectors(tracker, machine);

      final report = await tracker.collectLeaks(gcCycles: 3);
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());

      expect(
        identical(machine.state.selectBy(_constPlusTenSelector), c1),
        isTrue,
      );
      expect(
        identical(machine.state.selectBy(_staticPlusTwentySelector), s1),
        isTrue,
      );
      await machine.dispose();
    });

    test('disposed CommandStateMachine shell releases commands, slots, '
        'capabilities, observers, hung futures, and batch payloads', () async {
      final tracker = DisposalLeakTracker();
      final retainedShell = await _setupDisposedRetainedShell(tracker);

      final report = await tracker.collectLeaks(gcCycles: 3);
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(retainedShell.isDisposed, isTrue);
    });

    test('long-lived parentCancelToken releases disposed initialized and '
        'uninitialized child machines', () async {
      final tracker = DisposalLeakTracker();
      final parentSource = CancelSource();

      await _setupChildMachineChurn(tracker, parentSource.token);

      final report = await tracker.collectLeaks(gcCycles: 3);
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      parentSource.dispose();
    });

    test('long-lived machine collects transient jobs, cancelled subscriptions, '
        'unregistered observers, and event payloads', () async {
      final tracker = DisposalLeakTracker();
      final cmdPayload = _TaggedPayload('liveRootCmd');
      final machine = _LeakMachine(
        initialState: 'boot',
        commandPayload: cmdPayload,
      );
      await machine.init();

      await _setupTransientChurnOnLiveMachine(tracker, machine);

      final report = await tracker.collectLeaks(gcCycles: 3);
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(machine.isDisposed, isFalse);
      await machine.dispose();
    });

    test('disposed StateMachineTemporalObserver handle does not retain '
        'disposed machine', () async {
      final tracker = DisposalLeakTracker();
      final obs = await _setupObserverDetachesMachine(tracker);

      final report = await tracker.collectLeaks(gcCycles: 3);
      expect(report.hasLeaks, isFalse, reason: report.formatSummary());
      expect(obs.isDisposed, isTrue);
    });
  });
}
