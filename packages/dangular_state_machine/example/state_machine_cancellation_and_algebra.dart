// Pure-Dart sync machine demonstrating CommandAlgebra combinators
// (focusState, contramapEvent, withPolicy, withTimeout), SignalCancelBridge,
// parentCancelToken propagation, ShadowStateMixin, and PeriodicEventMixin.
import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';

/// Focused sub-state owned by the reusable sync command.
final class SyncSlice {
  /// Creates a [SyncSlice].
  const SyncSlice({this.syncedCount = 0, this.lastItem = ''});

  /// Number of successful sync completions.
  final int syncedCount;

  /// Label of the last synced payload.
  final String lastItem;
}

/// Root state composed around [SyncSlice] and streaming feed state.
final class LiveSyncState {
  /// Creates a [LiveSyncState].
  const LiveSyncState({
    this.sync = const SyncSlice(),
    this.feedItems = const <String>[],
    this.heartbeats = 0,
    this.status = 'ready',
  });

  /// Focused sync slice edited via `Command.focusState`.
  final SyncSlice sync;

  /// Items ingested via `emit.onEach` before `isOffline` cancels the stream.
  final List<String> feedItems;

  /// Periodic heartbeats emitted by [PeriodicEventMixin].
  final int heartbeats;

  /// Human-readable status banner.
  final String status;

  /// Returns an updated copy of this state.
  LiveSyncState copyWith({
    SyncSlice? sync,
    List<String>? feedItems,
    int? heartbeats,
    String? status,
  }) => LiveSyncState(
    sync: sync ?? this.sync,
    feedItems: feedItems ?? this.feedItems,
    heartbeats: heartbeats ?? this.heartbeats,
    status: status ?? this.status,
  );

  @override
  String toString() =>
      'LiveSyncState(synced=${sync.syncedCount}, last=${sync.lastItem}, '
      'feed=${feedItems.length}, heartbeats=$heartbeats, status=$status)';
}

/// Base event dispatched to [LiveSyncStateMachine].
sealed class LiveSyncEvent {
  const LiveSyncEvent();
}

/// Payload passed into the reusable `Command<SyncSlice, SyncRequest>`.
final class SyncRequest {
  /// Creates a [SyncRequest].
  const SyncRequest(this.item, this.delay, {this.onCancelReason});

  /// Item identifier.
  final String item;

  /// Simulated async work duration.
  final Duration delay;

  /// Optional callback receiving the [CancelReason] on cancellation or
  /// timeout.
  final void Function(CancelReason? reason)? onCancelReason;
}

/// Outer event adapted with [CommandAlgebra.contramapEvent].
final class RunSync extends LiveSyncEvent {
  /// Creates a [RunSync] event.
  const RunSync(this.request);

  /// Wrapped inner request.
  final SyncRequest request;
}

/// Starts listening to [stream] while [LiveSyncStateMachine.isOffline] stays
/// false.
final class StartFeed extends LiveSyncEvent {
  /// Creates a [StartFeed] event.
  const StartFeed(this.stream, {this.started, this.onDetached});

  /// Broadcast feed stream.
  final Stream<String> stream;

  /// Completed once subscription attaches.
  final Completer<void>? started;

  /// Called when the offline [SignalCancelBridge] detaches the stream.
  final void Function(CancelReason? reason)? onDetached;
}

/// Updates the status label synchronously.
final class SetStatus extends LiveSyncEvent {
  /// Creates a [SetStatus] event.
  const SetStatus(this.status);

  /// Next status label.
  final String status;
}

/// Increments periodic heartbeat counter.
final class HeartbeatTick extends LiveSyncEvent {
  /// Creates a [HeartbeatTick] event.
  const HeartbeatTick();
}

final class _InnerSyncCommand extends Command<SyncSlice, SyncRequest> {
  @override
  Future<void> execute(CommandContext<SyncSlice, SyncRequest> context) async {
    final cursor = context.capability<ShadowStateAccess<int>>();
    final done = Completer<void>();
    final timer = Timer(context.event.delay, () {
      if (!done.isCompleted) done.complete();
    });
    final detach = context.cancelToken.addListener(() {
      timer.cancel();
      context.event.onCancelReason?.call(context.cancelToken.reason);
      if (!done.isCompleted) done.complete();
    });
    await done.future;
    detach();
    if (context.cancelToken.isCancelled) return;
    if (cursor != null) {
      cursor.shadowState = cursor.shadowState + 1;
    }
    context.emit(
      SyncSlice(
        syncedCount: context.currentState.syncedCount + 1,
        lastItem: context.event.item,
      ),
    );
  }
}

final class _StartFeedCommand extends Command<LiveSyncState, StartFeed> {
  _StartFeedCommand(this.isOffline);
  final Signal<bool> isOffline;

  @override
  CommandPolicy get policy => const CommandPolicy.concurrent();

  @override
  Future<void> execute(CommandContext<LiveSyncState, StartFeed> context) async {
    final offlineToken = isOffline.toCancelToken();
    final scoped = context.withCancel(offlineToken);
    final detachLog = offlineToken.addListener(() {
      context.event.onDetached?.call(offlineToken.reason);
    });
    context.event.started?.complete();
    try {
      await scoped.emit.onEach<String>(
        context.event.stream,
        onData: (String item) {
          scoped.update(
            (LiveSyncState s) =>
                s.copyWith(feedItems: <String>[...s.feedItems, item]),
          );
        },
      );
    } finally {
      detachLog();
    }
  }
}

final class _SetStatusCommand extends Command<LiveSyncState, SetStatus> {
  @override
  void execute(CommandContext<LiveSyncState, SetStatus> context) {
    context.update(
      (LiveSyncState s) => s.copyWith(status: context.event.status),
    );
  }
}

final class _HeartbeatCommand extends Command<LiveSyncState, HeartbeatTick> {
  @override
  void execute(CommandContext<LiveSyncState, HeartbeatTick> context) {
    context.update(
      (LiveSyncState s) => s.copyWith(heartbeats: s.heartbeats + 1),
    );
  }
}

/// Sync machine demonstrating CommandAlgebra, SignalCancelBridge,
/// parentCancelToken, ShadowStateMixin, and PeriodicEventMixin.
final class LiveSyncStateMachine
    extends CommandStateMachine<LiveSyncState, LiveSyncEvent>
    with
        ShadowStateMixin<int, LiveSyncState, LiveSyncEvent>,
        PeriodicEventMixin<LiveSyncState, LiveSyncEvent> {
  /// Creates a [LiveSyncStateMachine] linked to [parentCancelToken].
  LiveSyncStateMachine({super.parentCancelToken})
    : super(initialState: const LiveSyncState()) {
    shadowState = 0;

    on(
      _InnerSyncCommand()
          .focusState<LiveSyncState>(
            get: (LiveSyncState s) => s.sync,
            set: (LiveSyncState s, SyncSlice next) => s.copyWith(sync: next),
          )
          .contramapEvent<RunSync>((RunSync e) => e.request)
          .withPolicy(const CommandPolicy.droppable())
          .withTimeout(const Duration(milliseconds: 25)),
    );
    on(_StartFeedCommand(_offlineSignal.readOnly));
    on(_SetStatusCommand());
    on(_HeartbeatCommand());

    registerDisposer(_offlineSignal.dispose);
  }

  final MutableSignal<bool> _offlineSignal = MutableSignal<bool>(
    false,
    debugLabel: 'isOffline',
  );

  /// Signal bridged into stream cancellation via [SignalCancelBridge].
  MutableSignal<bool> get isOffline => _offlineSignal;

  @override
  LiveSyncEvent periodicEvent() => const HeartbeatTick();
}

Future<void> main() async {
  final sessionSource = CancelSource();
  final machine = LiveSyncStateMachine(parentCancelToken: sessionSource.token);
  await machine.init();

  // 1. Fast sync succeeds under the composed 25ms `.withTimeout` deadline.
  await machine.addCompletable(
    const RunSync(SyncRequest('profile', Duration(milliseconds: 5))),
  );
  if (machine.state.value.sync.syncedCount != 1 ||
      machine.state.value.sync.lastItem != 'profile' ||
      machine.shadowState != 1) {
    throw StateError('Fast composed sync failed: ${machine.state.value}');
  }

  // 2. Slow sync hits TimedOutCancelReason without stalling the machine.
  CancelReason? timedOutReason;
  await machine.addCompletable(
    RunSync(
      SyncRequest(
        'huge-export',
        const Duration(milliseconds: 90),
        onCancelReason: (CancelReason? reason) => timedOutReason = reason,
      ),
    ),
  );
  if (timedOutReason is! TimedOutCancelReason ||
      machine.state.value.sync.syncedCount != 1) {
    throw StateError('Expected TimedOutCancelReason, got: $timedOutReason');
  }

  // 3. `SignalCancelBridge` cancels scoped `onEach` stream when `isOffline`
  //    turns true, leaving the outer machine operational.
  final feed = StreamController<String>.broadcast();
  final feedStarted = Completer<void>();
  CancelReason? offlineReason;
  final feedDone = machine.addCompletable(
    StartFeed(
      feed.stream,
      started: feedStarted,
      onDetached: (CancelReason? reason) => offlineReason = reason,
    ),
  );
  await feedStarted.future;
  feed.add('tick-1');
  feed.add('tick-2');
  await Future<void>.delayed(Duration.zero);

  machine.isOffline.value = true;
  await feedDone;
  feed.add('ignored-after-offline');
  await Future<void>.delayed(Duration.zero);

  // Outer machine still accepts commands cleanly after scoped stream cancel.
  await machine.addCompletable(const SetStatus('offline-paused'));
  if (offlineReason is! SignalCancelReason ||
      machine.state.value.feedItems.join(',') != 'tick-1,tick-2' ||
      machine.state.value.status != 'offline-paused') {
    throw StateError('SignalCancelBridge check failed: ${machine.state.value}');
  }

  // 4. PeriodicEventMixin emits heartbeats until parentCancelToken cancels.
  machine.startPeriodicEvent(const Duration(milliseconds: 5));
  await Future<void>.delayed(const Duration(milliseconds: 25));
  final beatsBeforeCancel = machine.state.value.heartbeats;
  if (beatsBeforeCancel == 0) {
    throw StateError('Expected periodic heartbeats before cancel');
  }

  sessionSource.cancel(const ExternalCancelReason('session-ended'));
  await Future<void>.delayed(const Duration(milliseconds: 20));
  if (!machine.cancelToken.isCancelled ||
      machine.state.value.heartbeats != beatsBeforeCancel) {
    throw StateError('Parent cancel failed to halt periodic ticks cleanly');
  }

  print('Final state: ${machine.state.value}');
  print('Shadow cursor: ${machine.shadowState}');
  print('Timeout reason: $timedOutReason');
  print('Offline reason: $offlineReason');

  await feed.close();
  await machine.dispose();
  sessionSource.dispose();
}
