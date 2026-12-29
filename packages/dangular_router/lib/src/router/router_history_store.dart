import 'dart:collection';

import 'package:dangular_state_machine/dangular_state_machine.dart';
import 'package:fp_path/fp_path.dart';

import '../route/contract.dart';
import 'contract.dart';

/// Origin that produced a recorded [RouterHistoryEntry].
enum RouterHistorySource {
  /// Initial stack captured when [RouterHistoryStore] started observing.
  initial,

  /// Updated stack emitted by the observed [NavigationRouter].
  router,
}

/// Immutable snapshot of one observed navigation stack transition.
final class RouterHistoryEntry {
  /// Creates a [RouterHistoryEntry].
  RouterHistoryEntry({
    required this.sequence,
    required this.occurredAt,
    required this.source,
    required List<NavigationRoute> stack,
  }) : stack = List<NavigationRoute>.unmodifiable(stack);

  /// Zero-based monotonic sequence number within this store.
  final int sequence;

  /// Wall-clock timestamp when the snapshot was captured.
  final DateTime occurredAt;

  /// Source category for this entry.
  final RouterHistorySource source;

  /// Route stack ordered from root to top.
  final List<NavigationRoute> stack;

  /// Topmost route in [stack], or `null` if empty.
  NavigationRoute? get currentRoute => stack.isEmpty ? null : stack.last;

  /// Canonical path of [currentRoute].
  CanonicalPath<Object?>? get currentPath => currentRoute?.path;

  /// Pattern path of [currentRoute].
  PatternPath<Object?>? get currentPatternPath => currentRoute?.patternPath;

  @override
  String toString() =>
      'RouterHistoryEntry(seq=$sequence, source=$source, '
      'path=$currentPath, stack=[${stack.map((r) => r.path).join(', ')}])';
}

/// Immutable collection of recorded [RouterHistoryEntry] records.
final class RouterHistorySnapshot {
  /// Creates a [RouterHistorySnapshot] with an unmodifiable [entries] list.
  RouterHistorySnapshot({List<RouterHistoryEntry> entries = const []})
    : entries = List<RouterHistoryEntry>.unmodifiable(entries);

  /// Ordered entries from oldest (`first`) to newest (`last`).
  final List<RouterHistoryEntry> entries;

  /// Whether [entries] is empty.
  bool get isEmpty => entries.isEmpty;

  /// Whether at least one entry is recorded.
  bool get isNotEmpty => entries.isNotEmpty;

  /// Number of recorded entries.
  int get length => entries.length;

  /// Most recent recorded entry, or `null` if empty.
  RouterHistoryEntry? get latest => entries.isEmpty ? null : entries.last;

  /// Second most recent entry, or `null` when fewer than two entries exist.
  RouterHistoryEntry? get previous =>
      entries.length < 2 ? null : entries[entries.length - 2];

  /// Returns entries whose top route matches [pattern].
  List<RouterHistoryEntry> matchingPattern(PatternPath<Object?> pattern) =>
      List<RouterHistoryEntry>.unmodifiable(
        entries.where((entry) => entry.currentPatternPath == pattern),
      );
}

/// Bounded ring-buffer store recording stack transitions of a
/// [NavigationRouter].
final class RouterHistoryStore {
  /// Creates a [RouterHistoryStore] observing [router] up to [maxEntries].
  RouterHistoryStore(NavigationRouter router, {int maxEntries = 100})
    : assert(maxEntries > 0, 'maxEntries must be positive'),
      _router = router,
      _maxEntries = maxEntries,
      _emitter = SeededStateEmitter<RouterHistorySnapshot>(
        initialState: RouterHistorySnapshot(),
      ) {
    _record(router.currentState, RouterHistorySource.initial);
    _unlisten = router.state.listen(_onStateChanged);
  }

  final int _maxEntries;
  final Queue<RouterHistoryEntry> _entries = Queue<RouterHistoryEntry>();
  final SeededStateEmitter<RouterHistorySnapshot> _emitter;

  NavigationRouter? _router;
  VoidCallback? _unlisten;
  List<NavigationRoute>? _lastStack;
  int? _lastScopeGeneration;
  IdentityKey? _lastPageIdentityPrefix;
  int _sequence = 0;
  bool _disposed = false;

  /// Observable seeded state source of [RouterHistorySnapshot].
  SeededStateSource<RouterHistorySnapshot> get state => _emitter;

  /// Current synchronous [RouterHistorySnapshot].
  RouterHistorySnapshot get current => _emitter.value;

  /// Whether [dispose] has been called.
  bool get isDisposed => _disposed;

  void _onStateChanged(RouterState next) {
    if (_disposed || _router == null) return;
    if (_lastScopeGeneration == next.scopeGeneration &&
        _lastPageIdentityPrefix == next.pageIdentityPrefix &&
        _sameStack(_lastStack, next.stack)) {
      return;
    }
    _record(next, RouterHistorySource.router);
  }

  static bool _sameStack(
    List<NavigationRoute>? previous,
    List<NavigationRoute> next,
  ) {
    if (previous == null) return false;
    if (identical(previous, next)) return true;
    if (previous.length != next.length) return false;
    for (var i = 0; i < previous.length; i++) {
      if (previous[i].key != next[i].key ||
          previous[i].path != next[i].path ||
          previous[i].patternPath != next[i].patternPath) {
        return false;
      }
    }
    return true;
  }

  void _record(RouterState state, RouterHistorySource source) {
    _lastStack = state.stack;
    _lastScopeGeneration = state.scopeGeneration;
    _lastPageIdentityPrefix = state.pageIdentityPrefix;
    _entries.addLast(
      RouterHistoryEntry(
        sequence: _sequence++,
        occurredAt: DateTime.now(),
        source: source,
        stack: state.stack,
      ),
    );
    while (_entries.length > _maxEntries) {
      _entries.removeFirst();
    }
    _emitSnapshot();
  }

  void _emitSnapshot() {
    if (_disposed) return;
    _emitter.emit(RouterHistorySnapshot(entries: _entries.toList()));
  }

  /// Clears all recorded history entries while continuing to observe.
  void clear() {
    if (_disposed) return;
    _entries.clear();
    _lastStack = null;
    _lastScopeGeneration = null;
    _lastPageIdentityPrefix = null;
    _emitSnapshot();
  }

  /// Detaches listeners, clears entries, and closes [state] idempotently.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _unlisten?.call();
    _unlisten = null;
    _router = null;
    _lastStack = null;
    _lastScopeGeneration = null;
    _lastPageIdentityPrefix = null;
    _entries.clear();
    // Overwrite the emitter's retained snapshot so a held disposed store cannot
    // pin evicted NavigationRoute payloads in memory.
    _emitter.emit(RouterHistorySnapshot());
    _emitter.close();
  }
}
