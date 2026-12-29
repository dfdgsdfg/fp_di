part of 'engine.dart';

/// Mutable evaluation and subscription state allocated lazily on demand for an
/// active or cached [_DerivedSignal].
final class _DerivedRuntime<TOut> {
  _DerivedRuntime(int inputCount, {required bool hasExternalInput})
    : lastVersions = inputCount == 0
          ? const <int>[]
          : List<int>.filled(inputCount, -1),
      lastExternalSnapshots = (!hasExternalInput || inputCount == 0)
          ? const <Object?>[]
          : List<Object?>.filled(inputCount, null);

  final _ListenerList listeners = _ListenerList();
  final _DerivedChildList derivedChildren = _DerivedChildList();
  final List<int> lastVersions;
  final List<Object?> lastExternalSnapshots;
  _DerivedSignal<Object?>? singleDerivedChild;

  bool isAttached = false;
  bool isAttaching = false;
  List<SignalListener>? pendingAttachListeners;
  bool hasValue = false;
  TOut? cachedValue;
  bool pendingNotify = false;
  bool enqueued = false;
  bool enqueuedNextWave = false;
  bool deferredBranchDirty = false;
  int settledCommitEpoch = 0;
  int lastPullVisitEpoch = 0;
  int lastDetachedVisitEpoch = 0;
  int detachedEnterEpoch = 0;
  int validatedGlobalVersion = _kUnvalidatedGlobalVersion;
  int cachedBranchSlot = -1;
  Signal<Object?>? attachedBranch;

  void syncAttachmentState() {
    isAttached = listeners.isNotEmpty || derivedChildren.isNotEmpty;
    singleDerivedChild = listeners.isEmpty
        ? derivedChildren.singleOrNull
        : null;
  }
}
