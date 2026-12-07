import '../formula/temporal_expr.dart';
import '../formula/temporal_property.dart';
import '../model_checker/model_spec.dart';
import 'composed_system.dart';

/// Abstraction level for [DartAsyncModel] to control state-space size.
enum AsyncProfile {
  /// Models `await` suspension points, cooperative cancellation tokens, and
  /// non-deterministic completion/error ordering (smallest state space).
  awaitOnly,

  /// Models full Dart single-threaded event-loop priority: microtask queue
  /// drains completely before any event-queue item or timer fires.
  eventLoop,
}

/// A single in-flight async task tracked by [DartAsyncState].
final class AsyncTask {
  /// Unique numeric identifier for this task.
  final int id;

  /// Descriptive label for the task.
  final String tag;

  /// Optional cooperative cancellation token identifier.
  final int? tokenId;

  /// Creates an [AsyncTask] with [id], [tag], and optional [tokenId].
  const AsyncTask({required this.id, required this.tag, this.tokenId});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AsyncTask &&
          id == other.id &&
          tag == other.tag &&
          tokenId == other.tokenId;

  @override
  int get hashCode => Object.hash(id, tag, tokenId);

  @override
  String toString() =>
      'Task(#$id:$tag${tokenId != null ? ',tok=$tokenId' : ''})';
}

/// Immutable state of Dart's async runtime / event loop.
final class DartAsyncState {
  /// Next identifier assigned by [spawnTask].
  final int nextTaskId;

  /// Currently pending async tasks.
  final List<AsyncTask> pendingTasks;

  /// Identifiers of tokens marked as canceled.
  final Set<int> canceledTokens;

  /// Labels of queued microtasks in FIFO order.
  final List<String> microtaskQueue;

  /// Labels of queued event-loop tasks in FIFO order.
  final List<String> eventQueue;

  /// Names of currently active timers.
  final Set<String> activeTimers;

  /// Names of currently active stream subscriptions.
  final Set<String> activeSubscriptions;

  /// Creates an immutable [DartAsyncState].
  DartAsyncState({
    this.nextTaskId = 1,
    List<AsyncTask> pendingTasks = const [],
    Set<int> canceledTokens = const {},
    List<String> microtaskQueue = const [],
    List<String> eventQueue = const [],
    Set<String> activeTimers = const {},
    Set<String> activeSubscriptions = const {},
  }) : pendingTasks = List<AsyncTask>.unmodifiable(pendingTasks),
       canceledTokens = Set<int>.unmodifiable(canceledTokens),
       microtaskQueue = List<String>.unmodifiable(microtaskQueue),
       eventQueue = List<String>.unmodifiable(eventQueue),
       activeTimers = Set<String>.unmodifiable(activeTimers),
       activeSubscriptions = Set<String>.unmodifiable(activeSubscriptions);

  /// Whether any microtasks are waiting to run.
  bool get hasPendingMicrotasks => microtaskQueue.isNotEmpty;

  /// Whether the event queue can run (microtask queue is empty).
  bool get canRunEventQueue => microtaskQueue.isEmpty;

  /// Whether [tokenId] has been canceled.
  bool isTokenCanceled(int tokenId) => canceledTokens.contains(tokenId);

  /// Spawns a new pending Future task (cooperative: canceling its [tokenId]
  /// does NOT remove it from [pendingTasks]).
  ({DartAsyncState state, AsyncTask task}) spawnTask(
    String tag, {
    int? tokenId,
  }) {
    final task = AsyncTask(id: nextTaskId, tag: tag, tokenId: tokenId);
    final next = DartAsyncState(
      nextTaskId: nextTaskId + 1,
      pendingTasks: [...pendingTasks, task],
      canceledTokens: canceledTokens,
      microtaskQueue: microtaskQueue,
      eventQueue: eventQueue,
      activeTimers: activeTimers,
      activeSubscriptions: activeSubscriptions,
    );
    return (state: next, task: task);
  }

  /// Marks [tokenId] canceled without terminating already-pending Futures.
  DartAsyncState cancelToken(int tokenId) => DartAsyncState(
    nextTaskId: nextTaskId,
    pendingTasks: pendingTasks,
    canceledTokens: {...canceledTokens, tokenId},
    microtaskQueue: microtaskQueue,
    eventQueue: eventQueue,
    activeTimers: activeTimers,
    activeSubscriptions: activeSubscriptions,
  );

  /// Removes a completed task from [pendingTasks].
  DartAsyncState removeTask(int taskId) => DartAsyncState(
    nextTaskId: nextTaskId,
    pendingTasks: [
      for (final t in pendingTasks)
        if (t.id != taskId) t,
    ],
    canceledTokens: canceledTokens,
    microtaskQueue: microtaskQueue,
    eventQueue: eventQueue,
    activeTimers: activeTimers,
    activeSubscriptions: activeSubscriptions,
  );

  /// Enqueues [label] onto [microtaskQueue].
  DartAsyncState enqueueMicrotask(String label) => DartAsyncState(
    nextTaskId: nextTaskId,
    pendingTasks: pendingTasks,
    canceledTokens: canceledTokens,
    microtaskQueue: [...microtaskQueue, label],
    eventQueue: eventQueue,
    activeTimers: activeTimers,
    activeSubscriptions: activeSubscriptions,
  );

  /// Removes the head entry from [microtaskQueue].
  DartAsyncState popMicrotask() => DartAsyncState(
    nextTaskId: nextTaskId,
    pendingTasks: pendingTasks,
    canceledTokens: canceledTokens,
    microtaskQueue: microtaskQueue.sublist(1),
    eventQueue: eventQueue,
    activeTimers: activeTimers,
    activeSubscriptions: activeSubscriptions,
  );

  /// Enqueues [label] onto [eventQueue].
  DartAsyncState enqueueEvent(String label) => DartAsyncState(
    nextTaskId: nextTaskId,
    pendingTasks: pendingTasks,
    canceledTokens: canceledTokens,
    microtaskQueue: microtaskQueue,
    eventQueue: [...eventQueue, label],
    activeTimers: activeTimers,
    activeSubscriptions: activeSubscriptions,
  );

  /// Removes the head entry from [eventQueue].
  DartAsyncState popEvent() => DartAsyncState(
    nextTaskId: nextTaskId,
    pendingTasks: pendingTasks,
    canceledTokens: canceledTokens,
    microtaskQueue: microtaskQueue,
    eventQueue: eventQueue.sublist(1),
    activeTimers: activeTimers,
    activeSubscriptions: activeSubscriptions,
  );

  /// Adds [name] to [activeSubscriptions].
  DartAsyncState addSubscription(String name) => DartAsyncState(
    nextTaskId: nextTaskId,
    pendingTasks: pendingTasks,
    canceledTokens: canceledTokens,
    microtaskQueue: microtaskQueue,
    eventQueue: eventQueue,
    activeTimers: activeTimers,
    activeSubscriptions: {...activeSubscriptions, name},
  );

  /// Removes [name] from [activeSubscriptions].
  DartAsyncState removeSubscription(String name) => DartAsyncState(
    nextTaskId: nextTaskId,
    pendingTasks: pendingTasks,
    canceledTokens: canceledTokens,
    microtaskQueue: microtaskQueue,
    eventQueue: eventQueue,
    activeTimers: activeTimers,
    activeSubscriptions: {
      for (final s in activeSubscriptions)
        if (s != name) s,
    },
  );

  /// Adds [name] to [activeTimers].
  DartAsyncState addTimer(String name) => DartAsyncState(
    nextTaskId: nextTaskId,
    pendingTasks: pendingTasks,
    canceledTokens: canceledTokens,
    microtaskQueue: microtaskQueue,
    eventQueue: eventQueue,
    activeTimers: {...activeTimers, name},
    activeSubscriptions: activeSubscriptions,
  );

  /// Removes [name] from [activeTimers].
  DartAsyncState removeTimer(String name) => DartAsyncState(
    nextTaskId: nextTaskId,
    pendingTasks: pendingTasks,
    canceledTokens: canceledTokens,
    microtaskQueue: microtaskQueue,
    eventQueue: eventQueue,
    activeTimers: {
      for (final t in activeTimers)
        if (t != name) t,
    },
    activeSubscriptions: activeSubscriptions,
  );

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! DartAsyncState) return false;
    return nextTaskId == other.nextTaskId &&
        _listEquals(pendingTasks, other.pendingTasks) &&
        _setEquals(canceledTokens, other.canceledTokens) &&
        _listEquals(microtaskQueue, other.microtaskQueue) &&
        _listEquals(eventQueue, other.eventQueue) &&
        _setEquals(activeTimers, other.activeTimers) &&
        _setEquals(activeSubscriptions, other.activeSubscriptions);
  }

  @override
  int get hashCode => Object.hash(
    nextTaskId,
    Object.hashAll(pendingTasks),
    Object.hashAllUnordered(canceledTokens),
    Object.hashAll(microtaskQueue),
    Object.hashAll(eventQueue),
    Object.hashAllUnordered(activeTimers),
    Object.hashAllUnordered(activeSubscriptions),
  );

  @override
  String toString() =>
      'DartAsync(pending=$pendingTasks, canceled=$canceledTokens'
      '${microtaskQueue.isNotEmpty ? ', micro=$microtaskQueue' : ''}'
      '${eventQueue.isNotEmpty ? ', ev=$eventQueue' : ''}'
      '${activeTimers.isNotEmpty ? ', timers=$activeTimers' : ''}'
      '${activeSubscriptions.isNotEmpty ? ', subs=$activeSubscriptions' : ''})';
}

/// Built-in composable model of Dart's async/event-loop lifecycle.
final class DartAsyncModel extends TemporalModule<DartAsyncState> {
  @override
  final String name;

  /// Abstraction level controlling whether event-loop queues are modeled.
  final AsyncProfile profile;

  /// Maximum allowed microtask queue length enforced by invariants.
  final int maxMicrotasks;

  /// Creates a [DartAsyncModel].
  DartAsyncModel({
    this.name = 'async',
    this.profile = AsyncProfile.awaitOnly,
    this.maxMicrotasks = 8,
  });

  @override
  Iterable<DartAsyncState> initialStates() => [DartAsyncState()];

  @override
  List<ModelAction<DartAsyncState>> get actions => [
    if (profile == AsyncProfile.eventLoop) ...[
      // Microtasks drain FIFO with strict priority over event queue.
      ModelAction<DartAsyncState>.deterministic(
        name: 'drainMicrotask',
        guard: (s) => s.microtaskQueue.isNotEmpty,
        step: (s) => s.popMicrotask(),
      ),
      ModelAction<DartAsyncState>.deterministic(
        name: 'drainEvent',
        guard: (s) => s.microtaskQueue.isEmpty && s.eventQueue.isNotEmpty,
        step: (s) => s.popEvent(),
      ),
    ],
  ];

  @override
  List<FairnessConstraint> get fairness => [
    if (profile == AsyncProfile.eventLoop) ...[
      FairnessConstraint.weakFair('drainMicrotask'),
      FairnessConstraint.weakFair('drainEvent'),
    ],
  ];

  @override
  List<AlwaysProperty<DartAsyncState>> get invariants => [
    TemporalProperty.always(
      'boundedMicrotaskQueue',
      prop<DartAsyncState>(
        (s) => s.microtaskQueue.length <= maxMicrotasks,
        label: 'microtaskQueue.length <= $maxMicrotasks',
      ),
    ),
  ];

  @override
  List<TemporalProperty<DartAsyncState>> get liveness => [
    if (profile == AsyncProfile.eventLoop)
      TemporalProperty.leadsTo(
        'microtaskQueueDrains',
        prop<DartAsyncState>(
          (s) => s.microtaskQueue.isNotEmpty,
          label: 'microtaskQueue.isNotEmpty',
        ),
        prop<DartAsyncState>(
          (s) => s.microtaskQueue.isEmpty,
          label: 'microtaskQueue.isEmpty',
        ),
      ),
  ];
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _setEquals<T>(Set<T> a, Set<T> b) {
  if (a.length != b.length) return false;
  for (final v in a) {
    if (!b.contains(v)) return false;
  }
  return true;
}
