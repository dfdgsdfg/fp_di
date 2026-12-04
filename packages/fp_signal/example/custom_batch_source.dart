// Implementing BatchSignalNotifiable for a custom rank-0 source that
// shares SignalBatch batches with MutableSignal and external Signals.
import 'package:fp_signal/fp_signal.dart';

/// Custom host batch participant scheduling commits onto [SignalBatch].
final class _HostCounter implements BatchSignalNotifiable<int> {
  _HostCounter(this._committed, {this.debugLabel});

  int _committed;
  int? _staged;
  bool _hasStaged = false;
  int _version = 0;
  final List<SignalListener> _listeners = <SignalListener>[];

  @override
  final String? debugLabel;

  @override
  int get version => _version;

  @override
  int get value => _hasStaged ? _staged! : _committed;

  @override
  void addListener(SignalListener listener) => _listeners.add(listener);

  @override
  void removeListener(SignalListener listener) => _listeners.remove(listener);

  void write(int next) {
    _staged = next;
    _hasStaged = true;
    SignalBatch.schedule(this);
  }

  /// Phase 1a: commits the staged write and reports whether to notify.
  @override
  bool commitBatch() {
    if (!_hasStaged) return false;
    final next = _staged!;
    _staged = null;
    _hasStaged = false;
    if (_committed == next) return false;
    _committed = next;
    _version++;
    return _listeners.isNotEmpty;
  }

  /// Phase 1b: runs after every source of the wave committed.
  @override
  void notifyBatchListeners() {
    for (final listener in List<SignalListener>.of(_listeners)) {
      if (_listeners.contains(listener)) {
        listener();
      }
    }
  }

  /// Abort cleanup: drops a staged write that did not commit.
  @override
  void discardStaged() {
    _staged = null;
    _hasStaged = false;
  }

  void dispose() => _listeners.clear();
}

/// Plain external [Signal] unaware of [SignalBatch] or [BatchSignalNotifiable].
final class _ExternalFlag implements Signal<bool> {
  _ExternalFlag(this._value);

  bool _value;
  final List<SignalListener> _listeners = <SignalListener>[];

  @override
  bool get value => _value;

  set value(bool next) {
    if (_value == next) return;
    _value = next;
    for (final listener in List<SignalListener>.of(_listeners)) {
      if (_listeners.contains(listener)) {
        listener();
      }
    }
  }

  @override
  void addListener(SignalListener listener) => _listeners.add(listener);

  @override
  void removeListener(SignalListener listener) => _listeners.remove(listener);

  void dispose() => _listeners.clear();
}

void main() {
  final custom = _HostCounter(1, debugLabel: 'hostCounter');
  final builtIn = MutableSignal<int>(10, debugLabel: 'builtIn');
  final external = _ExternalFlag(false);

  var combineCount = 0;
  final summary = CombiningSignal3<int, int, bool, String>(
    source1: custom,
    source2: builtIn,
    source3: external,
    combiner: (int c, int b, bool flag) {
      combineCount++;
      return 'c=$c, b=$b, flag=$flag';
    },
  );

  void onSummary() => print('  summary -> ${summary.value}');
  summary.addListener(onSummary);
  print('Initial: ${summary.value} (evals=$combineCount)');

  SignalBatch.run(() {
    custom.write(2);
    builtIn.value = 20;
    external.value = true;
  });
  print('After batch: ${summary.value} (evals=$combineCount)');

  summary.removeListener(onSummary);
  custom.dispose();
  builtIn.dispose();
  external.dispose();
}
