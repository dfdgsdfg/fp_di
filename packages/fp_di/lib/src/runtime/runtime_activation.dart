part of 'scope.dart';

// The context that one activation of a node runs against: the runtime
// implementation of `DiContext` from context.dart. It reads the private
// state of the runtime, so it is a part of this library.

final class _RuntimeActivation implements DiContext {
  _RuntimeActivation(this.runtime, this.node) {
    node.activationContext = this;
  }

  final _Runtime runtime;
  final _RuntimeNode node;

  List<_RuntimePublisher>? _staged;
  _RuntimeJournal? _cleanups;
  Set<_RuntimePublisher>? _dependencies;
  Map<IdentityKey, _RuntimePublisher?>? _committed;
  Map<DiCollectionKey<Object?>, List<IdentityKey>>? _committedMembership;

  bool get hasStaged => _staged != null && _staged!.isNotEmpty;
  List<_RuntimePublisher> get staged => _staged ?? const <_RuntimePublisher>[];

  bool get hasCleanups => _cleanups != null && _cleanups!.isNotEmpty;
  _RuntimeJournal get cleanups => _cleanups ?? _RuntimeJournal.empty;

  bool get hasDependencies =>
      _dependencies != null && _dependencies!.isNotEmpty;
  Set<_RuntimePublisher> get dependencies =>
      _dependencies ?? const <_RuntimePublisher>{};

  void recordDependencyPublisher(_RuntimePublisher publisher) {
    (_dependencies ??= <_RuntimePublisher>{}).add(publisher);
  }

  bool get hasCommitted => _committed != null && _committed!.isNotEmpty;
  Map<IdentityKey, _RuntimePublisher?> get committed =>
      _committed ?? const <IdentityKey, _RuntimePublisher?>{};

  void recordCommitted(IdentityKey key, _RuntimePublisher? publisher) {
    (_committed ??= <IdentityKey, _RuntimePublisher?>{})[key] = publisher;
  }

  bool get hasCommittedMembership =>
      _committedMembership != null && _committedMembership!.isNotEmpty;
  Map<DiCollectionKey<Object?>, List<IdentityKey>> get committedMembership =>
      _committedMembership ??
      const <DiCollectionKey<Object?>, List<IdentityKey>>{};

  /// Releases that failed after their activation was gone, which the
  /// cleanup list never saw and so cannot report on its own.
  CoreCause rollback = CoreCause.empty;

  bool tearingDown = false;

  CancelController? _controller;
  bool _controllerDisposed = false;
  RuntimeCancelReason? _cancelReason;

  @pragma('vm:prefer-inline')
  bool get isCanceled =>
      _cancelReason != null || (_controller?.isCancelled ?? false);
  RuntimeCancelReason? get cancelReason => _cancelReason;

  /// Cancels this activation for [reason].
  void cancel(RuntimeCancelReason reason) {
    if (_cancelReason != null) return;
    _cancelReason = reason;
    final controller = _controller;
    if (controller == null) return;
    try {
      controller.cancel(reason.toCancelReason());
    } on Object catch (error, stackTrace) {
      Zone.current.handleUncaughtError(error, stackTrace);
    }
  }

  /// Disposes the lazily allocated controller at most once when the episode
  /// ends.
  void disposeController() {
    if (_controllerDisposed) return;
    _controllerDisposed = true;
    final controller = _controller;
    if (controller == null) return;
    try {
      controller.dispose();
    } on Object catch (error, stackTrace) {
      Zone.current.handleUncaughtError(error, stackTrace);
    }
  }

  /// Lazily creates the [CancelToken] read-only view only when requested by
  /// `Dependency.cancellation()`.
  @override
  CancelToken get cancellation {
    final existing = _controller;
    if (existing != null) return existing.token;
    final created = runtime.createCancelController();
    final why = _cancelReason;
    if (why != null) {
      try {
        created.cancel(why.toCancelReason());
      } on Object catch (error, stackTrace) {
        Zone.current.handleUncaughtError(error, stackTrace);
      }
    }
    _controller = created;
    return created.token;
  }

  @override
  CancelController createCancelController({CancelToken? parent}) =>
      runtime.createCancelController(parent: parent);

  @override
  bool get ownerDisposalRequested =>
      node.disposalRequested || node.deactivating || isCanceled;

  @override
  bool get ownerReleasing => node.deactivating || isCanceled;

  @override
  @pragma('vm:prefer-inline')
  void checkpoint() {
    if (RuntimeFaults.injects(RuntimeDefect.skipCheckpoint)) return;
    if (isCanceled) _throwCanceled();
  }

  @pragma('vm:never-inline')
  Never _throwCanceled() => throw ActivationCanceledException();

  /// Cancels this activation because a value it reads is being withdrawn.
  /// The node then waits for every such withdrawal to finish.
  void cancelForWithdrawal([Iterable<_RuntimeNode>? roots]) {
    cancel(RuntimeCancelReason.withdrawal);
    final pendingRoots =
        roots ??
        [
          for (final pending in runtime.pendingWithdrawals)
            if (pending.reach.any(_reads)) pending.root,
        ];
    for (final root in pendingRoots) {
      runtime.recordAwaiting(node, root);
    }
  }

  bool _reads(_RuntimeNode owner) =>
      coreReadsOwner(node, dependencies, (other) => identical(other, owner));

  /// A read of a publisher whose withdrawal is pending cancels this
  /// activation, so it never commits against a departing value.
  @pragma('vm:prefer-inline')
  void _readOf(_RuntimePublisher publisher) {
    if (runtime.pendingWithdrawals.isEmpty) return;
    _readOfSlow(publisher);
  }

  @pragma('vm:never-inline')
  void _readOfSlow(_RuntimePublisher publisher) {
    final roots = runtime.withdrawalsOf(publisher).toList();
    if (roots.isNotEmpty) cancelForWithdrawal(roots);
  }

  @override
  void checkBranchKeys(
    Set<IdentityKey> requires,
    Set<DiCollectionKey<Object?>> collectionKeys,
  ) {
    List<IdentityKey>? missing;
    for (final key in requires) {
      if (node.resolve(key) == null) (missing ??= <IdentityKey>[]).add(key);
    }
    for (final key in collectionKeys) {
      final contributions = node.contributionKeysOf(key);
      if (contributions.any((c) => node.resolve(c) == null)) {
        (missing ??= <IdentityKey>[]).add(key);
      }
    }
    if (missing != null) throw BranchUnsatisfiedSignal(missing);
  }

  @override
  ({bool present, Object? value}) snapshotOptional(IdentityKey key) {
    assert(
      RuntimeFaults.selfChecksMuted || _inShape(key, node.declaredPlainReads),
      'SelfCheck ReadsWithinShape: ${node.label} reads $key outside its '
      'shape',
    );
    final publisher = node.resolve(key);
    if (publisher == null) {
      recordCommitted(key, null);
      return (present: false, value: null);
    }
    runtime.addDependency(node, publisher, this);
    _readOf(publisher);
    return (present: true, value: publisher.value);
  }

  @override
  ({Object value, bool complete}) snapshotConditionalCollection(
    DiCollectionKey<Object?> key,
  ) {
    assert(
      RuntimeFaults.selfChecksMuted || _inCollectionShape(key),
      'SelfCheck ReadsWithinShape: ${node.label} reads $key outside its '
      'shape',
    );
    final keys = node.contributionKeysOf(key);
    (_committedMembership ??=
            <DiCollectionKey<Object?>, List<IdentityKey>>{})[key] =
        keys;
    var complete = true;
    switch (key) {
      case final DiSetKey<Object?> setKey:
        final result = <Object?>{};
        for (final contribution in keys) {
          final entry = _readContribution(contribution, setKey, strict: false);
          if (entry == null) {
            complete = false;
          } else {
            result.add(entry.$1);
          }
        }
        return (value: Set<Object?>.unmodifiable(result), complete: complete);
      case final DiMapKey<Object?> mapKey:
        final result = <String, Object?>{};
        for (final contribution in keys) {
          final entry = _readContribution(contribution, mapKey, strict: false);
          if (entry == null) {
            complete = false;
          } else {
            result[(contribution as DiMapEntryKey<Object?>).id] = entry.$1;
          }
        }
        return (
          value: Map<String, Object?>.unmodifiable(result),
          complete: complete,
        );
    }
  }

  @override
  T require<T>({TypedIdentityKey<T>? key}) {
    final actual = key ?? TypedIdentityKey<T>();
    assert(
      RuntimeFaults.selfChecksMuted ||
          _inShape(actual, node.declaredRequires) ||
          _inShape(actual, node.conditionalRequires),
      'SelfCheck ReadsWithinShape: ${node.label} requires $actual outside '
      'its shape',
    );
    final publisher = node.resolve(actual);
    if (publisher == null) throw UnavailableKeyException(actual);
    runtime.addDependency(node, publisher, this);
    _readOf(publisher);
    return publisher.value as T;
  }

  @override
  T? maybeGet<T>({TypedIdentityKey<T>? key}) {
    final actual = key ?? TypedIdentityKey<T>();
    assert(
      RuntimeFaults.selfChecksMuted ||
          _inShape(actual, node.declaredPlainReads),
      'SelfCheck ReadsWithinShape: ${node.label} reads $actual outside its '
      'shape',
    );
    final publisher = node.resolve(actual);
    // A key read while unbound is still tracked, so the node reloads when a
    // publisher for it later appears, and records explicit null in `committed`.
    if (publisher == null) {
      recordCommitted(actual, null);
      return null;
    }
    runtime.addDependency(node, publisher, this);
    _readOf(publisher);
    return publisher.value as T;
  }

  @override
  T publish<T>(T value, {required TypedIdentityKey<T> key}) {
    _ensureActivating('publish');
    if (key.isUnreachable) throw UnreachableKeyError(key);
    if (node.scope.bindings.containsKey(key) ||
        (_staged != null &&
            _staged!.any((publisher) => publisher.key == key))) {
      throw DuplicateKeyError(key);
    }
    (_staged ??= <_RuntimePublisher>[]).add(
      _RuntimePublisher(key, value, node.scope, node),
    );
    return value;
  }

  @override
  Set<T> readSet<T>(DiSetKey<T> key, {required bool strict}) {
    assert(
      RuntimeFaults.selfChecksMuted || _inCollectionShape(key),
      'SelfCheck ReadsWithinShape: ${node.label} reads the set $key outside '
      'its shape',
    );
    final keys = node.contributionKeysOf(key);
    (_committedMembership ??=
            <DiCollectionKey<Object?>, List<IdentityKey>>{})[key] =
        keys;
    final result = <T>{};
    for (final contribution in keys) {
      final value = _readContribution(contribution, key, strict: strict);
      if (value != null) result.add(value.$1 as T);
    }
    return Set<T>.unmodifiable(result);
  }

  @override
  Map<String, T> readMap<T>(DiMapKey<T> key, {required bool strict}) {
    assert(
      RuntimeFaults.selfChecksMuted || _inCollectionShape(key),
      'SelfCheck ReadsWithinShape: ${node.label} reads the map $key outside '
      'its shape',
    );
    final keys = node.contributionKeysOf(key);
    (_committedMembership ??=
            <DiCollectionKey<Object?>, List<IdentityKey>>{})[key] =
        keys;
    final result = <String, T>{};
    for (final contribution in keys) {
      final value = _readContribution(contribution, key, strict: strict);
      if (value != null) {
        result[(contribution as DiMapEntryKey<Object?>).id] = value.$1 as T;
      }
    }
    return Map<String, T>.unmodifiable(result);
  }

  /// Whether [key] is in [declared], a key set of the shape of the node. The
  /// fault compares the read with an empty shape.
  bool _inShape(IdentityKey key, Set<IdentityKey> declared) =>
      !RuntimeFaults.breaks(RuntimeSelfCheckFault.readsWithinShape) &&
      declared.contains(key);

  /// Whether [key] is a collection key in the shape of the node.
  bool _inCollectionShape(DiCollectionKey<Object?> key) =>
      !RuntimeFaults.breaks(RuntimeSelfCheckFault.readsWithinShape) &&
      (node.collectionKeys.contains(key) ||
          node.conditionalCollectionKeys.contains(key) ||
          node.optionalCollectionKeys.contains(key));

  /// The value of the publisher of [contribution], tracked as a plain read, or
  /// null when it does not resolve and [strict] is false.
  (Object?,)? _readContribution(
    IdentityKey contribution,
    DiCollectionKey<Object?> collection, {
    required bool strict,
  }) {
    final publisher = node.resolve(contribution);
    if (publisher == null) {
      if (strict) throw UnavailableKeyException(collection);
      recordCommitted(contribution, null);
      return null;
    }
    runtime.addDependency(node, publisher, this);
    _readOf(publisher);
    return (publisher.value,);
  }

  @override
  void contribute(Object? value) {
    _ensureActivating('contribute');
    final key = node.contributionKey;
    if (key == null) throw OutsideActivationError('contribute');
    (_staged ??= <_RuntimePublisher>[]).add(
      _RuntimePublisher(key, value, node.scope, node),
    );
  }

  @override
  FutureOr<A> acquire<A>(
    FutureOr<A> Function() create, {
    FutureOr<void> Function(A value)? dispose,
  }) {
    _ensureActivating('acquire');
    final leaseOrFuture = createLease(create, dispose);
    if (leaseOrFuture is Future<Lease<A>>) {
      return _finishAcquireAsync<A>(leaseOrFuture);
    }
    return _finishAcquireSync<A>(leaseOrFuture);
  }

  Future<A> _finishAcquireAsync<A>(Future<Lease<A>> pending) async {
    final lease = await pending;
    return _finishAcquireSync<A>(lease);
  }

  FutureOr<A> _finishAcquireSync<A>(Lease<A> lease) {
    // Every step runs in order, so no public use closes the activation while
    // an acquisition is in flight. The fault closes it and removes the guard.
    if (RuntimeFaults.breaks(RuntimeSelfCheckFault.closedActivation)) {
      tearingDown = true;
    } else if (!_activating) {
      return _abortClosedAcquire<A>(lease);
    }
    assert(
      RuntimeFaults.selfChecksMuted || _activating,
      'SelfCheck ClosedActivation: an acquisition of ${node.label} joins the '
      'journal of a closed activation',
    );
    (_cleanups ??= _RuntimeJournal()).record(lease.dispose);
    return lease.value;
  }

  Future<A> _abortClosedAcquire<A>(Lease<A> lease) async {
    // The activation is gone; the lease would otherwise leak.
    try {
      await lease.dispose();
    } on Object catch (error, stackTrace) {
      rollback = rollback.then(
        CoreDie(DisposeFailure('acquire', error, stackTrace)),
      );
    }
    throw OutsideActivationError('acquire');
  }

  /// Whether this activation is the open episode of its node. An activation
  /// that committed, failed, or rolled back is closed even while its node
  /// still exists, so a late request from it never reaches the node.
  bool get _activating =>
      identical(node.inFlight, this) &&
      !tearingDown &&
      !node.deactivating &&
      !node.removed;

  void _ensureActivating(String operation) {
    if (!_activating) throw OutsideActivationError(operation);
  }
}
