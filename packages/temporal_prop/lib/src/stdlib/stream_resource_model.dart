import '../formula/temporal_expr.dart';
import '../formula/temporal_property.dart';
import '../model_checker/model_spec.dart';
import 'composed_system.dart';

/// Broadcast or single-subscription mode modeled by [StreamResourceModel].
enum StreamKind {
  /// Single-subscription stream buffering events while paused.
  singleSubscription,

  /// Broadcast stream allowing multiple listeners without pause buffering.
  broadcast,
}

/// Lifecycle phase of a modeled Dart `Stream` / `StreamController` resource.
enum StreamLifecyclePhase {
  /// Stream is open and ready for subscription or active delivery.
  open,

  /// Active single-subscription listener is paused.
  paused,

  /// Listener canceled its subscription before closure.
  canceled,

  /// Controller has closed and cannot emit further events.
  closed,
}

/// Abstraction level for [StreamResourceModel] to bound state space.
enum StreamProfile {
  /// Models listen, pause, resume, cancel, close, and disposal leaks only.
  lifecycleOnly,

  /// Adds finite buffered event counting during pause and drain liveness.
  bufferedPause,
}

/// Immutable state of a Dart stream and controller resource.
final class StreamResourceState {
  /// Whether the modeled stream is single-subscription or broadcast.
  final StreamKind kind;

  /// Current stream lifecycle phase.
  final StreamLifecyclePhase phase;

  /// Number of currently active stream listeners.
  final int activeListeners;

  /// Number of events buffered while paused.
  final int bufferedEvents;

  /// Whether the owning host or controller has been disposed.
  final bool controllerDisposed;

  /// Safety latch tripped if an event is added after
  /// [StreamLifecyclePhase.closed].
  final bool addedAfterClose;

  /// Creates an immutable [StreamResourceState].
  const StreamResourceState({
    this.kind = StreamKind.singleSubscription,
    this.phase = StreamLifecyclePhase.open,
    this.activeListeners = 0,
    this.bufferedEvents = 0,
    this.controllerDisposed = false,
    this.addedAfterClose = false,
  });

  /// Returns a copy of this state with the given fields replaced.
  StreamResourceState copyWith({
    StreamKind? kind,
    StreamLifecyclePhase? phase,
    int? activeListeners,
    int? bufferedEvents,
    bool? controllerDisposed,
    bool? addedAfterClose,
  }) => StreamResourceState(
    kind: kind ?? this.kind,
    phase: phase ?? this.phase,
    activeListeners: activeListeners ?? this.activeListeners,
    bufferedEvents: bufferedEvents ?? this.bufferedEvents,
    controllerDisposed: controllerDisposed ?? this.controllerDisposed,
    addedAfterClose: addedAfterClose ?? this.addedAfterClose,
  );

  /// Records an `add` attempt, latching [addedAfterClose] if already closed.
  StreamResourceState recordAdd() {
    if (phase == StreamLifecyclePhase.closed) {
      return copyWith(addedAfterClose: true);
    }
    if (phase == StreamLifecyclePhase.paused &&
        kind == StreamKind.singleSubscription) {
      return copyWith(bufferedEvents: bufferedEvents + 1);
    }
    return this;
  }

  /// Records owning host disposal while preserving active listener leaks if
  /// any.
  StreamResourceState recordDispose() => copyWith(
    controllerDisposed: true,
    phase: StreamLifecyclePhase.closed,
    bufferedEvents: 0,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StreamResourceState &&
          kind == other.kind &&
          phase == other.phase &&
          activeListeners == other.activeListeners &&
          bufferedEvents == other.bufferedEvents &&
          controllerDisposed == other.controllerDisposed &&
          addedAfterClose == other.addedAfterClose;

  @override
  int get hashCode => Object.hash(
    kind,
    phase,
    activeListeners,
    bufferedEvents,
    controllerDisposed,
    addedAfterClose,
  );

  @override
  String toString() =>
      'Stream(${kind.name}, ${phase.name}, listeners=$activeListeners, '
      'buffered=$bufferedEvents'
      '${controllerDisposed ? ', disposed' : ''}'
      '${addedAfterClose ? ', ADD_AFTER_CLOSE!' : ''})';
}

/// Built-in composable Tier 1 model of Dart `Stream` and `StreamSubscription`
/// lifecycles.
final class StreamResourceModel extends TemporalModule<StreamResourceState> {
  @override
  final String name;

  /// Whether this stream is single-subscription or broadcast.
  final StreamKind kind;

  /// Abstraction level controlling whether pause buffering is modeled.
  final StreamProfile profile;

  /// Maximum buffered events allowed while paused.
  final int maxBuffer;

  /// Maximum concurrent listeners permitted for [StreamKind.broadcast].
  final int maxBroadcastListeners;

  /// Whether `close` / host disposal is enabled as a local action.
  final bool allowClose;

  /// Creates a [StreamResourceModel].
  StreamResourceModel({
    this.name = 'stream',
    this.kind = StreamKind.singleSubscription,
    this.profile = StreamProfile.lifecycleOnly,
    this.maxBuffer = 2,
    this.maxBroadcastListeners = 2,
    this.allowClose = true,
  }) : assert(maxBuffer >= 0),
       assert(maxBroadcastListeners >= 1);

  @override
  Iterable<StreamResourceState> initialStates() => [
    StreamResourceState(kind: kind),
  ];

  @override
  List<ModelAction<StreamResourceState>> get actions => [
    ModelAction<StreamResourceState>.deterministic(
      name: 'listen',
      guard: (s) {
        if (s.phase == StreamLifecyclePhase.closed ||
            s.phase == StreamLifecyclePhase.canceled ||
            s.controllerDisposed) {
          return false;
        }
        if (kind == StreamKind.singleSubscription) {
          return s.activeListeners == 0;
        }
        return s.activeListeners < maxBroadcastListeners;
      },
      step: (s) => s.copyWith(activeListeners: s.activeListeners + 1),
    ),
    if (kind == StreamKind.singleSubscription) ...[
      ModelAction<StreamResourceState>.deterministic(
        name: 'pause',
        guard: (s) =>
            s.phase == StreamLifecyclePhase.open &&
            s.activeListeners == 1 &&
            s.bufferedEvents == 0,
        step: (s) => s.copyWith(phase: StreamLifecyclePhase.paused),
      ),
      ModelAction<StreamResourceState>.deterministic(
        name: 'resume',
        guard: (s) =>
            s.phase == StreamLifecyclePhase.paused && s.activeListeners == 1,
        step: (s) => s.copyWith(phase: StreamLifecyclePhase.open),
      ),
      if (profile == StreamProfile.bufferedPause) ...[
        ModelAction<StreamResourceState>.deterministic(
          name: 'bufferEvent',
          guard: (s) =>
              s.phase == StreamLifecyclePhase.paused &&
              s.bufferedEvents < maxBuffer,
          step: (s) => s.copyWith(bufferedEvents: s.bufferedEvents + 1),
        ),
        ModelAction<StreamResourceState>.deterministic(
          name: 'drainBuffered',
          guard: (s) =>
              s.phase == StreamLifecyclePhase.open && s.bufferedEvents > 0,
          step: (s) => s.copyWith(bufferedEvents: s.bufferedEvents - 1),
        ),
      ],
    ],
    ModelAction<StreamResourceState>.deterministic(
      name: 'cancel',
      guard: (s) => s.activeListeners > 0,
      step: (s) {
        final nextListeners = s.activeListeners - 1;
        final nextPhase =
            kind == StreamKind.singleSubscription &&
                nextListeners == 0 &&
                s.phase != StreamLifecyclePhase.closed
            ? StreamLifecyclePhase.canceled
            : s.phase;
        return s.copyWith(
          activeListeners: nextListeners,
          phase: nextPhase,
          bufferedEvents: nextPhase == StreamLifecyclePhase.canceled
              ? 0
              : s.bufferedEvents,
        );
      },
    ),
    if (allowClose)
      ModelAction<StreamResourceState>.deterministic(
        name: 'close',
        guard: (s) => s.phase != StreamLifecyclePhase.closed,
        step: (s) => s.copyWith(
          phase: StreamLifecyclePhase.closed,
          activeListeners: 0,
          bufferedEvents: 0,
          controllerDisposed: true,
        ),
      ),
  ];

  @override
  List<FairnessConstraint> get fairness => [
    if (kind == StreamKind.singleSubscription &&
        profile == StreamProfile.bufferedPause)
      FairnessConstraint.weakFair('drainBuffered'),
  ];

  @override
  List<AlwaysProperty<StreamResourceState>> get invariants => [
    TemporalProperty.always(
      'noAddAfterClose',
      prop<StreamResourceState>(
        (s) => !s.addedAfterClose,
        label: '!addedAfterClose',
      ),
    ),
    TemporalProperty.always(
      'boundedPauseBuffer',
      prop<StreamResourceState>(
        (s) => s.bufferedEvents <= maxBuffer,
        label: 'bufferedEvents <= $maxBuffer',
      ),
    ),
    TemporalProperty.always(
      'noSubscriptionLeakOnDispose',
      prop<StreamResourceState>(
        (s) => !s.controllerDisposed || s.activeListeners == 0,
        label: 'controllerDisposed => activeListeners == 0',
      ),
    ),
  ];

  @override
  List<TemporalProperty<StreamResourceState>> get liveness => [
    if (kind == StreamKind.singleSubscription &&
        profile == StreamProfile.bufferedPause)
      TemporalProperty.leadsTo(
        'bufferedEventsDrainOnResume',
        prop<StreamResourceState>(
          (s) => s.phase == StreamLifecyclePhase.open && s.bufferedEvents > 0,
          label: 'open && bufferedEvents > 0',
        ),
        prop<StreamResourceState>(
          (s) => s.bufferedEvents == 0,
          label: 'bufferedEvents == 0',
        ),
      ),
  ];
}
