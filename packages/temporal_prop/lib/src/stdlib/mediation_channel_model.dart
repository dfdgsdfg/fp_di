import '../model_checker/model_spec.dart';
import 'composed_system.dart';

/// Abstraction profile for [MediationChannelModel].
enum MediationProfile {
  /// Strictly FIFO request/reply delivery.
  fifo,

  /// Models delayed/reordered replies, stale-generation activation callbacks,
  /// and asynchronous `authRequired` interruptions.
  reorderedAndStale,
}

/// Request sent from VM -> Mediator (e.g. `Play`, `Deactivate`, `Pause`).
final class MediationRequest {
  /// Request operation kind (for example `'play'` or `'deactivate'`).
  final String kind;

  /// Optional identifier of the target item.
  final Object? targetId;

  /// Monotonic generation tag associated with this request.
  final int generation;

  /// Creates a [MediationRequest].
  const MediationRequest({
    required this.kind,
    this.targetId,
    required this.generation,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediationRequest &&
          kind == other.kind &&
          targetId == other.targetId &&
          generation == other.generation;

  @override
  int get hashCode => Object.hash(kind, targetId, generation);

  @override
  String toString() => 'Req($kind, id=$targetId, gen=$generation)';
}

/// Reply/event delivered from Mediator -> VM (e.g. `activated`, `deactivated`,
/// `authRequired`).
final class MediationReply {
  /// Reply event kind (for example `'activated'` or `'authRequired'`).
  final String kind;

  /// Optional identifier of the target item.
  final Object? targetId;

  /// Generation tag of the request or session that produced this reply.
  final int generation;

  /// Creates a [MediationReply].
  const MediationReply({
    required this.kind,
    this.targetId,
    required this.generation,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediationReply &&
          kind == other.kind &&
          targetId == other.targetId &&
          generation == other.generation;

  @override
  int get hashCode => Object.hash(kind, targetId, generation);

  @override
  String toString() => 'Reply($kind, id=$targetId, gen=$generation)';
}

/// Immutable state of an asynchronous VM <-> Mediator channel.
final class MediationChannelState {
  /// Delivery ordering and stale-reply profile for this channel.
  final MediationProfile profile;

  /// Requests sent by the VM that have not yet been processed.
  final List<MediationRequest> inFlightRequests;

  /// Replies produced by the mediator awaiting VM consumption.
  final List<MediationReply> pendingReplies;

  /// Currently active mediation session request, if any.
  final MediationRequest? activeSession;

  /// Creates an immutable [MediationChannelState].
  MediationChannelState({
    this.profile = MediationProfile.reorderedAndStale,
    List<MediationRequest> inFlightRequests = const [],
    List<MediationReply> pendingReplies = const [],
    this.activeSession,
  }) : inFlightRequests = List<MediationRequest>.unmodifiable(inFlightRequests),
       pendingReplies = List<MediationReply>.unmodifiable(pendingReplies);

  /// Appends [req] to [inFlightRequests].
  MediationChannelState sendRequest(MediationRequest req) =>
      MediationChannelState(
        profile: profile,
        inFlightRequests: [...inFlightRequests, req],
        pendingReplies: pendingReplies,
        activeSession: activeSession,
      );

  /// Processes the in-flight request at [index], enqueueing [reply] and
  /// updating [activeSession].
  MediationChannelState processRequest(
    int index, {
    required MediationReply reply,
    required bool activatesSession,
  }) {
    final req = inFlightRequests[index];
    final remaining = <MediationRequest>[
      for (var i = 0; i < inFlightRequests.length; i++)
        if (i != index) inFlightRequests[i],
    ];
    return MediationChannelState(
      profile: profile,
      inFlightRequests: remaining,
      pendingReplies: [...pendingReplies, reply],
      activeSession: activatesSession ? req : null,
    );
  }

  /// Removes the pending reply at [index] once consumed by the VM.
  MediationChannelState consumeReply(int index) {
    if (profile == MediationProfile.fifo && index != 0) {
      throw ArgumentError.value(
        index,
        'index',
        'FIFO consumption requires the head reply',
      );
    }
    final remaining = <MediationReply>[
      for (var i = 0; i < pendingReplies.length; i++)
        if (i != index) pendingReplies[i],
    ];
    return MediationChannelState(
      profile: profile,
      inFlightRequests: inFlightRequests,
      pendingReplies: remaining,
      activeSession: activeSession,
    );
  }

  /// Enqueues an unsolicited or delayed [reply] onto [pendingReplies].
  MediationChannelState enqueueReply(MediationReply reply) =>
      MediationChannelState(
        profile: profile,
        inFlightRequests: inFlightRequests,
        pendingReplies: [...pendingReplies, reply],
        activeSession: activeSession,
      );

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! MediationChannelState) return false;
    if (profile != other.profile) return false;
    if (activeSession != other.activeSession) return false;
    if (inFlightRequests.length != other.inFlightRequests.length) return false;
    if (pendingReplies.length != other.pendingReplies.length) return false;
    for (var i = 0; i < inFlightRequests.length; i++) {
      if (inFlightRequests[i] != other.inFlightRequests[i]) return false;
    }
    for (var i = 0; i < pendingReplies.length; i++) {
      if (pendingReplies[i] != other.pendingReplies[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    profile,
    Object.hashAll(inFlightRequests),
    Object.hashAll(pendingReplies),
    activeSession,
  );

  @override
  String toString() =>
      'Mediation(active=$activeSession, inFlight=$inFlightRequests, '
      'replies=$pendingReplies)';
}

/// Built-in composable model for VM <-> Mediator side-channel coordination.
final class MediationChannelModel
    extends TemporalModule<MediationChannelState> {
  @override
  final String name;

  /// Delivery ordering and stale-reply profile for this channel.
  final MediationProfile profile;

  /// Maximum queued replies allowed before processing actions pause.
  final int maxPendingReplies;

  /// Creates a [MediationChannelModel].
  MediationChannelModel({
    this.name = 'mediation',
    this.profile = MediationProfile.reorderedAndStale,
    this.maxPendingReplies = 3,
  });

  @override
  Iterable<MediationChannelState> initialStates() => [
    MediationChannelState(profile: profile),
  ];

  @override
  List<ModelAction<MediationChannelState>> get actions => [
    ModelAction<MediationChannelState>(
      name: 'processPlay',
      guard: (s) =>
          (profile != MediationProfile.fifo ||
              (s.inFlightRequests.isNotEmpty &&
                  s.inFlightRequests.first.kind == 'play')) &&
          s.inFlightRequests.any((r) => r.kind == 'play') &&
          s.pendingReplies.length < maxPendingReplies,
      step: (s) {
        final indices = profile == MediationProfile.fifo
            ? [s.inFlightRequests.indexWhere((r) => r.kind == 'play')]
            : [
                for (var i = 0; i < s.inFlightRequests.length; i++)
                  if (s.inFlightRequests[i].kind == 'play') i,
              ];
        final results = <MediationChannelState>[];
        for (final idx in indices) {
          final req = s.inFlightRequests[idx];
          // Play can succeed (activated) or be rejected (authRequired).
          results.add(
            s.processRequest(
              idx,
              reply: MediationReply(
                kind: 'activated',
                targetId: req.targetId,
                generation: req.generation,
              ),
              activatesSession: true,
            ),
          );
          if (profile == MediationProfile.reorderedAndStale) {
            results.add(
              s.processRequest(
                idx,
                reply: MediationReply(
                  kind: 'authRequired',
                  targetId: req.targetId,
                  generation: req.generation,
                ),
                activatesSession: false,
              ),
            );
          }
        }
        return results;
      },
    ),
    ModelAction<MediationChannelState>.deterministic(
      name: 'processDeactivate',
      guard: (s) =>
          (profile != MediationProfile.fifo ||
              (s.inFlightRequests.isNotEmpty &&
                  s.inFlightRequests.first.kind == 'deactivate')) &&
          s.inFlightRequests.any((r) => r.kind == 'deactivate') &&
          s.pendingReplies.length < maxPendingReplies,
      step: (s) {
        final idx = s.inFlightRequests.indexWhere(
          (r) => r.kind == 'deactivate',
        );
        final req = s.inFlightRequests[idx];
        return s.processRequest(
          idx,
          reply: MediationReply(
            kind: 'deactivated',
            targetId: req.targetId,
            generation: req.generation,
          ),
          activatesSession: false,
        );
      },
    ),
  ];

  @override
  List<FairnessConstraint> get fairness => [
    FairnessConstraint.weakFair('processPlay'),
    FairnessConstraint.weakFair('processDeactivate'),
  ];
}
