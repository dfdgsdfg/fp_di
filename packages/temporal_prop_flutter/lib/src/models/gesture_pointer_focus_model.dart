import 'package:temporal_prop/temporal_prop.dart';

/// Abstraction profile for [GesturePointerFocusModel].
enum InputProfile {
  /// Models pointer down, move, up, cancel, and route-cover cancellation.
  pointerLifecycle,

  /// Adds `FocusNode` focus, unfocus, and post-dispose focus request detection.
  pointerAndFocus,
}

/// Abstract pointer gesture phase.
enum PointerLifecyclePhase {
  /// No pointer gesture is active.
  idle,

  /// Pointer down has been received and awaits movement or release.
  down,

  /// Pointer is actively dragging or moving.
  moving,
}

/// Immutable state of pointer gesture tracking and `FocusNode` ownership.
final class GesturePointerFocusState {
  /// Current pointer phase.
  final PointerLifecyclePhase pointerPhase;

  /// Whether the hosting route is covered by another route.
  final bool routeCovered;

  /// Whether the `FocusNode` has been disposed.
  final bool focusDisposed;

  /// Whether the `FocusNode` currently holds primary focus.
  final bool hasFocus;

  /// Safety latch tripped if route coverage fails to cancel an active pointer.
  final bool missingPointerCancelOnCover;

  /// Safety latch tripped if focus is requested after [focusDisposed].
  final bool focusRequestedAfterDispose;

  /// Creates an immutable [GesturePointerFocusState].
  const GesturePointerFocusState({
    this.pointerPhase = PointerLifecyclePhase.idle,
    this.routeCovered = false,
    this.focusDisposed = false,
    this.hasFocus = false,
    this.missingPointerCancelOnCover = false,
    this.focusRequestedAfterDispose = false,
  });

  /// Returns a copy of this state with the given fields replaced.
  GesturePointerFocusState copyWith({
    PointerLifecyclePhase? pointerPhase,
    bool? routeCovered,
    bool? focusDisposed,
    bool? hasFocus,
    bool? missingPointerCancelOnCover,
    bool? focusRequestedAfterDispose,
  }) => GesturePointerFocusState(
    pointerPhase: pointerPhase ?? this.pointerPhase,
    routeCovered: routeCovered ?? this.routeCovered,
    focusDisposed: focusDisposed ?? this.focusDisposed,
    hasFocus: hasFocus ?? this.hasFocus,
    missingPointerCancelOnCover:
        missingPointerCancelOnCover ?? this.missingPointerCancelOnCover,
    focusRequestedAfterDispose:
        focusRequestedAfterDispose ?? this.focusRequestedAfterDispose,
  );

  /// Records route coverage, canceling any active pointer when [emitCancel]
  /// is `true` or latching [missingPointerCancelOnCover] otherwise.
  GesturePointerFocusState recordRouteCover({bool emitCancel = true}) {
    final hadPointer = pointerPhase != PointerLifecyclePhase.idle;
    return copyWith(
      routeCovered: true,
      pointerPhase: emitCancel ? PointerLifecyclePhase.idle : pointerPhase,
      missingPointerCancelOnCover:
          missingPointerCancelOnCover || (!emitCancel && hadPointer),
    );
  }

  /// Records a focus request, latching [focusRequestedAfterDispose] if
  /// disposed.
  GesturePointerFocusState recordFocusRequest() {
    if (focusDisposed) {
      return copyWith(focusRequestedAfterDispose: true);
    }
    return copyWith(hasFocus: true);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GesturePointerFocusState &&
          pointerPhase == other.pointerPhase &&
          routeCovered == other.routeCovered &&
          focusDisposed == other.focusDisposed &&
          hasFocus == other.hasFocus &&
          missingPointerCancelOnCover == other.missingPointerCancelOnCover &&
          focusRequestedAfterDispose == other.focusRequestedAfterDispose;

  @override
  int get hashCode => Object.hash(
    pointerPhase,
    routeCovered,
    focusDisposed,
    hasFocus,
    missingPointerCancelOnCover,
    focusRequestedAfterDispose,
  );

  @override
  String toString() =>
      'Input(pointer=${pointerPhase.name}'
      '${routeCovered ? ', covered' : ''}'
      '${hasFocus ? ', focused' : ''}'
      '${focusDisposed ? ', focusDisposed' : ''}'
      '${missingPointerCancelOnCover ? ', MISSING_CANCEL!' : ''}'
      '${focusRequestedAfterDispose ? ', FOCUS_AFTER_DISPOSE!' : ''})';
}

/// Tier 2 model of Flutter pointer gesture lifecycles, route-cover
/// cancellation, and `FocusNode` disposal contracts.
final class GesturePointerFocusModel
    extends TemporalModule<GesturePointerFocusState> {
  @override
  final String name;

  /// Abstraction level controlling whether `FocusNode` transitions are modeled.
  final InputProfile profile;

  /// Creates a [GesturePointerFocusModel].
  GesturePointerFocusModel({
    this.name = 'input',
    this.profile = InputProfile.pointerLifecycle,
  });

  @override
  Iterable<GesturePointerFocusState> initialStates() => const [
    GesturePointerFocusState(),
  ];

  @override
  List<ModelAction<GesturePointerFocusState>> get actions => [
    ModelAction<GesturePointerFocusState>.deterministic(
      name: 'pointerDown',
      guard: (s) =>
          s.pointerPhase == PointerLifecyclePhase.idle && !s.routeCovered,
      step: (s) => s.copyWith(pointerPhase: PointerLifecyclePhase.down),
    ),
    ModelAction<GesturePointerFocusState>.deterministic(
      name: 'pointerMove',
      guard: (s) =>
          s.pointerPhase == PointerLifecyclePhase.down && !s.routeCovered,
      step: (s) => s.copyWith(pointerPhase: PointerLifecyclePhase.moving),
    ),
    ModelAction<GesturePointerFocusState>.deterministic(
      name: 'pointerUp',
      guard: (s) => s.pointerPhase != PointerLifecyclePhase.idle,
      step: (s) => s.copyWith(pointerPhase: PointerLifecyclePhase.idle),
    ),
    ModelAction<GesturePointerFocusState>.deterministic(
      name: 'pointerCancel',
      guard: (s) => s.pointerPhase != PointerLifecyclePhase.idle,
      step: (s) => s.copyWith(pointerPhase: PointerLifecyclePhase.idle),
    ),
    ModelAction<GesturePointerFocusState>.deterministic(
      name: 'coverRoute',
      guard: (s) => !s.routeCovered,
      step: (s) => s.recordRouteCover(),
    ),
    ModelAction<GesturePointerFocusState>.deterministic(
      name: 'revealRoute',
      guard: (s) => s.routeCovered,
      step: (s) => s.copyWith(routeCovered: false),
    ),
    if (profile == InputProfile.pointerAndFocus) ...[
      ModelAction<GesturePointerFocusState>.deterministic(
        name: 'requestFocus',
        guard: (s) => !s.focusDisposed && !s.routeCovered && !s.hasFocus,
        step: (s) => s.copyWith(hasFocus: true),
      ),
      ModelAction<GesturePointerFocusState>.deterministic(
        name: 'unfocus',
        guard: (s) => s.hasFocus,
        step: (s) => s.copyWith(hasFocus: false),
      ),
      ModelAction<GesturePointerFocusState>.deterministic(
        name: 'disposeFocus',
        guard: (s) => !s.focusDisposed,
        step: (s) => s.copyWith(focusDisposed: true, hasFocus: false),
      ),
    ],
  ];

  @override
  List<FairnessConstraint> get fairness => [
    FairnessConstraint.weakFair('pointerUp'),
    FairnessConstraint.weakFair('pointerCancel'),
  ];

  @override
  List<AlwaysProperty<GesturePointerFocusState>> get invariants => [
    TemporalProperty.always(
      'noMissingPointerCancelOnCover',
      prop<GesturePointerFocusState>(
        (s) => !s.missingPointerCancelOnCover,
        label: '!missingPointerCancelOnCover',
      ),
    ),
    TemporalProperty.always(
      'noFocusRequestAfterDispose',
      prop<GesturePointerFocusState>(
        (s) => !s.focusRequestedAfterDispose,
        label: '!focusRequestedAfterDispose',
      ),
    ),
    TemporalProperty.always(
      'noActivePointerWhileCovered',
      prop<GesturePointerFocusState>(
        (s) => !s.routeCovered || s.pointerPhase == PointerLifecyclePhase.idle,
        label: 'routeCovered => pointerPhase == idle',
      ),
    ),
  ];

  @override
  List<TemporalProperty<GesturePointerFocusState>> get liveness => [
    TemporalProperty.leadsTo(
      'activePointerTerminates',
      prop<GesturePointerFocusState>(
        (s) => s.pointerPhase != PointerLifecyclePhase.idle,
        label: 'pointerPhase != idle',
      ),
      prop<GesturePointerFocusState>(
        (s) => s.pointerPhase == PointerLifecyclePhase.idle,
        label: 'pointerPhase == idle',
      ),
    ),
  ];
}
