// Pure-Dart media player state machine showcasing ExecutionLane ordering,
// CancelGroup barriers, EventPolicy concurrency modes, and CommandObserver.
import 'dart:async';

import 'package:dangular_state_machine/dangular_state_machine.dart';

/// Immutable snapshot of [MediaPlayerStateMachine].
final class MediaPlayerState {
  /// Creates a [MediaPlayerState].
  const MediaPlayerState({
    this.initialized = false,
    this.trackId = '',
    this.positionMs = 0,
    this.bufferedChunks = 0,
    this.rebootCount = 0,
  });

  /// Whether hardware initialization completed.
  final bool initialized;

  /// Active track identifier, or empty before load / after reboot.
  final String trackId;

  /// Current playback offset in milliseconds.
  final int positionMs;

  /// Completed offline buffer chunks.
  final int bufferedChunks;

  /// Completed reboot cycles.
  final int rebootCount;

  /// Returns an updated copy of this state.
  MediaPlayerState copyWith({
    bool? initialized,
    String? trackId,
    int? positionMs,
    int? bufferedChunks,
    int? rebootCount,
  }) => MediaPlayerState(
    initialized: initialized ?? this.initialized,
    trackId: trackId ?? this.trackId,
    positionMs: positionMs ?? this.positionMs,
    bufferedChunks: bufferedChunks ?? this.bufferedChunks,
    rebootCount: rebootCount ?? this.rebootCount,
  );

  @override
  String toString() =>
      'MediaPlayerState(init=$initialized, track=$trackId, '
      'pos=${positionMs}ms, buffered=$bufferedChunks, reboots=$rebootCount)';
}

/// Base event dispatched to [MediaPlayerStateMachine].
sealed class MediaEvent {
  const MediaEvent();
}

/// Initializes audio decoders on the bootstrap lane.
final class BootstrapPlayer extends MediaEvent {
  /// Creates a [BootstrapPlayer] event.
  const BootstrapPlayer({this.gate});

  /// Optional test gate paused before initialization finishes.
  final Completer<void>? gate;
}

/// Loads [trackId] sequentially after bootstrap settles.
final class LoadTrack extends MediaEvent {
  /// Creates a [LoadTrack] event.
  const LoadTrack(
    this.trackId, {
    this.gate,
    this.started,
    this.onHardwareReleased,
  });

  /// Target track identifier.
  final String trackId;

  /// Optional test gate pausing async load.
  final Completer<void>? gate;

  /// Optional signal completed once execution starts.
  final Completer<void>? started;

  /// Optional callback invoked when `after()` releases hardware resources.
  final void Function()? onHardwareReleased;
}

/// Seeks playback to [positionMs], superseding overlapping seeks.
final class SeekTo extends MediaEvent {
  /// Creates a [SeekTo] event.
  const SeekTo(this.positionMs, {this.gate, this.started});

  /// Target position in milliseconds.
  final int positionMs;

  /// Optional test gate pausing async seek.
  final Completer<void>? gate;

  /// Optional signal completed once execution starts.
  final Completer<void>? started;
}

/// Downloads chunk [chunkId], dropping duplicate concurrent requests.
final class BufferChunk extends MediaEvent {
  /// Creates a [BufferChunk] event.
  const BufferChunk(this.chunkId, {this.gate, this.started});

  /// Chunk identifier.
  final int chunkId;

  /// Optional test gate pausing async buffering.
  final Completer<void>? gate;

  /// Optional signal completed once buffering starts.
  final Completer<void>? started;
}

/// Cancels active playback work, awaits resource cleanup, and reboots.
final class RebootPlayer extends MediaEvent {
  /// Creates a [RebootPlayer] event.
  const RebootPlayer({this.gate, this.started});

  /// Optional test gate pausing reboot recovery.
  final Completer<void>? gate;

  /// Optional signal completed once reboot begins after group cleanup.
  final Completer<void>? started;
}

final class _MediaLog {
  final List<String> timeline = <String>[];
  final List<CancelReason> cancelReasons = <CancelReason>[];
}

final class _AuditCommandObserver implements CommandObserver {
  _AuditCommandObserver(this.log);
  final _MediaLog log;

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
  void onCommandStart(
    StateMachine<dynamic, dynamic> machine,
    Command<dynamic, dynamic> command,
    Object? event,
  ) {
    log.timeline.add('start:${command.eventType}');
  }

  @override
  void onCommandCancel(
    StateMachine<dynamic, dynamic> machine,
    Command<dynamic, dynamic> command,
    Object? event,
    CancelReason reason,
  ) {
    log.cancelReasons.add(reason);
    log.timeline.add('cancel:${command.eventType}:${reason.runtimeType}');
  }

  @override
  void onCommandComplete(
    StateMachine<dynamic, dynamic> machine,
    Command<dynamic, dynamic> command,
    Object? event,
  ) {
    log.timeline.add('complete:${command.eventType}');
  }

  @override
  void onCommandError(
    StateMachine<dynamic, dynamic> machine,
    Command<dynamic, dynamic> command,
    Object? event,
    Object error,
    StackTrace stackTrace,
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

final class _BootstrapCommand
    extends Command<MediaPlayerState, BootstrapPlayer> {
  @override
  EventPolicy get policy => const EventPolicy.concurrent();

  @override
  Future<void> execute(
    CommandContext<MediaPlayerState, BootstrapPlayer> context,
  ) async {
    await (context.event.gate?.future ?? Future<void>.value());
    if (context.cancelToken.isCancelled) return;
    context.capability<_MediaLog>()!.timeline.add('bootstrap:done');
    context.emit(context.currentState.copyWith(initialized: true));
  }
}

final class _LoadTrackCommand extends Command<MediaPlayerState, LoadTrack> {
  @override
  EventPolicy get policy => const EventPolicy.concurrent();

  @override
  Future<void> execute(
    CommandContext<MediaPlayerState, LoadTrack> context,
  ) async {
    context.event.started?.complete();
    await (context.event.gate?.future ?? Future<void>.value());
    if (context.cancelToken.isCancelled) return;
    context.capability<_MediaLog>()!.timeline.add(
      'load:${context.event.trackId}:done',
    );
    context.emit(
      context.currentState.copyWith(
        trackId: context.event.trackId,
        positionMs: 0,
      ),
    );
  }

  @override
  void after(CommandContext<MediaPlayerState, LoadTrack> context) {
    context.capability<_MediaLog>()!.timeline.add(
      'load:${context.event.trackId}:after',
    );
    context.event.onHardwareReleased?.call();
  }
}

final class _SeekCommand extends Command<MediaPlayerState, SeekTo> {
  @override
  EventPolicy get policy => const EventPolicy.restartable();

  @override
  Future<void> execute(CommandContext<MediaPlayerState, SeekTo> context) async {
    context.event.started?.complete();
    await (context.event.gate?.future ?? Future<void>.value());
    if (context.cancelToken.isCancelled) return;
    context.capability<_MediaLog>()!.timeline.add(
      'seek:${context.event.positionMs}:done',
    );
    context.emit(
      context.currentState.copyWith(positionMs: context.event.positionMs),
    );
  }
}

final class _BufferCommand extends Command<MediaPlayerState, BufferChunk> {
  @override
  EventPolicy get policy => const EventPolicy.droppable();

  @override
  Future<void> execute(
    CommandContext<MediaPlayerState, BufferChunk> context,
  ) async {
    context.event.started?.complete();
    await (context.event.gate?.future ?? Future<void>.value());
    if (context.cancelToken.isCancelled) return;
    context.capability<_MediaLog>()!.timeline.add(
      'buffer:${context.event.chunkId}:done',
    );
    context.emit(
      context.currentState.copyWith(
        bufferedChunks: context.currentState.bufferedChunks + 1,
      ),
    );
  }
}

final class _RebootCommand extends Command<MediaPlayerState, RebootPlayer> {
  @override
  EventPolicy get policy => const EventPolicy.concurrent();

  @override
  Future<void> execute(
    CommandContext<MediaPlayerState, RebootPlayer> context,
  ) async {
    context.event.started?.complete();
    await (context.event.gate?.future ?? Future<void>.value());
    if (context.cancelToken.isCancelled) return;
    context.capability<_MediaLog>()!.timeline.add('reboot:done');
    context.emit(
      context.currentState.copyWith(
        trackId: '',
        positionMs: 0,
        rebootCount: context.currentState.rebootCount + 1,
      ),
    );
  }
}

/// State machine coordinating bootstrap, playback lanes, cancel groups, and
/// reboot barriers.
final class MediaPlayerStateMachine
    extends CommandStateMachine<MediaPlayerState, MediaEvent> {
  /// Creates a [MediaPlayerStateMachine] and registers coordination rules.
  MediaPlayerStateMachine._(this._log)
    : super(
        initialState: const MediaPlayerState(),
        observers: <StateMachineObserver>[_AuditCommandObserver(_log)],
      ) {
    registerCapability<_MediaLog>(_log);

    on(_BootstrapCommand(), coordination: CommandCoordination.onLane(initLane));

    on(
      _LoadTrackCommand(),
      cancelGroups: <CancelGroup>[playbackGroup],
      coordination:
          CommandCoordination.onLane(playbackLane) +
          CommandCoordination.afterLanes(<ExecutionLane>[initLane]) +
          CommandCoordination.dropWhileGroups(<CancelGroup>[teardownGroup]),
    );

    on(
      _SeekCommand(),
      cancelGroups: <CancelGroup>[playbackGroup],
      coordination:
          CommandCoordination.dropWhileLanes(<ExecutionLane>[initLane]) +
          CommandCoordination.dropWhileGroups(<CancelGroup>[teardownGroup]),
    );

    on(
      _BufferCommand(),
      cancelGroups: <CancelGroup>[playbackGroup],
      coordination: CommandCoordination.dropWhileGroups(<CancelGroup>[
        teardownGroup,
      ]),
    );

    on(
      _RebootCommand(),
      cancelGroups: <CancelGroup>[teardownGroup],
      coordination:
          CommandCoordination.cancelAndAwaitGroups(<CancelGroup>[
            playbackGroup,
          ]) +
          CommandCoordination.onLane(initLane),
    );
  }

  /// Creates a [MediaPlayerStateMachine].
  factory MediaPlayerStateMachine() => MediaPlayerStateMachine._(_MediaLog());

  /// Lane serializing hardware initialization and reboot routines.
  final ExecutionLane initLane = ExecutionLane('bootstrap');

  /// Lane serializing track loading in arrival order.
  final ExecutionLane playbackLane = ExecutionLane('playback');

  /// Group tracking active playback commands cancelled during reboot.
  final CancelGroup playbackGroup = CancelGroup('playback');

  /// Group active during reboot so incoming playback work drops cleanly.
  final CancelGroup teardownGroup = CancelGroup('teardown');

  final _MediaLog _log;

  /// Recorded execution and cancellation milestones for verification.
  List<String> get timeline => List<String>.unmodifiable(_log.timeline);

  /// Captured [CancelReason]s reported to [CommandObserver.onCommandCancel].
  List<CancelReason> get cancelReasons =>
      List<CancelReason>.unmodifiable(_log.cancelReasons);
}

Future<void> main() async {
  final player = MediaPlayerStateMachine();
  await player.init();

  // 1. Bootstrap runs on `initLane`; `LoadTrack` waits on
  //    `afterLanes([initLane])`, and `SeekTo(500)` drops via `dropWhileLanes`.
  final bootGate = Completer<void>();
  final load1Gate = Completer<void>();
  final bootFuture = player.addCompletable(BootstrapPlayer(gate: bootGate));
  final load1Future = player.addCompletable(
    LoadTrack('track-1', gate: load1Gate),
  );
  await player.addCompletable(const SeekTo(500));

  bootGate.complete();
  await bootFuture;
  load1Gate.complete();
  await load1Future;

  if (!player.state.value.initialized ||
      player.state.value.trackId != 'track-1' ||
      player.state.value.positionMs != 0) {
    throw StateError('Phase 1 state mismatch: ${player.state.value}');
  }

  // 2. Overlapping `SeekTo` events cancel earlier runs via `restartable`.
  final s1Gate = Completer<void>();
  final s1Started = Completer<void>();
  final s2Gate = Completer<void>();
  final seek1 = player.addCompletable(
    SeekTo(1200, gate: s1Gate, started: s1Started),
  );
  await s1Started.future;
  final seek2 = player.addCompletable(SeekTo(3400, gate: s2Gate));
  s1Gate.complete();
  s2Gate.complete();
  await Future.wait(<Future<void>>[seek1, seek2]);

  if (player.state.value.positionMs != 3400 ||
      !player.cancelReasons.any((r) => r is SupersededCancelReason)) {
    throw StateError('Phase 2 restartable mismatch: ${player.state.value}');
  }

  // 3. `BufferChunk` drops duplicate work while chunk #1 is still in flight.
  final b1Gate = Completer<void>();
  final b1Started = Completer<void>();
  final buf1 = player.addCompletable(
    BufferChunk(1, gate: b1Gate, started: b1Started),
  );
  await b1Started.future;
  await player.addCompletable(const BufferChunk(2));
  b1Gate.complete();
  await buf1;

  if (player.state.value.bufferedChunks != 1) {
    throw StateError('Phase 3 droppable mismatch: ${player.state.value}');
  }

  // 4. `RebootPlayer` cancels `playbackGroup` work with GroupCancelReason,
  //    awaits its `after()` cleanup first, and rejects mid-reboot admissions.
  final load2Gate = Completer<void>();
  final load2Started = Completer<void>();
  final load2Released = Completer<void>();
  final load2Future = player.addCompletable(
    LoadTrack(
      'track-2',
      gate: load2Gate,
      started: load2Started,
      onHardwareReleased: load2Released.complete,
    ),
  );
  await load2Started.future;

  final rebootGate = Completer<void>();
  final rebootStarted = Completer<void>();
  final rebootFuture = player.addCompletable(
    RebootPlayer(gate: rebootGate, started: rebootStarted),
  );

  // Reboot must still be waiting on `load-2`'s hardware release barrier.
  await Future<void>.delayed(Duration.zero);
  if (rebootStarted.isCompleted) {
    throw StateError('Reboot started before playbackGroup after() finished');
  }

  load2Gate.complete();
  await load2Released.future;
  await rebootStarted.future;

  // Admissions guarded by `dropWhileGroups([teardownGroup])` drop on reboot.
  await player.addCompletable(const SeekTo(999));
  await player.addCompletable(const LoadTrack('dropped-during-reboot'));

  rebootGate.complete();
  await Future.wait(<Future<void>>[load2Future, rebootFuture]);

  // 5. Post-reboot playback succeeds cleanly.
  await player.addCompletable(const LoadTrack('track-3'));

  final bootIndex = player.timeline.indexOf('bootstrap:done');
  final load1Index = player.timeline.indexOf('load:track-1:done');
  final after2Index = player.timeline.indexOf('load:track-2:after');
  final rebootIndex = player.timeline.indexOf('reboot:done');
  if (bootIndex < 0 ||
      load1Index < bootIndex ||
      after2Index < 0 ||
      rebootIndex < after2Index ||
      !player.cancelReasons.any((r) => r is GroupCancelReason) ||
      player.state.value.trackId != 'track-3' ||
      player.state.value.rebootCount != 1) {
    throw StateError(
      'Unexpected coordination outcome: ${player.state.value}, '
      'timeline=${player.timeline}',
    );
  }

  print('Final state: ${player.state.value}');
  print('Cancel reasons: ${player.cancelReasons}');
  print('Timeline: ${player.timeline}');

  await player.dispose();
}
