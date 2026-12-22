part of 'scope.dart';

// The state that the runtime keeps for each node and publication. A member
// that only reads the state delegates to a rule of `core/`. The state of a
// scope is `_RuntimeScope` in scope.dart, and the context of one activation
// is `_RuntimeActivation` in runtime_activation.dart.

/// The key under which one declared set contribution publishes. Each
/// declaration has its own key, so every contribution is one binding of one
/// key in one scope. It never leaves the runtime: `NodeState.key` is null for a
/// contribution.
final class _DiContributionKey implements DiKeyBase {
  _DiContributionKey(this.set);

  final DiSetKey<Object?> set;
  final UniqueIdentityKey _contributionKey = UniqueIdentityKey('contribution');

  @override
  Type get type => set.type;

  @override
  String? get name => null;

  @override
  IdentityKey get identityKey => set.identityKey / _contributionKey;

  @override
  String toString() => 'contribution to $set';
}

/// The journal positions whose release started, for each activation. Only the
/// `ReleaseAtMostOnce` self-check touches it, inside an `assert`.
final Expando<Set<int>> _releaseStarts = Expando<Set<int>>('release starts');

/// Records that the release of journal entry [position] of [episode] starts,
/// and tells whether it is the first start. A release without an episode has
/// nothing to record.
bool _startRelease(_RuntimeActivation? episode, int position) {
  if (episode == null) return true;
  return (_releaseStarts[episode] ??= <int>{}).add(position);
}

/// The shared result of a disposal, and whether it completed.
///
/// Each call that joins the disposal of a scope or of a node gets [result].
/// A call after [finished] gets nothing.
final class _RuntimeDisposal {
  /// Records that [result] completed, with a value or with an error, when it
  /// does. The constructor registers the record before any caller reads
  /// [result].
  _RuntimeDisposal(this.result) {
    result.then<void>(
      (_) => finished = true,
      onError: (Object _) => finished = true,
    );
  }

  /// The result of the disposal. It completes after the whole mutation, which
  /// can still run after the scope is marked disposed.
  final Future<void> result;

  /// Whether [result] completed.
  bool finished = false;
}

/// A scope disposal that was requested and waits for the open holds of its
/// subtree. The disposal mutation is not on the queue yet.
final class _RuntimeParkedDisposal {
  _RuntimeParkedDisposal({
    required this.queue,
    required this.result,
    required this.timer,
  });

  /// Puts the disposal mutation on the queue. The argument lists the holds
  /// that a call ignores.
  final void Function([List<HoldState> ignored]) queue;

  /// The result that the waiting `dispose` call returned. A disposal of an
  /// ancestor that releases the scope completes it.
  final Completer<void> result;

  /// Reports a long wait to the listener of slow work, or null.
  final Timer? timer;
}

/// A withdrawal that was requested and has not finished: the disposal of
/// [root], and the nodes that the disposal deactivates.
final class _RuntimeWithdrawal {
  _RuntimeWithdrawal(this.root, this.reach);

  /// The node whose disposal was requested.
  final _RuntimeNode root;

  /// [root] and every node that its withdrawal deactivates, as of the
  /// request.
  final Set<_RuntimeNode> reach;

  /// Whether this withdrawal withdraws the values that [owner] published.
  bool reaches(_RuntimeNode owner) => reach.contains(owner);
}

final class _RuntimePublisher implements CorePublisher<_RuntimeNode> {
  _RuntimePublisher(this.key, this.value, this.scope, this.owner);

  final DiKeyBase key;
  final Object? value;
  final _RuntimeScope scope;
  @override
  final _RuntimeNode owner;
  @override
  final Set<_RuntimeNode> dependents = <_RuntimeNode>{};
  @override
  bool available = true;
}

final class _RuntimeNode
    implements CoreNode<_RuntimeScope, _RuntimePublisher, _RuntimeNode> {
  _RuntimeNode({
    required this.id,
    required this.scope,
    required this.label,
    required this.run,
    required this.declaredRequires,
    required this.conditionalRequires,
    required this.declaredOptional,
    required this.declaredPlainReads,
    required this.declaredPublishes,
    required this.declarationIndex,
    required this.publicKey,
    this.collectionKeys = const {},
    this.conditionalCollectionKeys = const {},
    this.optionalCollectionKeys = const {},
    this.contributionKey,
  });

  @override
  final int id;
  @override
  final _RuntimeScope scope;
  @override
  final String label;
  final FutureOr<Object?> Function(DiContext context) run;

  @override
  final Set<DiKeyBase> declaredRequires;
  @override
  final Set<DiKeyBase> conditionalRequires;
  final Set<DiKeyBase> declaredOptional;

  /// Every plain key that this node can read (`Under` and `Over`).
  @override
  final Set<DiKeyBase> declaredPlainReads;
  @override
  final Set<DiKeyBase> declaredPublishes;

  /// The position of the component of this node in the module of its scope.
  @override
  final int declarationIndex;

  /// The collection keys that this node reads strictly, conditionally, and
  /// optionally. Their contribution keys are expanded against the current
  /// membership each time, not captured here, because a disposal removes a
  /// contribution.
  @override
  final Set<DiCollectionKey<Object?>> collectionKeys;
  @override
  final Set<DiCollectionKey<Object?>> conditionalCollectionKeys;
  @override
  final Set<DiCollectionKey<Object?>> optionalCollectionKeys;

  /// The contribution key of a set contribution, or null.
  final _DiContributionKey? contributionKey;

  @override
  DiSetKey<Object?>? get contributionSet => contributionKey?.set;

  /// The key of the component, which `NodeState.key` shows, or null. A
  /// contribution key is never one.
  @override
  final DiKeyBase? publicKey;

  /// The collection that this node contributes to, as a set contribution or
  /// a map entry, or null. Its commit, its withdrawal, and its removal can
  /// change the `missing` keys of a strict reader of that collection.
  late final DiCollectionKey<Object?>? contributesTo =
      contributionKey?.set ??
      switch (publicKey) {
        final DiMapEntryKey<Object?> entry => entry.mapKey,
        _ => null,
      };

  /// For each strict collection read that is missing in the state of this
  /// node, one contribution key that the runtime found unresolved, with its
  /// position in [membership]. The state of this node cannot lose that
  /// collection key before this contribution key resolves or leaves, so the
  /// runtime refreshes the node only then. Only `_Runtime._track` writes it.
  @override
  Map<DiCollectionKey<Object?>, ({DiKeyBase key, int index})> witnesses =
      const {};

  /// The contribution keys of each strict collection read, as
  /// [contributionKeysOf] returned them at [membershipVersion]. Only
  /// `_Runtime._track` reads and writes the two fields.
  Map<DiCollectionKey<Object?>, List<DiKeyBase>>? _membership;
  Map<DiCollectionKey<Object?>, List<DiKeyBase>> get membership =>
      _membership ??= <DiCollectionKey<Object?>, List<DiKeyBase>>{};
  void clearMembership() => _membership?.clear();
  int membershipVersion = -1;

  /// Cached observable state fields; [NodeState] is materialized lazily on read
  /// when [state] is accessed.
  NodeState? _state;
  NodePhase _statePhase = NodePhase.waiting;
  int _stateCommits = 0;
  ActivationException? _stateException;
  List<DiKeyBase> _stateMissing = const <DiKeyBase>[];

  /// The state of this node in the state of the runtime. Materialized lazily
  /// from fields written by `_Runtime._syncNodeState`, so each public read of a
  /// node agrees with `Scope.state`.
  @override
  NodeState get state => _state ??= createNodeState(
    id: id,
    label: label,
    key: publicKey,
    phase: _statePhase,
    missing: _stateMissing,
    activationException: _stateException,
    commits: _stateCommits,
  );

  /// The number of activations that this node committed.
  @override
  int commits = 0;

  static const int _flagActive = 1 << 0;
  static const int _flagRemoved = 1 << 1;
  static const int _flagDeactivating = 1 << 2;
  static const int _flagDoomed = 1 << 3;
  static const int _flagDisposeRequested = 1 << 4;
  static const int _flagReactivationBlocked = 1 << 5;

  int _flags = 0;

  bool _hasFlag(int bit) => (_flags & bit) != 0;
  void _setFlag(int bit, bool value) {
    _flags = value ? (_flags | bit) : (_flags & ~bit);
  }

  /// An activation of this node failed while `initialize` of its scope runs.
  /// The rollback of that call disposes the node, so its phase stays
  /// `activating` until then.
  @override
  bool get doomed => _hasFlag(_flagDoomed);
  set doomed(bool value) => _setFlag(_flagDoomed, value);

  Object? value;
  _RuntimeJournal cleanups = _RuntimeJournal.empty;
  @override
  Set<_RuntimePublisher> dependencies = const <_RuntimePublisher>{};

  /// The number of entries in the committed `dependencies` of all nodes whose
  /// publisher this node owns. When it is zero, no walk over the committed
  /// reads reaches this node, so the cycle check of its reads skips the walk.
  /// Only `_Runtime.commitDependencies` and `_Runtime.clearDependencies`
  /// change it.
  int committedReaders = 0;
  @override
  List<_RuntimePublisher> publishers = const <_RuntimePublisher>[];
  @override
  Map<DiKeyBase, _RuntimePublisher?> committed =
      const <DiKeyBase, _RuntimePublisher?>{};

  /// The membership of each collection read at the committed activation.
  @override
  Map<DiCollectionKey<Object?>, List<DiKeyBase>> committedMembership =
      const <DiCollectionKey<Object?>, List<DiKeyBase>>{};

  /// Wait target recorded when a chosen selective branch lacks keys.
  @override
  CoreDynamicWaitTarget<_RuntimePublisher>? dynamicWaitTarget;
  Set<DiKeyBase>? dynamicIndexedKeys;
  Set<DiCollectionKey<Object?>>? dynamicIndexedCollections;

  /// Whether this node is parked on a selective [dynamicWaitTarget] whose
  /// wakeup condition has not yet fired.
  bool get isDynamicallyParked =>
      dynamicWaitTarget != null && !coreDynamicWaitChanged(this);

  _RuntimeActivation? activationContext;

  /// The activation that is running now, or null.
  _RuntimeActivation? inFlight;

  @override
  bool get activationInFlight => inFlight != null;

  /// `ComponentNode.dispose` was called for this node.
  bool get disposeRequested => _hasFlag(_flagDisposeRequested);
  set disposeRequested(bool value) => _setFlag(_flagDisposeRequested, value);

  /// The disposal that the first `ComponentNode.dispose` call started.
  _RuntimeDisposal? disposal;

  /// The withdrawals that canceled an activation of this node and have not
  /// finished. The node stays inactive until the set is empty.
  Set<_RuntimeNode>? _awaiting;

  bool get hasAwaiting => _awaiting != null && _awaiting!.isNotEmpty;
  Set<_RuntimeNode> get awaiting => _awaiting ?? const <_RuntimeNode>{};

  void addAwaiting(_RuntimeNode root) {
    (_awaiting ??= <_RuntimeNode>{}).add(root);
  }

  bool removeAwaiting(_RuntimeNode root) {
    final waiting = _awaiting;
    if (waiting == null) return false;
    final removedRoot = waiting.remove(root);
    if (waiting.isEmpty) _awaiting = null;
    return removedRoot;
  }

  /// Whether the disposal of this node, its scope, or an ancestor was
  /// requested.
  bool get disposalRequested => disposeRequested || scope.disposalRequested;
  @override
  bool get removed => _hasFlag(_flagRemoved);
  set removed(bool value) => _setFlag(_flagRemoved, value);
  @override
  bool get active => _hasFlag(_flagActive);
  set active(bool value) => _setFlag(_flagActive, value);
  @override
  bool get reactivationBlocked => _hasFlag(_flagReactivationBlocked);
  set reactivationBlocked(bool value) =>
      _setFlag(_flagReactivationBlocked, value);

  /// The failure of the last activation of this node, when that activation
  /// failed and was not canceled. Only `_Runtime._syncNodeState` and
  /// `_Runtime.activationExceptionOf` read it; no decision of the runtime does.
  @override
  ActivationException? activationException;
  @override
  bool get deactivating => _hasFlag(_flagDeactivating);
  set deactivating(bool value) => _setFlag(_flagDeactivating, value);

  /// The next commit that `ComponentNode.whenActive` callers wait for.
  /// The callers of one zone share one completer, so repeated reads do not
  /// grow state. A completer completes by a microtask of the zone that created
  /// it, so a caller of another zone cannot share it: that zone can be dead.
  Map<Zone, Completer<Object?>>? activationWaiters;

  /// The nearest available publisher of [key] that this node does not own.
  @override
  _RuntimePublisher? resolve(DiKeyBase key) =>
      scope.resolve(key, excludeOwner: this);

  /// The contribution keys of [key] that this node reads, as
  /// [coreContributionKeysOf] computes them.
  List<DiKeyBase> contributionKeysOf(DiCollectionKey<Object?> key) =>
      coreContributionKeysOf(this, key);

  /// Every key whose publisher identity this node is bound to now: its plain
  /// reads and the contribution keys of its collection reads.
  Iterable<DiKeyBase> get plainReads => corePlainReads(this);

  /// Whether every declared requirement of this node resolves now, and
  /// every contribution key of each of its strict collection reads.
  bool get satisfied => coreSatisfied(this);

  /// For each strict collection read with a contribution key that does not
  /// resolve now, the last such contribution key.
  Map<DiCollectionKey<Object?>, DiKeyBase> get unresolvedContributions =>
      coreUnresolvedContributions(this);

  /// The keys gating this node that do not resolve now, in a stable order:
  /// its required keys, then each strict collection key with a contribution
  /// key that does not resolve.
  List<DiKeyBase> get unmet => coreUnmet(this);
}
