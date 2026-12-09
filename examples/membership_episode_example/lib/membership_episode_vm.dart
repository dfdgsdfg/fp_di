import 'dart:async';

import 'package:temporal_prop/temporal_prop.dart';

/// Access policy required to play a media episode.
enum MediaAccessPolicy {
  /// Publicly playable without authentication (e.g. preview content).
  public,

  /// Requires an authenticated session to play.
  authenticated,
}

/// Immutable UI state for [MembershipEpisodeVM].
final class EpisodeState {
  /// Identifier of the active episode content.
  final int contentId;

  /// Whether the user has access to play this episode.
  final bool canAccess;

  /// Whether this episode is a public preview.
  final bool isPreview;

  /// Whether this episode is playable.
  final bool isPlayable;

  /// Whether initial loading has completed.
  final bool isInitialized;

  /// Whether the external media player is ready.
  final bool isReadyPlayer;

  /// Whether saved reading progress has been loaded.
  final bool isSavedReadingLoaded;

  /// Whether this episode includes an interactive script.
  final bool hasScript;

  /// Whether the script sheet is currently open.
  final bool isScriptSheetOpen;

  /// Optional identifier of the next episode.
  final int? nextId;

  /// Creates an [EpisodeState].
  const EpisodeState({
    required this.contentId,
    this.canAccess = false,
    this.isPreview = false,
    this.isPlayable = true,
    this.isInitialized = false,
    this.isReadyPlayer = false,
    this.isSavedReadingLoaded = false,
    this.hasScript = false,
    this.isScriptSheetOpen = false,
    this.nextId,
  });

  /// Returns a copy of this state with the given fields replaced.
  EpisodeState copyWith({
    int? contentId,
    bool? canAccess,
    bool? isPreview,
    bool? isPlayable,
    bool? isInitialized,
    bool? isReadyPlayer,
    bool? isSavedReadingLoaded,
    bool? hasScript,
    bool? isScriptSheetOpen,
    int? nextId,
  }) => EpisodeState(
    contentId: contentId ?? this.contentId,
    canAccess: canAccess ?? this.canAccess,
    isPreview: isPreview ?? this.isPreview,
    isPlayable: isPlayable ?? this.isPlayable,
    isInitialized: isInitialized ?? this.isInitialized,
    isReadyPlayer: isReadyPlayer ?? this.isReadyPlayer,
    isSavedReadingLoaded: isSavedReadingLoaded ?? this.isSavedReadingLoaded,
    hasScript: hasScript ?? this.hasScript,
    isScriptSheetOpen: isScriptSheetOpen ?? this.isScriptSheetOpen,
    nextId: nextId ?? this.nextId,
  );

  @override
  String toString() =>
      'Episode(id=$contentId, init=$isInitialized, access=$canAccess, '
      'ready=$isReadyPlayer, readingLoaded=$isSavedReadingLoaded, '
      'scriptOpen=$isScriptSheetOpen)';
}

/// Input events handled by [MembershipEpisodeVM].
sealed class EpisodeEvent {
  const EpisodeEvent();
}

/// Event emitted when initializing an episode.
final class InitEpisodeEvent extends EpisodeEvent {
  /// Target episode identifier.
  final int contentId;

  /// Creates an [InitEpisodeEvent].
  const InitEpisodeEvent(this.contentId);
  @override
  String toString() => 'Init($contentId)';
}

/// Event emitted when retargeting in-place to a different episode.
final class RetargetEpisodeEvent extends EpisodeEvent {
  /// Target episode identifier for the retarget.
  final int nextContentId;

  /// Creates a [RetargetEpisodeEvent].
  const RetargetEpisodeEvent(this.nextContentId);
  @override
  String toString() => 'Retarget($nextContentId)';
}

/// Event emitted when starting an episode purchase.
final class PurchaseEpisodeEvent extends EpisodeEvent {
  /// Creates a [PurchaseEpisodeEvent].
  const PurchaseEpisodeEvent();
  @override
  String toString() => 'Purchase()';
}

/// Event emitted when toggling the script sheet.
final class ToggleScriptSheetEvent extends EpisodeEvent {
  /// Creates a [ToggleScriptSheetEvent].
  const ToggleScriptSheetEvent();
  @override
  String toString() => 'ToggleScriptSheet()';
}

/// Outbound notifications emitted by [MembershipEpisodeVM].
sealed class EpisodeNotification {
  const EpisodeNotification();
}

/// Notification emitted when an episode purchase succeeds.
final class PurchaseSuccessNotif extends EpisodeNotification {
  /// Creates a [PurchaseSuccessNotif].
  const PurchaseSuccessNotif();
  @override
  String toString() => 'PurchaseSuccessNotif';
}

/// Inbound events from the external media player mediation layer.
sealed class MediaExtEvent {
  const MediaExtEvent();
}

/// External event indicating the media player activated [contentId].
final class MediaActivatedExtEvent extends MediaExtEvent {
  /// Activated episode identifier.
  final int contentId;

  /// Creates a [MediaActivatedExtEvent].
  const MediaActivatedExtEvent(this.contentId);
  @override
  String toString() => 'MediaActivated($contentId)';
}

/// External event indicating the media player was deactivated.
final class MediaDeactivatedExtEvent extends MediaExtEvent {
  /// Creates a [MediaDeactivatedExtEvent].
  const MediaDeactivatedExtEvent();
  @override
  String toString() => 'MediaDeactivated()';
}

/// External event indicating authentication is required for playback.
final class AuthRequiredExtEvent extends MediaExtEvent {
  /// Creates an [AuthRequiredExtEvent].
  const AuthRequiredExtEvent();
  @override
  String toString() => 'AuthRequired()';
}

/// Outbound commands sent to the external media player mediation layer.
sealed class MediaExtNotification {
  const MediaExtNotification();
}

/// Command requesting playback for [contentId] under [accessPolicy].
final class PlayMediaExtNotif extends MediaExtNotification {
  /// Episode identifier to play.
  final int contentId;

  /// Access policy applied to the playback request.
  final MediaAccessPolicy accessPolicy;

  /// Creates a [PlayMediaExtNotif].
  const PlayMediaExtNotif(this.contentId, this.accessPolicy);
  @override
  String toString() => 'PlayMedia(id=$contentId, policy=${accessPolicy.name})';
}

/// Command requesting deactivation of the external media player.
final class DeactivateMediaExtNotif extends MediaExtNotification {
  /// Creates a [DeactivateMediaExtNotif].
  const DeactivateMediaExtNotif();
  @override
  String toString() => 'DeactivateMedia()';
}

/// Type alias for the [TemporalSpec] governing [MembershipEpisodeVM].
typedef EpisodeTemporalSpec =
    TemporalSpec<
      EpisodeState,
      EpisodeNotification,
      EpisodeEvent,
      MediaExtEvent,
      MediaExtNotification
    >;

// ---------------------------------------------------------------------------
// Composable First-Class Specs (build_runner-free, inspired by fp_di Modules)
// ---------------------------------------------------------------------------

/// Shared contract reusable across any busy/idle ViewModel.
final EpisodeTemporalSpec busyLifecycleSpec = EpisodeTemporalSpec.all([
  EpisodeTemporalSpec.leadsTo(
    'busyResolves',
    trigger: (s) => s.status.isBusy,
    target: (s) => s.status.isIdle || s.status.isFailure,
    triggerLabel: 'status.isBusy',
    targetLabel: 'status.isIdle || status.isFailure',
    allowDispose: true,
  ),
  EpisodeTemporalSpec.invariant(
    'noExternalNotificationAfterDispose',
    when: (s) => s.disposed,
    holds: (s) => s.externalNotification == null,
    whenLabel: 'disposed',
    label: 'extNotif == null',
  ),
], debugLabel: 'BusyLifecycle');

/// Shared contract reusable across any MediaPlayable-mediated screen VM.
final EpisodeTemporalSpec mediaMediationSpec = EpisodeTemporalSpec.all([
  EpisodeTemporalSpec.invariant(
    'playRequiresAccessAndPlayable',
    when: (s) => s.externalNotification is PlayMediaExtNotif,
    holds: (s) => s.hasState && s.state!.canAccess && s.state!.isPlayable,
    whenLabel: 'extNotif is PlayMedia',
    label: 'state.canAccess && state.isPlayable',
  ),
  EpisodeTemporalSpec.invariant(
    'paidContentUsesAuthenticatedPolicy',
    when: (s) =>
        s.externalNotification is PlayMediaExtNotif &&
        s.hasState &&
        !s.state!.isPreview,
    holds: (s) =>
        (s.externalNotification! as PlayMediaExtNotif).accessPolicy ==
        MediaAccessPolicy.authenticated,
    label: 'policy == authenticated',
  ),
  EpisodeTemporalSpec.invariant(
    'playMatchesCurrentEpisode',
    when: (s) => s.externalNotification is PlayMediaExtNotif,
    holds: (s) =>
        s.hasState &&
        (s.externalNotification! as PlayMediaExtNotif).contentId ==
            s.state!.contentId,
    label: 'play.contentId == state.contentId',
  ),
  EpisodeTemporalSpec.always(
    'readyPlayerRequiresActivation',
    (t) => t
        .prop(
          (s) => s.hasState && s.state!.isReadyPlayer,
          label: 'isReadyPlayer',
        )
        .implies(
          t.once(
            (s) => s.externalEvent is MediaActivatedExtEvent,
            label: 'extEvent is MediaActivated',
          ),
        ),
  ),
], debugLabel: 'MediaMediation');

/// Screen-specific contract for MembershipEpisode.
final EpisodeTemporalSpec episodeScreenSpec = EpisodeTemporalSpec.all([
  EpisodeTemporalSpec.invariant(
    'scriptSheetRequiresScript',
    when: (s) => s.hasState && s.state!.isScriptSheetOpen,
    holds: (s) => s.state!.hasScript,
    label: 'isScriptSheetOpen => hasScript',
  ),
  EpisodeTemporalSpec.transition(
    'readingLoadedMonotonic',
    (prev, next, _) =>
        prev.contentId != next.contentId ||
        !prev.isSavedReadingLoaded ||
        next.isSavedReadingLoaded,
    label: 'sameContent && prev.readingLoaded => next.readingLoaded',
  ),
], debugLabel: 'EpisodeScreen');

/// Composed contract value (`+` algebraic composition, zero `build_runner`).
final EpisodeTemporalSpec membershipEpisodeSpec =
    (busyLifecycleSpec + mediaMediationSpec + episodeScreenSpec);

/// Pilot ViewModel modeled after `us-app`'s `MembershipEpisodeScreenViewModel`.
final class MembershipEpisodeVM
    with
        TemporalHostMixin<
          EpisodeState,
          EpisodeNotification,
          EpisodeEvent,
          MediaExtEvent,
          MediaExtNotification
        > {
  /// Fuzz controller scheduling asynchronous operations.
  final AsyncFuzzController fuzz;

  /// Fault-injection flag that omits `try`/`finally` cleanup in [purchase].
  final bool bugMissingTryFinallyOnPurchase;

  /// Fault-injection flag that skips the generation guard on retarget.
  final bool bugSkipGenerationGuardOnHop;

  /// Fault-injection flag that requests playback even without access.
  final bool bugPlayWithoutAccess;

  EpisodeState _state;
  TemporalTransitionStatus _status = TemporalTransitionStatus.init;
  int _generation = 0;
  bool _disposed = false;

  /// Creates a [MembershipEpisodeVM] for [initialContentId].
  MembershipEpisodeVM({
    required int initialContentId,
    required this.fuzz,
    this.bugMissingTryFinallyOnPurchase = false,
    this.bugSkipGenerationGuardOnHop = false,
    this.bugPlayWithoutAccess = false,
  }) : _state = EpisodeState(contentId: initialContentId) {
    initTemporalMonitor(initialState: _state);
  }

  /// Current immutable episode state.
  EpisodeState get state => _state;

  /// Whether an asynchronous transition is currently active.
  bool get isBusy => _status.isBusy;

  /// Whether this ViewModel has been disposed.
  bool get isDisposed => _disposed;

  /// One-line attachment to the composed algebraic spec value.
  /// Only evaluated inside `assert(...)` — zero cost in release AOT builds.
  @override
  EpisodeTemporalSpec get temporalSpec => membershipEpisodeSpec;

  /// Fetches and initializes the current episode.
  Future<void> init({
    required bool canAccess,
    required bool isPreview,
    required bool hasScript,
  }) async {
    if (_disposed) return;
    final gen = ++_generation;
    final targetId = _state.contentId;
    final event = InitEpisodeEvent(targetId);
    recordTemporal((m) => m.onEvent(event));
    _setStatus(TemporalTransitionStatus.busy);

    try {
      final loaded = await fuzz.schedule<EpisodeState>(
        'fetchEpisode($targetId,gen=$gen)',
        () => EpisodeState(
          contentId: targetId,
          canAccess: canAccess,
          isPreview: isPreview,
          isPlayable: true,
          isInitialized: true,
          isReadyPlayer: false,
          isSavedReadingLoaded: true,
          hasScript: hasScript,
          isScriptSheetOpen: false,
          nextId: targetId + 1,
        ),
        onError: () => StateError('fetchFailed($targetId)'),
      );

      final isCurrent = !_disposed && gen == _generation;
      if (!isCurrent && !bugSkipGenerationGuardOnHop) {
        return;
      }

      if (isCurrent) {
        _emitState(loaded, event: event);
      }

      final shouldPlay = bugPlayWithoutAccess
          ? loaded.isPlayable
          : (loaded.canAccess && loaded.isPlayable);

      if (shouldPlay) {
        final policy = loaded.isPreview
            ? MediaAccessPolicy.public
            : MediaAccessPolicy.authenticated;
        if (!_disposed) {
          recordTemporal(
            (m) => m.onExternalNotification(
              PlayMediaExtNotif(loaded.contentId, policy),
            ),
          );
        }
      } else if (!_disposed) {
        recordTemporal(
          (m) => m.onExternalNotification(const DeactivateMediaExtNotif()),
        );
      }
    } catch (err) {
      if (!_disposed && gen == _generation) {
        recordTemporal((m) => m.onFailure(err));
      }
    } finally {
      if (!_disposed && gen == _generation) {
        _setStatus(TemporalTransitionStatus.idle);
      }
    }
  }

  /// In-place episode hop (ADR-0014): advances generation and restarts init.
  Future<void> retarget(
    int nextContentId, {
    required bool canAccess,
    required bool isPreview,
    required bool hasScript,
  }) async {
    if (_disposed) return;
    final event = RetargetEpisodeEvent(nextContentId);
    recordTemporal((m) => m.onEvent(event));
    _generation++;
    _emitState(EpisodeState(contentId: nextContentId), event: event);
    await init(
      canAccess: canAccess,
      isPreview: isPreview,
      hasScript: hasScript,
    );
  }

  /// Attempts to purchase access to the current episode.
  Future<void> purchase() async {
    if (_disposed || isBusy || !_state.isInitialized || _state.canAccess) {
      return;
    }
    const event = PurchaseEpisodeEvent();
    final gen = _generation;
    recordTemporal((m) => m.onEvent(event));
    _setStatus(TemporalTransitionStatus.busy);

    if (bugMissingTryFinallyOnPurchase) {
      try {
        await fuzz.schedule<void>(
          'purchase(${_state.contentId})',
          () {},
          onError: () => StateError('purchaseFailed'),
        );
        if (_disposed || gen != _generation) return;
        _emitState(_state.copyWith(canAccess: true), event: event);
        recordTemporal((m) => m.onNotification(const PurchaseSuccessNotif()));
        _setStatus(TemporalTransitionStatus.idle);
      } catch (err) {
        if (!_disposed) recordTemporal((m) => m.onFailure(err));
      }
      return;
    }

    try {
      await fuzz.schedule<void>(
        'purchase(${_state.contentId})',
        () {},
        onError: () => StateError('purchaseFailed'),
      );
      if (_disposed || gen != _generation) return;
      _emitState(_state.copyWith(canAccess: true), event: event);
      recordTemporal((m) => m.onNotification(const PurchaseSuccessNotif()));
    } catch (err) {
      if (!_disposed && gen == _generation) {
        recordTemporal((m) => m.onFailure(err));
      }
    } finally {
      if (!_disposed && gen == _generation) {
        _setStatus(TemporalTransitionStatus.idle);
      }
    }
  }

  /// Toggles the script sheet when the current episode has a script.
  void toggleScriptSheet() {
    if (_disposed || !_state.hasScript) return;
    const event = ToggleScriptSheetEvent();
    recordTemporal((m) => m.onEvent(event));
    _emitState(
      _state.copyWith(isScriptSheetOpen: !_state.isScriptSheetOpen),
      event: event,
    );
  }

  /// Handles an inbound external media event [extEvent].
  void onExternalEvent(MediaExtEvent extEvent) {
    if (_disposed) return;
    recordTemporal((m) => m.onExternalEvent(extEvent));
    switch (extEvent) {
      case MediaActivatedExtEvent(:final contentId):
        if (contentId == _state.contentId) {
          _emitState(_state.copyWith(isReadyPlayer: true));
        }
      case MediaDeactivatedExtEvent():
      case AuthRequiredExtEvent():
        _emitState(_state.copyWith(isReadyPlayer: false));
    }
  }

  /// Disposes this ViewModel and its temporal monitor.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    disposeTemporalMonitor();
  }

  void _emitState(EpisodeState next, {EpisodeEvent? event}) {
    _state = next;
    recordTemporal((m) => m.onStateChange(next, event: event));
  }

  void _setStatus(TemporalTransitionStatus status) {
    _status = status;
    recordTemporal((m) => m.onTransitionStatus(status));
  }
}
