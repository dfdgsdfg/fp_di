import 'temporal_snapshot.dart';

/// Fixed-capacity ring buffer storing the most recent trace snapshots in O(1).
final class TraceRingBuffer<T> {
  /// Maximum number of items retained by this ring buffer.
  final int capacity;
  final List<T?> _buffer;
  int _head = 0;
  int _length = 0;

  /// Creates a ring buffer with positive [capacity].
  TraceRingBuffer(this.capacity)
    : assert(capacity > 0, 'capacity must be positive'),
      _buffer = List<T?>.filled(capacity, null);

  /// Current number of stored items.
  int get length => _length;

  /// Whether no items are currently stored.
  bool get isEmpty => _length == 0;

  /// Appends [item], evicting the oldest entry if full.
  @pragma('vm:prefer-inline')
  void add(T item) {
    var index = _head + _length;
    if (index >= capacity) index -= capacity;
    _buffer[index] = item;
    if (_length < capacity) {
      _length++;
    } else {
      final nextHead = _head + 1;
      _head = nextHead == capacity ? 0 : nextHead;
    }
  }

  /// Returns an unmodifiable snapshot list ordered from oldest to newest.
  List<T> toList() {
    final result = <T>[];
    for (var i = 0; i < _length; i++) {
      result.add(_buffer[(_head + i) % capacity] as T);
    }
    return List<T>.unmodifiable(result);
  }

  /// Removes all stored entries and resets indices.
  void clear() {
    _buffer.fillRange(0, capacity, null);
    _head = 0;
    _length = 0;
  }
}

/// Violation raised when a temporal property fails at runtime or in tests.
///
/// Extends [AssertionError] so it integrates natively with Dart's `assert`,
/// `dart test`, and `flutter_test`.
final class TemporalViolation extends AssertionError {
  /// Name of the monitor that detected the violation.
  final String monitorName;

  /// Name of the violated property.
  final String propertyName;

  /// Kind label of the violated property (e.g. `Always`, `LeadsTo`).
  final String propertyKind;

  /// Human-readable description of the violated formula.
  final String formulaDescription;

  /// Explanation of why the property failed.
  final String reason;

  /// Trace step index at which the violation occurred.
  final int stepIndex;

  /// Formatted trace lines leading up to and including the failing step.
  final List<String> formattedTrace;

  /// Creates a [TemporalViolation] with a preformatted trace.
  TemporalViolation({
    required this.monitorName,
    required this.propertyName,
    required this.propertyKind,
    required this.formulaDescription,
    required this.reason,
    required this.stepIndex,
    required this.formattedTrace,
  }) : super(
         _formatMessage(
           monitorName: monitorName,
           propertyName: propertyName,
           propertyKind: propertyKind,
           formulaDescription: formulaDescription,
           reason: reason,
           stepIndex: stepIndex,
           formattedTrace: formattedTrace,
         ),
       );

  /// Formats [trace] snapshots into a [TemporalViolation].
  @pragma('vm:never-inline')
  factory TemporalViolation.fromSnapshots({
    required String monitorName,
    required String propertyName,
    required String propertyKind,
    required String formulaDescription,
    required String reason,
    required int stepIndex,
    required List<TemporalSnapshot<dynamic, dynamic, dynamic, dynamic, dynamic>>
    trace,
  }) => TemporalViolation(
    monitorName: monitorName,
    propertyName: propertyName,
    propertyKind: propertyKind,
    formulaDescription: formulaDescription,
    reason: reason,
    stepIndex: stepIndex,
    formattedTrace: [for (final s in trace) s.formatStep()],
  );

  @pragma('vm:never-inline')
  static String _formatMessage({
    required String monitorName,
    required String propertyName,
    required String propertyKind,
    required String formulaDescription,
    required String reason,
    required int stepIndex,
    required List<String> formattedTrace,
  }) {
    final buf = StringBuffer()
      ..writeln(
        '[TemporalViolation] $monitorName :: $propertyName ($propertyKind)',
      )
      ..writeln('  Formula: $formulaDescription')
      ..writeln('  Reason:  $reason (at step #$stepIndex)')
      ..writeln('  Trace (last ${formattedTrace.length} steps):');
    for (var i = 0; i < formattedTrace.length; i++) {
      final isLast = i == formattedTrace.length - 1;
      final marker = isLast ? '  <-- violated here' : '';
      buf.writeln('    ${formattedTrace[i]}$marker');
    }
    return buf.toString();
  }
}
