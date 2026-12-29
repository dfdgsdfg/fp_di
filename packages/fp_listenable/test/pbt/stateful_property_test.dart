// Stateful model-based property tests for fp_listenable (V-T-RT-VL-007).
//
// Environment variables:
//   FP_LISTENABLE_SEED    run seed (default 20261204)
//   FP_LISTENABLE_GRAPHS  number of generated DAGs (default 6)
//   FP_LISTENABLE_CYCLES  cycles per graph (default 25)
//   FP_LISTENABLE_STEPS   max commands per cycle (default 30)
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_listenable/fp_listenable.dart';
import 'package:fp_listenable/tooling.dart';
import 'package:temporal_prop/temporal_prop.dart';

int _env(String name, int fallback, {int? min}) {
  final text = Platform.environment[name];
  if (text == null) return fallback;
  final value = int.tryParse(text.trim());
  if (value == null) {
    throw ArgumentError.value(text, name, 'is not an integer');
  }
  if (min != null && value < min) {
    throw ArgumentError.value(text, name, 'must be at least $min');
  }
  return value;
}

abstract final class _Coverage {
  static int writes = 0;
  static int batches = 0;
  static int coalesces = 0;
  static int attaches = 0;
  static int detaches = 0;
  static int detachedReads = 0;
  static int midFlushPulls = 0;
  static int reentrantWrites = 0;
  static int equalSuppressions = 0;
  static int disposals = 0;
  static int shapeChecks = 0;
  static int nestedFlushBatches = 0;
  static int pullThenExternalWrites = 0;
  static int errorIsolations = 0;
  static int duplicateListenerRemovals = 0;

  static List<String> missing() => <String>[
    if (writes == 0) 'writes',
    if (batches == 0) 'batches',
    if (coalesces == 0) 'coalesces',
    if (attaches == 0) 'attaches',
    if (detaches == 0) 'detaches',
    if (detachedReads == 0) 'detachedReads',
    if (midFlushPulls == 0) 'midFlushPulls',
    if (reentrantWrites == 0) 'reentrantWrites',
    if (equalSuppressions == 0) 'equalSuppressions',
    if (disposals == 0) 'disposals',
    if (shapeChecks == 0) 'shapeChecks',
    if (nestedFlushBatches == 0) 'nestedFlushBatches',
    if (pullThenExternalWrites == 0) 'pullThenExternalWrites',
    if (errorIsolations == 0) 'errorIsolations',
    if (duplicateListenerRemovals == 0) 'duplicateListenerRemovals',
  ];
}

final class _InjectedPbtError implements Exception {
  const _InjectedPbtError();
}

enum _SourceKind { batchWritable, batchReadOnly, customNotifiable, external }

enum _DerivedKind { map, parityDistinct, combine2, zipMapN, combine3 }

final class _CountingExternalNotifier extends ValueNotifier<int> {
  _CountingExternalNotifier(super.value);

  int listenerCount = 0;

  @override
  void addListener(VoidCallback listener) {
    listenerCount++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listenerCount--;
    super.removeListener(listener);
  }
}

final class _CustomHostNotifier
    with ChangeNotifier
    implements BatchValueNotifiable<int> {
  _CustomHostNotifier(this._committed);

  int _committed;
  int? _staged;
  bool _hasStaged = false;
  int _version = 0;

  @override
  String? get debugLabel => 'customHost';

  @override
  int get version => _version;

  @override
  int get value =>
      (ListenableBatch.isBatching && _hasStaged) ? _staged! : _committed;

  @override
  bool get hasListeners => super.hasListeners;

  void write(int next) {
    _staged = next;
    _hasStaged = true;
    ListenableBatch.schedule(this);
  }

  @override
  bool commitBatch() {
    if (!_hasStaged) return false;
    final next = _staged!;
    _staged = null;
    _hasStaged = false;
    if (identical(_committed, next)) return false;
    if (hasListeners && _committed == next) return false;
    _committed = next;
    _version++;
    return hasListeners;
  }

  @override
  void notifyBatchListeners() => notifyListeners();

  @override
  void discardStaged() {
    _staged = null;
    _hasStaged = false;
  }
}

final class _DerivedSpec {
  const _DerivedSpec({
    required this.kind,
    required this.inputs,
    required this.constantOffset,
    required this.parityEquals,
  });

  final _DerivedKind kind;

  /// Indices into unified node table: `0..sourceCount-1` are sources,
  /// `sourceCount..` are earlier derived nodes.
  final List<int> inputs;
  final int constantOffset;
  final bool parityEquals;
}

final class _GraphSpec {
  _GraphSpec({
    required this.seed,
    required this.sourceKinds,
    required this.initialValues,
    required this.derived,
  });

  factory _GraphSpec.generate(int baseSeed, int index) {
    final rng = Random(baseSeed ^ (index * 0x9e3779b9));
    final sourceKinds = <_SourceKind>[
      _SourceKind.batchWritable,
      _SourceKind.batchReadOnly,
      _SourceKind.customNotifiable,
      _SourceKind.external,
    ];
    final sourceCount = sourceKinds.length;
    final initialValues = <int>[
      for (var i = 0; i < sourceCount; i++) rng.nextInt(5) + 1,
    ];

    final derived = <_DerivedSpec>[];
    const derivedCount = 8;
    for (var i = 0; i < derivedCount; i++) {
      final totalAvailable = sourceCount + i;
      if (i == 6) {
        derived.add(
          _DerivedSpec(
            kind: _DerivedKind.map,
            inputs: const <int>[3],
            constantOffset: rng.nextInt(3) + 1,
            parityEquals: false,
          ),
        );
        continue;
      }
      if (i == 7) {
        derived.add(
          _DerivedSpec(
            kind: _DerivedKind.map,
            inputs: <int>[sourceCount + 6],
            constantOffset: rng.nextInt(3) + 1,
            parityEquals: false,
          ),
        );
        continue;
      }
      final kind = switch (i) {
        0 => _DerivedKind.map,
        1 => _DerivedKind.parityDistinct,
        2 => _DerivedKind.combine2,
        3 => _DerivedKind.zipMapN,
        4 => _DerivedKind.combine3,
        _ => _DerivedKind.values[rng.nextInt(_DerivedKind.values.length)],
      };

      int pickNode() => rng.nextInt(totalAvailable);

      final inputs = switch (kind) {
        _DerivedKind.map => <int>[i == 0 ? 0 : pickNode()],
        _DerivedKind.parityDistinct => <int>[i == 1 ? 0 : pickNode()],
        _DerivedKind.combine2 =>
          // Force a duplicate-input case on index 2 or diamond later.
          i == 2
              ? <int>[sourceCount, sourceCount + 1]
              : <int>[pickNode(), pickNode()],
        _DerivedKind.zipMapN => <int>[
          i == 3 ? 1 : pickNode(),
          i == 3 ? 1 : pickNode(),
        ],
        _DerivedKind.combine3 => <int>[
          sourceCount,
          sourceCount + 1,
          sourceCount + 2,
        ],
      };

      derived.add(
        _DerivedSpec(
          kind: kind,
          inputs: inputs,
          constantOffset: rng.nextInt(3) + 1,
          parityEquals: kind == _DerivedKind.parityDistinct || i == 2,
        ),
      );
    }

    return _GraphSpec(
      seed: (baseSeed ^ (index * 0x517cc1b7)) & 0x7fffffff,
      sourceKinds: sourceKinds,
      initialValues: initialValues,
      derived: derived,
    );
  }

  final int seed;
  final List<_SourceKind> sourceKinds;
  final List<int> initialValues;
  final List<_DerivedSpec> derived;

  int get sourceCount => sourceKinds.length;
  int get derivedCount => derived.length;

  /// Direct source dependencies reachable from derived node [d].
  Set<int> sourceDepsOf(int d) {
    final result = <int>{};
    void visit(int node) {
      if (node < sourceCount) {
        result.add(node);
        return;
      }
      for (final inp in derived[node - sourceCount].inputs) {
        visit(inp);
      }
    }

    visit(sourceCount + d);
    return result;
  }
}

final class _Model {
  _Model(this.spec)
    : disposed = List<bool>.filled(spec.sourceCount, false),
      extListeners = List<int>.filled(spec.derivedCount, 0);

  final _GraphSpec spec;
  final List<bool> disposed;
  final List<int> extListeners;

  bool get hasLiveBatchSource {
    for (var i = 0; i < spec.sourceCount; i++) {
      final k = spec.sourceKinds[i];
      if ((k == _SourceKind.batchWritable || k == _SourceKind.batchReadOnly) &&
          !disposed[i]) {
        return true;
      }
    }
    return false;
  }
}

final class _Harness {
  _Harness(this.spec) {
    for (var i = 0; i < spec.sourceCount; i++) {
      final init = spec.initialValues[i];
      _sourceValues.add(init);
      _disposed.add(false);
      switch (spec.sourceKinds[i]) {
        case _SourceKind.batchWritable:
          final n = BatchValueNotifier<int>(init, debugLabel: 's$i');
          _batchNotifiers[i] = n;
          _sourceListenables.add(n);
        case _SourceKind.batchReadOnly:
          final n = BatchValueNotifier<int>(init, debugLabel: 's$i');
          _batchNotifiers[i] = n;
          _sourceListenables.add(n.readOnly);
        case _SourceKind.customNotifiable:
          final c = _CustomHostNotifier(init);
          _customNotifiers[i] = c;
          _sourceListenables.add(c);
        case _SourceKind.external:
          final e = _CountingExternalNotifier(init);
          _externalNotifiers[i] = e;
          _sourceListenables.add(e);
      }
    }

    const constUnit = ConstantValueListenable<int>(7, debugLabel: 'unit7');
    final allNodes = <ValueListenable<int>>[..._sourceListenables];
    for (var i = 0; i < spec.derivedCount; i++) {
      final d = spec.derived[i];
      _evalCounts.add(0);
      _notifyCounts.add(0);
      _parityExpected.add(null);
      _listenerGroups.add(<VoidCallback>[]);

      bool parityEq(int a, int b) => a.isEven == b.isEven;
      final eq = d.parityEquals ? parityEq : null;

      late final ValueListenable<int> node;
      switch (d.kind) {
        case _DerivedKind.map:
          final src = allNodes[d.inputs[0]];
          node = src.map((int x) {
            _evalCounts[i]++;
            return x + d.constantOffset;
          }, equals: eq);
        case _DerivedKind.parityDistinct:
          final src = allNodes[d.inputs[0]];
          node = (src, constUnit).zip
              .mapN((int x, int u) {
                _evalCounts[i]++;
                return x + u;
              }, equals: parityEq)
              .distinct(equals: parityEq);
        case _DerivedKind.combine2:
          final s1 = allNodes[d.inputs[0]];
          final s2 = allNodes[d.inputs[1]];
          node = CombiningValueListenable2<int, int, int>(
            source1: s1,
            source2: s2,
            combiner: (int a, int b) {
              _evalCounts[i]++;
              return a + b + d.constantOffset;
            },
            equals: eq,
          );
        case _DerivedKind.zipMapN:
          final s1 = allNodes[d.inputs[0]];
          final s2 = allNodes[d.inputs[1]];
          node = (s1, s2).zip.mapN((int a, int b) {
            _evalCounts[i]++;
            return (a * 2) + b;
          }, equals: eq);
        case _DerivedKind.combine3:
          final s1 = allNodes[d.inputs[0]];
          final s2 = allNodes[d.inputs[1]];
          final s3 = allNodes[d.inputs[2]];
          node = CombiningValueListenable3<int, int, int, int>(
            source1: s1,
            source2: s2,
            source3: s3,
            combiner: (int a, int b, int c) {
              _evalCounts[i]++;
              return a + b + c;
            },
            equals: eq,
          );
      }
      _derivedNodes.add(node);
      allNodes.add(node);
    }
  }

  final _GraphSpec spec;
  final List<int> _sourceValues = <int>[];
  final List<bool> _disposed = <bool>[];
  final Map<int, BatchValueNotifier<int>> _batchNotifiers =
      <int, BatchValueNotifier<int>>{};
  final Map<int, _CustomHostNotifier> _customNotifiers =
      <int, _CustomHostNotifier>{};
  final Map<int, _CountingExternalNotifier> _externalNotifiers =
      <int, _CountingExternalNotifier>{};
  final List<ValueListenable<int>> _sourceListenables =
      <ValueListenable<int>>[];

  final List<ValueListenable<int>> _derivedNodes = <ValueListenable<int>>[];
  final List<int> _evalCounts = <int>[];
  final List<int> _notifyCounts = <int>[];
  final List<int?> _parityExpected = <int?>[];
  final List<List<VoidCallback>> _listenerGroups = <List<VoidCallback>>[];
  bool _lastWaveGlitchFree = true;
  bool _lastDetachedReadFresh = true;
  int _totalWrites = 0;

  bool _isAttached(int d) => _listenerGroups[d].isNotEmpty;

  bool _isEffectivelyAttached(int d) {
    if (_isAttached(d)) return true;
    for (var j = d + 1; j < spec.derivedCount; j++) {
      if (spec.derived[j].inputs.contains(spec.sourceCount + d) &&
          _isEffectivelyAttached(j)) {
        return true;
      }
    }
    return false;
  }

  void _syncSubgraphParity(int rootD) {
    final visited = <int>{};
    void visit(int node) {
      if (node < spec.sourceCount) return;
      final dIdx = node - spec.sourceCount;
      if (!visited.add(dIdx)) return;
      for (final inp in spec.derived[dIdx].inputs) {
        visit(inp);
      }
      _syncExpectedParity(dIdx);
    }

    visit(spec.sourceCount + rootD);
  }

  void _syncAllAttachedParity() {
    for (var i = 0; i < spec.derivedCount; i++) {
      if (_isEffectivelyAttached(i)) {
        _syncExpectedParity(i);
      }
    }
  }

  /// Pure reference value of node index [idx] (sources + derived) given
  /// current committed source values, honoring retained-instance parity
  /// semantics when cached.
  int _expectedNodeValue(int idx, {Map<int, int>? overrideSources}) {
    if (idx < spec.sourceCount) {
      return overrideSources?[idx] ?? _sourceValues[idx];
    }
    final dIdx = idx - spec.sourceCount;
    final d = spec.derived[dIdx];
    final raw = switch (d.kind) {
      _DerivedKind.map =>
        _expectedNodeValue(d.inputs[0], overrideSources: overrideSources) +
            d.constantOffset,
      _DerivedKind.parityDistinct =>
        _expectedNodeValue(d.inputs[0], overrideSources: overrideSources) + 7,
      _DerivedKind.combine2 =>
        _expectedNodeValue(d.inputs[0], overrideSources: overrideSources) +
            _expectedNodeValue(d.inputs[1], overrideSources: overrideSources) +
            d.constantOffset,
      _DerivedKind.zipMapN =>
        (_expectedNodeValue(d.inputs[0], overrideSources: overrideSources) *
                2) +
            _expectedNodeValue(d.inputs[1], overrideSources: overrideSources),
      _DerivedKind.combine3 =>
        _expectedNodeValue(d.inputs[0], overrideSources: overrideSources) +
            _expectedNodeValue(d.inputs[1], overrideSources: overrideSources) +
            _expectedNodeValue(d.inputs[2], overrideSources: overrideSources),
    };

    if (d.parityEquals && overrideSources == null) {
      final prev = _parityExpected[dIdx];
      if (prev != null && prev.isEven == raw.isEven) {
        return prev;
      }
    }
    return raw;
  }

  void _syncExpectedParity(int dIdx) {
    final prev = _parityExpected[dIdx];
    final d = spec.derived[dIdx];
    final raw = switch (d.kind) {
      _DerivedKind.map => _expectedNodeValue(d.inputs[0]) + d.constantOffset,
      _DerivedKind.parityDistinct => _expectedNodeValue(d.inputs[0]) + 7,
      _DerivedKind.combine2 =>
        _expectedNodeValue(d.inputs[0]) +
            _expectedNodeValue(d.inputs[1]) +
            d.constantOffset,
      _DerivedKind.zipMapN =>
        (_expectedNodeValue(d.inputs[0]) * 2) + _expectedNodeValue(d.inputs[1]),
      _DerivedKind.combine3 =>
        _expectedNodeValue(d.inputs[0]) +
            _expectedNodeValue(d.inputs[1]) +
            _expectedNodeValue(d.inputs[2]),
    };
    if (!d.parityEquals || prev == null || prev.isEven != raw.isEven) {
      _parityExpected[dIdx] = raw;
    } else if (_isEffectivelyAttached(dIdx)) {
      _Coverage.equalSuppressions++;
    }
  }

  void _applyWriteToSource(int s, int next) {
    if (!_disposed[s]) {
      _sourceValues[s] = next;
    }
    switch (spec.sourceKinds[s]) {
      case _SourceKind.batchWritable:
      case _SourceKind.batchReadOnly:
        _batchNotifiers[s]!.value = next;
      case _SourceKind.customNotifiable:
        _customNotifiers[s]!.write(next);
      case _SourceKind.external:
        _externalNotifiers[s]!.value = next;
    }
  }

  void _verifyAttachedInvariants({
    required List<int> evalsBefore,
    required List<int> notifiesBefore,
    required int maxPerNode,
  }) {
    var waveOk = true;
    for (var i = 0; i < spec.derivedCount; i++) {
      if (_isAttached(i)) {
        final actual = _derivedNodes[i].value;
        final expected = _expectedNodeValue(spec.sourceCount + i);
        expect(actual, expected);
        final evalDelta = _evalCounts[i] - evalsBefore[i];
        final notifyDelta = _notifyCounts[i] - notifiesBefore[i];
        if (actual != expected ||
            evalDelta > maxPerNode ||
            notifyDelta > _listenerGroups[i].length * maxPerNode) {
          waveOk = false;
        }
        expect(evalDelta, lessThanOrEqualTo(maxPerNode));
        expect(
          notifyDelta,
          lessThanOrEqualTo(_listenerGroups[i].length * maxPerNode),
        );
      }
    }
    _lastWaveGlitchFree = waveOk;
    _verifySourceListenerCounts();
  }

  bool _attachedValuesMatch() {
    for (var i = 0; i < spec.derivedCount; i++) {
      if (_isAttached(i) &&
          _derivedNodes[i].value != _expectedNodeValue(spec.sourceCount + i)) {
        return false;
      }
    }
    return true;
  }

  bool _sourcesListenerMatch() {
    final neededSources = <int>{};
    for (var i = 0; i < spec.derivedCount; i++) {
      if (_isAttached(i)) {
        neededSources.addAll(spec.sourceDepsOf(i));
      }
    }
    for (var s = 0; s < spec.sourceCount; s++) {
      final shouldHave = !_disposed[s] && neededSources.contains(s);
      switch (spec.sourceKinds[s]) {
        case _SourceKind.batchWritable:
        case _SourceKind.batchReadOnly:
          if (_batchNotifiers[s]!.hasListeners != shouldHave) return false;
        case _SourceKind.customNotifiable:
          if (_customNotifiers[s]!.hasListeners != shouldHave) return false;
        case _SourceKind.external:
          if (_externalNotifiers[s]!.listenerCount != (shouldHave ? 1 : 0)) {
            return false;
          }
      }
    }
    return true;
  }

  _ListenableObs observe() {
    var anyAttached = false;
    for (var i = 0; i < spec.derivedCount; i++) {
      if (_isAttached(i)) {
        anyAttached = true;
        break;
      }
    }
    return _ListenableObs(
      valuesMatchModel: _attachedValuesMatch(),
      noGlitch: _lastWaveGlitchFree,
      detachedSubsClean: _sourcesListenerMatch(),
      hasAttachedDerived: anyAttached,
      schedulerIdle: !ListenableBatch.isBatching,
      lastDetachedReadFresh: _lastDetachedReadFresh,
      totalWrites: _totalWrites,
    );
  }

  void _verifySourceListenerCounts() {
    final neededSources = <int>{};
    for (var i = 0; i < spec.derivedCount; i++) {
      if (_isAttached(i)) {
        neededSources.addAll(spec.sourceDepsOf(i));
      }
    }
    for (var s = 0; s < spec.sourceCount; s++) {
      final shouldHave = !_disposed[s] && neededSources.contains(s);
      switch (spec.sourceKinds[s]) {
        case _SourceKind.batchWritable:
        case _SourceKind.batchReadOnly:
          expect(_batchNotifiers[s]!.hasListeners, shouldHave);
        case _SourceKind.customNotifiable:
          expect(_customNotifiers[s]!.hasListeners, shouldHave);
        case _SourceKind.external:
          expect(_externalNotifiers[s]!.listenerCount, shouldHave ? 1 : 0);
      }
    }
  }

  void writeSource(int s, int next) {
    _Coverage.writes++;
    _totalWrites++;
    _lastWaveGlitchFree = true;
    final evalsBefore = List<int>.of(_evalCounts);
    final notifiesBefore = List<int>.of(_notifyCounts);
    _applyWriteToSource(s, next);
    _syncAllAttachedParity();
    _verifyAttachedInvariants(
      evalsBefore: evalsBefore,
      notifiesBefore: notifiesBefore,
      maxPerNode: 1,
    );
  }

  void batchWrite(
    int s1,
    int v1,
    int s2,
    int v2, {
    required bool nested,
    required bool coalesce,
  }) {
    _Coverage.batches++;
    _totalWrites++;
    _lastWaveGlitchFree = true;
    if (coalesce) _Coverage.coalesces++;
    final evalsBefore = List<int>.of(_evalCounts);
    final notifiesBefore = List<int>.of(_notifyCounts);
    final old1 = _sourceValues[s1];

    // Pick a detached node if any exists to verify detached reads mid-batch
    // never poison cache.
    int? detachedIdx;
    for (var i = 0; i < spec.derivedCount; i++) {
      if (!_isAttached(i)) {
        detachedIdx = i;
        break;
      }
    }

    ListenableBatch.run(() {
      expect(ListenableBatch.isBatching, isTrue);
      _applyWriteToSource(s1, v1);
      if (spec.sourceKinds[s1] != _SourceKind.external && !_disposed[s1]) {
        expect(_sourceListenables[s1].value, v1);
      }
      if (detachedIdx != null) {
        int expectedMidBatch(int idx) {
          if (idx < spec.sourceCount) return _sourceValues[idx];
          final dIdx = idx - spec.sourceCount;
          if (_isEffectivelyAttached(dIdx)) {
            return _parityExpected[dIdx] ?? _expectedNodeValue(idx);
          }
          final d = spec.derived[dIdx];
          return switch (d.kind) {
            _DerivedKind.map =>
              expectedMidBatch(d.inputs[0]) + d.constantOffset,
            _DerivedKind.parityDistinct => expectedMidBatch(d.inputs[0]) + 7,
            _DerivedKind.combine2 =>
              expectedMidBatch(d.inputs[0]) +
                  expectedMidBatch(d.inputs[1]) +
                  d.constantOffset,
            _DerivedKind.zipMapN =>
              (expectedMidBatch(d.inputs[0]) * 2) +
                  expectedMidBatch(d.inputs[1]),
            _DerivedKind.combine3 =>
              expectedMidBatch(d.inputs[0]) +
                  expectedMidBatch(d.inputs[1]) +
                  expectedMidBatch(d.inputs[2]),
          };
        }

        final stagedRead = _derivedNodes[detachedIdx].value;
        expect(stagedRead, expectedMidBatch(spec.sourceCount + detachedIdx));
      }
      if (nested) {
        ListenableBatch.run(() {
          _applyWriteToSource(s2, v2);
        });
      } else {
        _applyWriteToSource(s2, v2);
      }
      if (coalesce) {
        _applyWriteToSource(s1, old1);
      }
      // Attached derived nodes keep their pre-batch committed value mid-batch.
      for (var i = 0; i < spec.derivedCount; i++) {
        if (_isAttached(i) && _parityExpected[i] != null) {
          expect(_derivedNodes[i].value, _parityExpected[i]);
        }
      }
    });

    expect(ListenableBatch.isBatching, isFalse);
    _syncAllAttachedParity();
    _verifyAttachedInvariants(
      evalsBefore: evalsBefore,
      notifiesBefore: notifiesBefore,
      maxPerNode: 1,
    );
  }

  void attachListener(int d) {
    _Coverage.attaches++;
    final node = _derivedNodes[d];
    int? lastSeen;
    void listener() {
      _notifyCounts[d]++;
      final current = node.value;
      if (spec.derived[d].parityEquals && lastSeen != null) {
        expect(current.isEven, isNot(lastSeen!.isEven));
      }
      lastSeen = current;
    }

    _listenerGroups[d].add(listener);
    node.addListener(listener);
    _syncSubgraphParity(d);
    lastSeen = node.value;
    expect(lastSeen, _expectedNodeValue(spec.sourceCount + d));
    _verifySourceListenerCounts();
  }

  void detachListener(int d) {
    _Coverage.detaches++;
    final listener = _listenerGroups[d].removeLast();
    _derivedNodes[d].removeListener(listener);
    _verifySourceListenerCounts();
  }

  void readValue(int d) {
    final wasAttached = _isAttached(d);
    if (!wasAttached) {
      _Coverage.detachedReads++;
    }
    final first = _derivedNodes[d].value;
    if (!wasAttached) {
      _syncSubgraphParity(d);
    }
    final expected = _expectedNodeValue(spec.sourceCount + d);
    expect(first, expected);

    final evalsBefore = _evalCounts[d];
    final second = _derivedNodes[d].value;
    expect(second, first);
    expect(_evalCounts[d], evalsBefore);
    if (!wasAttached) {
      _lastDetachedReadFresh =
          first == expected && second == first && _evalCounts[d] == evalsBefore;
    }
  }

  void midFlushPullRead(int s, int d, int nextVal) {
    _Coverage.midFlushPulls++;
    _totalWrites++;
    _lastWaveGlitchFree = true;
    final evalsBefore = List<int>.of(_evalCounts);
    final notifiesBefore = List<int>.of(_notifyCounts);
    int? pulledValue;
    late VoidCallback tempListener;
    tempListener = () {
      pulledValue = _derivedNodes[d].value;
    };

    final src = _sourceListenables[s];
    src.addListener(tempListener);
    _applyWriteToSource(s, nextVal);
    src.removeListener(tempListener);

    _syncAllAttachedParity();
    if (pulledValue != null) {
      expect(pulledValue, _expectedNodeValue(spec.sourceCount + d));
    }
    _verifyAttachedInvariants(
      evalsBefore: evalsBefore,
      notifiesBefore: notifiesBefore,
      maxPerNode: 1,
    );
  }

  void reentrantWrite(int triggerD, int triggerS, int v1, int targetS, int v2) {
    _Coverage.reentrantWrites++;
    _totalWrites++;
    _lastWaveGlitchFree = true;
    final evalsBefore = List<int>.of(_evalCounts);
    final notifiesBefore = List<int>.of(_notifyCounts);
    var fired = false;
    late VoidCallback hook;
    hook = () {
      if (!fired) {
        fired = true;
        _syncAllAttachedParity();
        _applyWriteToSource(targetS, v2);
      }
    };

    _derivedNodes[triggerD].addListener(hook);
    _applyWriteToSource(triggerS, v1);
    _derivedNodes[triggerD].removeListener(hook);

    _syncAllAttachedParity();
    _verifyAttachedInvariants(
      evalsBefore: evalsBefore,
      notifiesBefore: notifiesBefore,
      maxPerNode: 2,
    );
  }

  void nestedFlushBatch(int s1, int d, int s2, int? detachedD) {
    _Coverage.nestedFlushBatches++;
    _totalWrites += 2;
    _lastWaveGlitchFree = true;
    final evalsBefore = List<int>.of(_evalCounts);
    final notifiesBefore = List<int>.of(_notifyCounts);
    final v1 = _sourceValues[s1] + 1;
    final v2 = _sourceValues[s2] + (s2 == s1 ? 2 : 1);
    var fired = false;
    late VoidCallback hook;
    hook = () {
      if (!fired) {
        fired = true;
        _syncAllAttachedParity();
        ListenableBatch.run(() {
          _applyWriteToSource(s2, v2);
          final _ = _derivedNodes[d].value;
          if (detachedD != null && !_isAttached(detachedD)) {
            void temp() {}
            _derivedNodes[detachedD].addListener(temp);
            _derivedNodes[detachedD].removeListener(temp);
          }
        });
      }
    };

    final src = _sourceListenables[s1];
    src.addListener(hook);
    try {
      _applyWriteToSource(s1, v1);
    } finally {
      src.removeListener(hook);
    }

    _syncAllAttachedParity();
    _verifyAttachedInvariants(
      evalsBefore: evalsBefore,
      notifiesBefore: notifiesBefore,
      maxPerNode: 2,
    );
  }

  void pullThenExternalWrite(int extS, int dParent, int dChild) {
    _Coverage.pullThenExternalWrites++;
    _totalWrites += 2;
    _lastWaveGlitchFree = true;
    final evalsBefore = List<int>.of(_evalCounts);
    final notifiesBefore = List<int>.of(_notifyCounts);
    final v1 = _sourceValues[extS] + 1;
    final v2 = _sourceValues[extS] + 2;
    var fired = false;
    late VoidCallback hook;
    hook = () {
      if (!fired) {
        fired = true;
        _syncAllAttachedParity();
        final _ = _derivedNodes[dChild].value;
        _applyWriteToSource(extS, v2);
      }
    };

    _derivedNodes[dParent].addListener(hook);
    try {
      _applyWriteToSource(extS, v1);
    } finally {
      _derivedNodes[dParent].removeListener(hook);
    }

    _syncAllAttachedParity();
    expect(
      _derivedNodes[dChild].value,
      _expectedNodeValue(spec.sourceCount + dChild),
    );
    _verifyAttachedInvariants(
      evalsBefore: evalsBefore,
      notifiesBefore: notifiesBefore,
      maxPerNode: 2,
    );
  }

  void errorIsolationBatch(int s1, int s2) {
    _Coverage.errorIsolations++;
    _totalWrites += 2;
    _lastWaveGlitchFree = true;
    final evalsBefore = List<int>.of(_evalCounts);
    final notifiesBefore = List<int>.of(_notifyCounts);
    final v1 = _sourceValues[s1] + 1;
    final v2 = _sourceValues[s2] + 1;
    void onThrow() => throw const _InjectedPbtError();

    final src1 = _sourceListenables[s1];
    src1.addListener(onThrow);
    try {
      expect(
        () => ListenableBatch.run(() {
          _applyWriteToSource(s1, v1);
          _applyWriteToSource(s2, v2);
        }),
        throwsA(isA<_InjectedPbtError>()),
      );
    } finally {
      src1.removeListener(onThrow);
    }
    expect(ListenableBatch.isBatching, isFalse);

    _syncAllAttachedParity();
    _verifyAttachedInvariants(
      evalsBefore: evalsBefore,
      notifiesBefore: notifiesBefore,
      maxPerNode: 1,
    );
  }

  void duplicateListenerDispatch(int s, {required bool triple}) {
    _Coverage.duplicateListenerRemovals++;
    _totalWrites++;
    _lastWaveGlitchFree = true;
    final evalsBefore = List<int>.of(_evalCounts);
    final notifiesBefore = List<int>.of(_notifyCounts);
    final src = _sourceListenables[s];
    var calls = 0;
    late final VoidCallback fn;
    fn = () {
      calls++;
      if (calls == 1) {
        src.removeListener(fn);
      }
    };
    final registrations = triple ? 3 : 2;
    for (var i = 0; i < registrations; i++) {
      src.addListener(fn);
    }
    try {
      _applyWriteToSource(s, _sourceValues[s] + 1);
      expect(calls, triple ? 2 : 1);
    } finally {
      for (var i = 0; i < registrations - 1; i++) {
        src.removeListener(fn);
      }
    }

    _syncAllAttachedParity();
    _verifyAttachedInvariants(
      evalsBefore: evalsBefore,
      notifiesBefore: notifiesBefore,
      maxPerNode: 1,
    );
  }

  void disposeSource(int s) {
    _Coverage.disposals++;
    final n = _batchNotifiers[s]!;
    n.dispose();
    _disposed[s] = true;
    expect(n.isDisposed, isTrue);
    n.value = 9999; // Ignored after dispose.
    expect(n.value, _sourceValues[s]);
  }

  void inspectShape(int d) {
    _Coverage.shapeChecks++;
    final evalsBefore = List<int>.of(_evalCounts);
    final extListenersBefore = <int, int>{
      for (final MapEntry(:key, :value) in _externalNotifiers.entries)
        key: value.listenerCount,
    };

    final shape = ValueShapeGraph.of(_derivedNodes[d]);
    expect(_evalCounts, evalsBefore);
    for (final MapEntry(:key, :value) in extListenersBefore.entries) {
      expect(_externalNotifiers[key]!.listenerCount, value);
    }
    for (final src in shape.sources) {
      // A readOnly source is never unwrapped into BatchValueNotifier unless
      // a writable notifier itself was directly used in the graph.
      for (var s = 0; s < spec.sourceCount; s++) {
        if (spec.sourceKinds[s] == _SourceKind.batchReadOnly) {
          expect(identical(src, _batchNotifiers[s]), isFalse);
        }
      }
    }
    expect(shape.depth, greaterThanOrEqualTo(1));
    expect(shape.nodeCount, greaterThanOrEqualTo(2));
    expect(shape.toMermaid(), startsWith('flowchart TD'));
    expect(shape.toJsonObject()['format'], ValueShapeGraph.format);
  }

  void close() {
    for (var d = 0; d < spec.derivedCount; d++) {
      for (final l in _listenerGroups[d].toList()) {
        _derivedNodes[d].removeListener(l);
      }
      _listenerGroups[d].clear();
    }
    for (final n in _batchNotifiers.values) {
      n.dispose();
    }
    for (final c in _customNotifiers.values) {
      c.dispose();
    }
    for (final e in _externalNotifiers.values) {
      e.dispose();
    }
  }
}

final class _ListenableObs {
  const _ListenableObs({
    required this.valuesMatchModel,
    required this.noGlitch,
    required this.detachedSubsClean,
    required this.hasAttachedDerived,
    required this.schedulerIdle,
    required this.lastDetachedReadFresh,
    required this.totalWrites,
  });

  final bool valuesMatchModel;
  final bool noGlitch;
  final bool detachedSubsClean;
  final bool hasAttachedDerived;
  final bool schedulerIdle;
  final bool lastDetachedReadFresh;
  final int totalWrites;
}

final TemporalSpec<_ListenableObs, void, String, void, void>
_listenableStatefulSpec =
    TemporalSpec<_ListenableObs, void, String, void, void>.all([
      TemporalSpec.invariant(
        'ValuesMatchModel',
        holds: (s) => s.state!.valuesMatchModel,
      ),
      TemporalSpec.invariant(
        'AtMostOncePerWave',
        when: (s) =>
            s.event == 'WriteSource' ||
            s.event == 'BatchWrite' ||
            s.event == 'MidFlushPullRead' ||
            s.event == 'ReentrantWrite',
        holds: (s) => s.state!.noGlitch,
      ),
      TemporalSpec.invariant(
        'NoDetachedSubscriptions',
        when: (s) => s.hasState && !s.state!.hasAttachedDerived,
        holds: (s) => s.state!.detachedSubsClean,
      ),
      TemporalSpec.invariant(
        'SchedulerCleanWhenIdle',
        holds: (s) => s.state!.schedulerIdle,
      ),
      TemporalSpec.invariant(
        'DetachedReadFresh',
        when: (s) => s.event == 'ReadValue' && !s.state!.hasAttachedDerived,
        holds: (s) => s.state!.lastDetachedReadFresh,
      ),
      TemporalSpec.transition(
        'MonotonicWriteCount',
        (prev, next, _) => next.totalWrites >= prev.totalWrites,
      ),
      TemporalSpec.always(
        'ReentrantOnlyWhenAttached',
        (f) => f
            .prop((s) => s.event == 'ReentrantWrite')
            .implies(f.once((s) => s.state?.hasAttachedDerived ?? false)),
      ),
      TemporalSpec.leadsTo(
        'AttachedWriteSettlesClean',
        trigger: (s) =>
            (s.state?.hasAttachedDerived ?? false) && s.event == 'WriteSource',
        target: (s) =>
            (s.state?.schedulerIdle ?? false) &&
            (s.state?.valuesMatchModel ?? false),
      ),
    ], debugLabel: 'FpListenableStateful');

typedef _ListenableVm = ({
  _Model model,
  _Harness harness,
  TemporalMonitor<_ListenableObs, void, String, void, void> monitor,
});

void _guardViolation(
  _ListenableVm vm,
  String actionName,
  PbtContext ctx,
  void Function() body,
) {
  ctx.classify(actionName);
  try {
    body();
    vm.monitor.onStateChange(vm.harness.observe(), event: actionName);
  } catch (err) {
    final zone = TemporalTestZone.current;
    if (zone == null) rethrow;
    zone.reportViolation(
      TemporalViolation.fromSnapshots(
        monitorName: 'FpListenableStateful',
        propertyName: actionName,
        propertyKind: 'Invariant',
        formulaDescription: actionName,
        reason: '$err',
        stepIndex: 0,
        trace: const [],
      ),
    );
  }
}

List<PbtAction<_ListenableVm>> _listenableActions(_GraphSpec spec) {
  final sourceIdx = Gen.integer(min: 0, max: spec.sourceCount - 1);
  final derivedIdx = Gen.integer(min: 0, max: spec.derivedCount - 1);
  final valGen = Gen.integer(min: 1, max: 12);

  final midFlushPairs = <(int, int)>[
    for (var d = 0; d < spec.derivedCount; d++)
      for (final s in spec.sourceDepsOf(d)) (s, d),
  ];
  final extChainTriples = <(int, int, int)>[
    for (var dChild = 0; dChild < spec.derivedCount; dChild++)
      for (final inp in spec.derived[dChild].inputs)
        if (inp >= spec.sourceCount)
          for (final s in spec.sourceDepsOf(inp - spec.sourceCount))
            if (spec.sourceKinds[s] == _SourceKind.external)
              (s, inp - spec.sourceCount, dChild),
  ];
  final batchPairCandidates = <(int, int)>[
    for (var s1 = 0; s1 < spec.sourceCount; s1++)
      if (spec.sourceKinds[s1] == _SourceKind.batchWritable ||
          spec.sourceKinds[s1] == _SourceKind.batchReadOnly)
        for (var s2 = 0; s2 < spec.sourceCount; s2++)
          if (s2 != s1) (s1, s2),
  ];
  final writableSources = <int>[
    for (var s = 0; s < spec.sourceCount; s++)
      if (spec.sourceKinds[s] == _SourceKind.batchWritable) s,
  ];

  return <PbtAction<_ListenableVm>>[
    PbtAction.withInput<_ListenableVm, (int, int)>(
      name: 'WriteSource',
      weight: 2,
      input: Gen.combine2(sourceIdx, valGen),
      guard: (vm) => vm.model.disposed.any((d) => !d),
      run: (vm, input, ctx) {
        final (s, v) = input;
        if (vm.model.disposed[s]) return;
        _guardViolation(
          vm,
          'WriteSource',
          ctx,
          () => vm.harness.writeSource(s, v),
        );
      },
    ),
    PbtAction.withInput<_ListenableVm, (int, int, int, int, bool, bool)>(
      name: 'BatchWrite',
      weight: 2,
      input: Gen.combine6(
        sourceIdx,
        valGen,
        sourceIdx,
        valGen,
        Gen.boolean(),
        Gen.boolean(),
      ),
      guard: (vm) => vm.model.disposed.any((d) => !d),
      run: (vm, input, ctx) {
        final (s1, v1, s2, v2, nested, coalesce) = input;
        if (vm.model.disposed[s1] || vm.model.disposed[s2]) return;
        _guardViolation(
          vm,
          'BatchWrite',
          ctx,
          () => vm.harness.batchWrite(
            s1,
            v1,
            s2,
            v2,
            nested: nested,
            coalesce: coalesce,
          ),
        );
      },
    ),
    PbtAction.withInput<_ListenableVm, int>(
      name: 'AttachListener',
      weight: 2,
      input: derivedIdx,
      guard: (vm) => vm.model.extListeners.any((c) => c < 3),
      run: (vm, d, ctx) {
        if (vm.model.extListeners[d] >= 3) return;
        vm.model.extListeners[d]++;
        _guardViolation(
          vm,
          'AttachListener',
          ctx,
          () => vm.harness.attachListener(d),
        );
      },
    ),
    PbtAction.withInput<_ListenableVm, int>(
      name: 'DetachListener',
      input: derivedIdx,
      guard: (vm) => vm.model.extListeners.any((c) => c > 0),
      run: (vm, d, ctx) {
        if (vm.model.extListeners[d] <= 0) return;
        vm.model.extListeners[d]--;
        _guardViolation(
          vm,
          'DetachListener',
          ctx,
          () => vm.harness.detachListener(d),
        );
      },
    ),
    PbtAction.withInput<_ListenableVm, int>(
      name: 'ReadValue',
      weight: 2,
      input: derivedIdx,
      run: (vm, d, ctx) =>
          _guardViolation(vm, 'ReadValue', ctx, () => vm.harness.readValue(d)),
    ),
    if (midFlushPairs.isNotEmpty)
      PbtAction.withInput<_ListenableVm, ((int, int), int)>(
        name: 'MidFlushPullRead',
        input: Gen.combine2(Gen.constantFrom(midFlushPairs), valGen),
        guard: (vm) => midFlushPairs.any(
          (p) => !vm.model.disposed[p.$1] && vm.model.extListeners[p.$2] > 0,
        ),
        run: (vm, input, ctx) {
          final ((s, d), v) = input;
          if (vm.model.disposed[s] || vm.model.extListeners[d] <= 0) return;
          _guardViolation(
            vm,
            'MidFlushPullRead',
            ctx,
            () => vm.harness.midFlushPullRead(s, d, v),
          );
        },
      ),
    if (midFlushPairs.isNotEmpty)
      PbtAction.withInput<_ListenableVm, ((int, int), int, int, int)>(
        name: 'ReentrantWrite',
        input: Gen.combine4(
          Gen.constantFrom(midFlushPairs),
          valGen,
          sourceIdx,
          valGen,
        ),
        guard: (vm) =>
            vm.model.disposed.any((d) => !d) &&
            midFlushPairs.any(
              (p) =>
                  !vm.model.disposed[p.$1] && vm.model.extListeners[p.$2] > 0,
            ),
        run: (vm, input, ctx) {
          final ((s1, d), v1, s2, v2) = input;
          if (vm.model.disposed[s1] ||
              vm.model.disposed[s2] ||
              vm.model.extListeners[d] <= 0) {
            return;
          }
          _guardViolation(
            vm,
            'ReentrantWrite',
            ctx,
            () => vm.harness.reentrantWrite(d, s1, v1, s2, v2),
          );
        },
      ),
    PbtAction.withInput<_ListenableVm, int>(
      name: 'DisposeSource',
      input: sourceIdx,
      guard: (vm) => vm.model.hasLiveBatchSource,
      run: (vm, s, ctx) {
        final k = spec.sourceKinds[s];
        if ((k != _SourceKind.batchWritable &&
                k != _SourceKind.batchReadOnly) ||
            vm.model.disposed[s] ||
            !vm.model.hasLiveBatchSource) {
          return;
        }
        vm.model.disposed[s] = true;
        _guardViolation(
          vm,
          'DisposeSource',
          ctx,
          () => vm.harness.disposeSource(s),
        );
      },
    ),
    PbtAction.withInput<_ListenableVm, int>(
      name: 'InspectShape',
      input: derivedIdx,
      run: (vm, d, ctx) => _guardViolation(
        vm,
        'InspectShape',
        ctx,
        () => vm.harness.inspectShape(d),
      ),
    ),
    if (midFlushPairs.isNotEmpty)
      PbtAction.withInput<_ListenableVm, ((int, int), int)>(
        name: 'NestedFlushBatch',
        input: Gen.combine2(Gen.constantFrom(midFlushPairs), sourceIdx),
        guard: (vm) =>
            vm.model.disposed.any((d) => !d) &&
            midFlushPairs.any(
              (p) =>
                  !vm.model.disposed[p.$1] && vm.model.extListeners[p.$2] > 0,
            ),
        run: (vm, input, ctx) {
          final ((s1, d), s2) = input;
          if (vm.model.disposed[s1] ||
              vm.model.disposed[s2] ||
              vm.model.extListeners[d] <= 0) {
            return;
          }
          final detachedIdx = [
            for (final i in const <int>[0, 6, 7])
              if (i < spec.derivedCount && vm.model.extListeners[i] == 0) i,
          ].firstOrNull;
          _guardViolation(
            vm,
            'NestedFlushBatch',
            ctx,
            () => vm.harness.nestedFlushBatch(s1, d, s2, detachedIdx),
          );
        },
      ),
    if (extChainTriples.isNotEmpty)
      PbtAction.withInput<_ListenableVm, (int, int, int)>(
        name: 'PullThenExternalWrite',
        weight: 2,
        input: Gen.constantFrom(extChainTriples),
        guard: (vm) =>
            extChainTriples.any((t) => vm.model.extListeners[t.$3] > 0),
        run: (vm, triple, ctx) {
          final (extS, dParent, dChild) = triple;
          if (vm.model.extListeners[dChild] <= 0) return;
          _guardViolation(
            vm,
            'PullThenExternalWrite',
            ctx,
            () => vm.harness.pullThenExternalWrite(extS, dParent, dChild),
          );
        },
      ),
    if (batchPairCandidates.isNotEmpty)
      PbtAction.withInput<_ListenableVm, (int, int)>(
        name: 'ErrorIsolationBatch',
        input: Gen.constantFrom(batchPairCandidates),
        guard: (vm) => batchPairCandidates.any(
          (p) => !vm.model.disposed[p.$1] && !vm.model.disposed[p.$2],
        ),
        run: (vm, pair, ctx) {
          final (s1, s2) = pair;
          if (vm.model.disposed[s1] || vm.model.disposed[s2]) return;
          _guardViolation(
            vm,
            'ErrorIsolationBatch',
            ctx,
            () => vm.harness.errorIsolationBatch(s1, s2),
          );
        },
      ),
    if (writableSources.isNotEmpty)
      PbtAction.withInput<_ListenableVm, (int, bool)>(
        name: 'DuplicateListenerDispatch',
        input: Gen.combine2(Gen.constantFrom(writableSources), Gen.boolean()),
        guard: (vm) => writableSources.any((s) => !vm.model.disposed[s]),
        run: (vm, input, ctx) {
          final (s, triple) = input;
          if (vm.model.disposed[s]) return;
          _guardViolation(
            vm,
            'DuplicateListenerDispatch',
            ctx,
            () => vm.harness.duplicateListenerDispatch(s, triple: triple),
          );
        },
      ),
  ];
}

void main() {
  final seed = _env('FP_LISTENABLE_SEED', 20261204);
  final graphs = _env('FP_LISTENABLE_GRAPHS', 6, min: 1);
  final cycles = _env('FP_LISTENABLE_CYCLES', 25, min: 1);
  final steps = _env('FP_LISTENABLE_STEPS', 30, min: 1);
  final temporalTriggers = <String, int>{
    for (final p in _listenableStatefulSpec.properties) p.name: 0,
  };

  tearDownAll(() {
    final missing = _Coverage.missing();
    if (missing.isNotEmpty) {
      throw StateError(
        'Stateful property suite missed coverage floors: ${missing.join(', ')}',
      );
    }
    final vacuous = [
      for (final e in temporalTriggers.entries)
        if (e.value == 0) e.key,
    ];
    if (vacuous.isNotEmpty) {
      throw StateError(
        'Temporal oracle properties were vacuous across suite: '
        '${vacuous.join(', ')}',
      );
    }
  });

  group('V-T-RT-VL-007 stateful model-based property tests', () {
    for (var g = 0; g < graphs; g++) {
      final spec = _GraphSpec.generate(seed, g);
      test('seed=$seed graph=$g', () async {
        final report = await temporalPropertyTest<_ListenableVm>(
          create: (_, _) {
            final harness = _Harness(spec);
            final monitor = _listenableStatefulSpec.createMonitor(
              name: 'FpListenableStateful',
            )..onCreate(initialState: harness.observe());
            return (model: _Model(spec), harness: harness, monitor: monitor);
          },
          actions: _listenableActions(spec),
          dispose: (vm) {
            vm.monitor.onDispose();
            vm.harness.close();
          },
          runs: cycles,
          maxSteps: steps,
          seed: spec.seed,
          drainBeforeCheck: false,
          checkQuiescence: true,
        );
        for (final entry in report.coverage.entries) {
          temporalTriggers[entry.key] =
              (temporalTriggers[entry.key] ?? 0) + entry.value.triggers;
        }
      });
    }
  });

  group('V-T-RT-VL-010 selective stateful model-based property tests', () {
    test(
      'active-branch-only subscriptions, plain ValueNotifier covariant bridge, '
      'mid-flush pull, batched attach, and throw rollback',
      () async {
        final selectiveCov = _SelectiveCoverage();
        final selectiveTriggers = <String, int>{
          for (final p in _listenableSelectiveSpec.properties) p.name: 0,
        };
        final report = await temporalPropertyTest<_SelectiveVm>(
          create: (_, _) {
            final vm = _SelectiveVm(selectiveCov);
            vm.monitor.onCreate(initialState: vm.observe());
            return vm;
          },
          actions: _selectiveActions(),
          dispose: (vm) {
            vm.monitor.onDispose();
            vm.dispose();
          },
          runs: 30,
          maxSteps: 30,
          seed: seed,
          drainBeforeCheck: false,
          checkQuiescence: true,
        );
        for (final entry in report.coverage.entries) {
          selectiveTriggers[entry.key] =
              (selectiveTriggers[entry.key] ?? 0) + entry.value.triggers;
        }
        expect(selectiveCov.missing(), isEmpty);
        final vacuous = [
          for (final e in selectiveTriggers.entries)
            if (e.value == 0) e.key,
        ];
        expect(vacuous, isEmpty);
      },
    );
  });
}

final class _SelectiveCoverage {
  int switches = 0;
  int inactiveWrites = 0;
  int sharedPreserved = 0;
  int bridgeDedups = 0;
  int otherBranchMidFlushPulls = 0;
  int batchedAttachCommits = 0;
  int batchedAttachReverts = 0;
  int asyncBatchRejections = 0;
  int switchRollbacks = 0;
  int shapeChecks = 0;
  int sharedAddCallsSeen = 0;
  int guardedDefers = 0;
  int nestedAsyncRejects = 0;
  int externalBatchAttachReverts = 0;

  List<String> missing() => <String>[
    if (switches == 0) 'switches',
    if (inactiveWrites == 0) 'inactiveWrites',
    if (sharedPreserved == 0) 'sharedPreserved',
    if (bridgeDedups == 0) 'bridgeDedups',
    if (otherBranchMidFlushPulls == 0) 'otherBranchMidFlushPulls',
    if (batchedAttachCommits == 0) 'batchedAttachCommits',
    if (batchedAttachReverts == 0) 'batchedAttachReverts',
    if (asyncBatchRejections == 0) 'asyncBatchRejections',
    if (switchRollbacks == 0) 'switchRollbacks',
    if (shapeChecks == 0) 'shapeChecks',
    if (sharedAddCallsSeen == 0) 'sharedAddCallsSeen',
    if (guardedDefers == 0) 'guardedDefers',
    if (nestedAsyncRejects == 0) 'nestedAsyncRejects',
    if (externalBatchAttachReverts == 0) 'externalBatchAttachReverts',
  ];
}

final class _TrackedSharedNotifier<T>
    with ChangeNotifier
    implements BatchValueNotifiable<T> {
  _TrackedSharedNotifier(this._committed);

  T _committed;
  T? _staged;
  bool _hasStaged = false;
  int _version = 0;
  bool _disposed = false;

  int addCalls = 0;
  int dropsToZeroAfterAttach = 0;
  bool _wasEverListened = false;

  @override
  T get value =>
      (_hasStaged && ListenableBatch.isBatching) ? _staged as T : _committed;

  set value(T next) {
    if (_disposed) return;
    if (!_hasStaged && identical(_committed, next)) return;
    _staged = next;
    _hasStaged = true;
    ListenableBatch.schedule(this);
  }

  @override
  int get version => _version;

  @override
  String? get debugLabel => 'sharedSrc';

  @override
  bool get hasListeners => !_disposed && super.hasListeners;

  @override
  void addListener(VoidCallback listener) {
    if (_disposed) return;
    addCalls++;
    _wasEverListened = true;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    if (_disposed) return;
    super.removeListener(listener);
    if (_wasEverListened && !hasListeners) {
      dropsToZeroAfterAttach++;
    }
  }

  @override
  bool commitBatch() {
    if (_disposed || !_hasStaged) return false;
    final next = _staged as T;
    _staged = null;
    _hasStaged = false;
    if (identical(_committed, next)) return false;
    final listening = hasListeners;
    if (listening && _committed == next) return false;
    _committed = next;
    _version++;
    return listening;
  }

  @override
  void notifyBatchListeners() {
    if (_disposed || !hasListeners) return;
    notifyListeners();
  }

  @override
  void discardStaged() {
    _staged = null;
    _hasStaged = false;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _staged = null;
    _hasStaged = false;
    super.dispose();
  }
}

final class _SelectiveObs {
  const _SelectiveObs({
    required this.valuesMatch,
    required this.subscriptionsClean,
    required this.bridgeClean,
    required this.noGlitch,
    required this.schedulerIdle,
  });

  final bool valuesMatch;
  final bool subscriptionsClean;
  final bool bridgeClean;
  final bool noGlitch;
  final bool schedulerIdle;
}

final TemporalSpec<_SelectiveObs, void, String, void, void>
_listenableSelectiveSpec =
    TemporalSpec<_SelectiveObs, void, String, void, void>.all([
      TemporalSpec.invariant(
        'ListenableSelectiveValuesMatch',
        holds: (s) => s.state!.valuesMatch,
      ),
      TemporalSpec.invariant(
        'ListenableSelectiveActiveBranchOnly',
        holds: (s) => s.state!.subscriptionsClean,
      ),
      TemporalSpec.invariant(
        'ListenableSelectivePlainBridgeDedup',
        holds: (s) => s.state!.bridgeClean,
      ),
      TemporalSpec.invariant(
        'ListenableSelectiveAtMostOncePerWave',
        when: (s) =>
            s.event == 'SetCond' ||
            s.event == 'SetChoice' ||
            s.event == 'BatchSwitch' ||
            s.event == 'SelectiveMidFlushPull',
        holds: (s) => s.state!.noGlitch,
      ),
      TemporalSpec.invariant(
        'ListenableSelectiveIdle',
        holds: (s) => s.state!.schedulerIdle,
      ),
    ], debugLabel: 'FpListenableSelectiveStateful');

final class _SelectiveVm {
  _SelectiveVm(this.cov) {
    bridgeInt = bridgeExt.asSignal().asValueListenable();
    bridgeObj = (bridgeExt as ValueListenable<Object?>)
        .asSignal()
        .asValueListenable();

    onTrue = (sharedSrc, bridgeInt).zip.mapN((int s, int b) {
      trueEvals++;
      return s * 10 + b;
    }, debugLabel: 'onTrue');
    fallbackBranch = (sharedSrc, bridgeObj).zip.mapN((int s, Object? b) {
      fallbackEvals++;
      if (armThrow) {
        throw StateError('selective branch throw');
      }
      return s * 100 + (b! as int);
    }, debugLabel: 'fallbackBranch');
    onFalse = nullableSrc.orElse(fallbackBranch, debugLabel: 'orElseFalse');
    nestedNode = cond.choose(
      onTrue: onTrue,
      onFalse: onFalse,
      debugLabel: 'nestedChoose',
    );
    whenNode = cond.when(onTrue, debugLabel: 'whenNode');
    choiceBranchNode = choice.branch<int>(
      onLeft: leftSrc.map(
        (int x) =>
            (int k) => x + k,
      ),
      onRight: rightSrc.map(
        (int x) =>
            (int k) => x * k,
      ),
    );
    selectNode = choice
        .map<SignalChoice<int, int>>((SignalChoice<int, int> c) {
          return switch (c) {
            SignalLeft<int, int>(:final value) => SignalLeft<int, int>(value),
            SignalRight<int, int>(:final value) => SignalRight<int, int>(value),
          };
        })
        .select(
          selectHandlerSrc.map(
            (int bias) =>
                (int k) => bias + k,
          ),
        );
    guardedNode = optSrc
        .map((String? s) => s != null)
        .choose(
          onTrue: optSrc.map((String? s) {
            guardedTrueEvals++;
            return s!.length;
          }),
          onFalse: const ConstantValueListenable<int>(-1),
        );
    extDerived = bridgeInt.map((int x) => x * 10);
    monitor = _listenableSelectiveSpec.createMonitor(
      name: 'FpListenableSelective',
    );
  }

  final _SelectiveCoverage cov;
  late final TemporalMonitor<_SelectiveObs, void, String, void, void> monitor;

  final BatchValueNotifier<bool> cond = BatchValueNotifier<bool>(
    true,
    debugLabel: 'cond',
  );
  final _TrackedSharedNotifier<int> sharedSrc = _TrackedSharedNotifier<int>(1);
  final BatchValueNotifier<int?> nullableSrc = BatchValueNotifier<int?>(
    2,
    debugLabel: 'nullableSrc',
  );
  final _CountingExternalNotifier bridgeExt = _CountingExternalNotifier(3);
  late final ValueListenable<int> bridgeInt;
  late final ValueListenable<Object?> bridgeObj;

  bool armThrow = false;
  int trueEvals = 0;
  int fallbackEvals = 0;
  late final SignalValueListenable<int> onTrue;
  late final SignalValueListenable<int> fallbackBranch;
  late final SignalValueListenable<int> onFalse;
  late final SignalValueListenable<int> nestedNode;
  late final SignalValueListenable<int?> whenNode;

  final BatchValueNotifier<SignalChoice<int, int>> choice =
      BatchValueNotifier<SignalChoice<int, int>>(const SignalLeft<int, int>(3));
  final BatchValueNotifier<int> leftSrc = BatchValueNotifier<int>(4);
  final BatchValueNotifier<int> rightSrc = BatchValueNotifier<int>(5);
  final BatchValueNotifier<int> selectHandlerSrc = BatchValueNotifier<int>(6);
  final BatchValueNotifier<String?> optSrc = BatchValueNotifier<String?>(
    'seed',
  );
  int guardedTrueEvals = 0;
  late final SignalValueListenable<int> guardedNode;
  late final SignalValueListenable<int> extDerived;
  late final SignalValueListenable<int> choiceBranchNode;
  late final SignalValueListenable<int> selectNode;

  bool nestedAttached = false;
  bool whenAttached = false;
  bool choiceAttached = false;
  bool otherBranchAttached = false;
  int nestedNotifications = 0;
  int choiceNotifications = 0;
  bool lastWaveOk = true;

  void _onNestedNotify() => nestedNotifications++;
  void _onWhenNotify() {}
  void _onChoiceNotify() => choiceNotifications++;
  void _onOtherBranchNotify() {}

  int expectedFallback() => sharedSrc.value * 100 + bridgeExt.value;
  int expectedOnFalse() => nullableSrc.value ?? expectedFallback();
  int expectedNested() =>
      cond.value ? sharedSrc.value * 10 + bridgeExt.value : expectedOnFalse();
  int? expectedWhen() =>
      cond.value ? sharedSrc.value * 10 + bridgeExt.value : null;
  int expectedChoiceBranch() => switch (choice.value) {
    SignalLeft<int, int>(:final value) => leftSrc.value + value,
    SignalRight<int, int>(:final value) => rightSrc.value * value,
  };
  int expectedSelect() => switch (choice.value) {
    SignalLeft<int, int>(:final value) => selectHandlerSrc.value + value,
    SignalRight<int, int>(:final value) => value,
  };

  bool get _needsOnTrue =>
      (nestedAttached && cond.value) || (whenAttached && cond.value);
  bool get _needsNullable => nestedAttached && !cond.value;
  bool get _needsFallback =>
      (nestedAttached && !cond.value && nullableSrc.value == null) ||
      otherBranchAttached;

  bool checkSubscriptionsClean() {
    final expectCond = nestedAttached || whenAttached;
    final expectShared = _needsOnTrue || _needsFallback;
    final expectNullable = _needsNullable;
    final isLeft = choice.value is SignalLeft<int, int>;
    final expectChoice = choiceAttached;
    final expectLeft = choiceAttached && isLeft;
    final expectRight = choiceAttached && !isLeft;
    final expectSelectHandler = choiceAttached && isLeft;

    return cond.hasListeners == expectCond &&
        sharedSrc.hasListeners == expectShared &&
        nullableSrc.hasListeners == expectNullable &&
        choice.hasListeners == expectChoice &&
        leftSrc.hasListeners == expectLeft &&
        rightSrc.hasListeners == expectRight &&
        selectHandlerSrc.hasListeners == expectSelectHandler;
  }

  bool checkBridgeClean() {
    final expectedCount = (_needsOnTrue || _needsFallback) ? 1 : 0;
    return bridgeExt.listenerCount == expectedCount;
  }

  bool checkValuesMatch() =>
      nestedNode.value == expectedNested() &&
      whenNode.value == expectedWhen() &&
      choiceBranchNode.value == expectedChoiceBranch() &&
      selectNode.value == expectedSelect();

  _SelectiveObs observe() => _SelectiveObs(
    valuesMatch: checkValuesMatch(),
    subscriptionsClean: checkSubscriptionsClean(),
    bridgeClean: checkBridgeClean(),
    noGlitch: lastWaveOk,
    schedulerIdle: !ListenableBatch.isBatching,
  );

  void attachPrimary({bool? withWhen}) {
    if (!nestedAttached) {
      nestedNode.addListener(_onNestedNotify);
      nestedAttached = true;
    }
    if ((withWhen ?? false) && !whenAttached) {
      whenNode.addListener(_onWhenNotify);
      whenAttached = true;
    }
  }

  void detachPrimary() {
    if (nestedAttached) {
      nestedNode.removeListener(_onNestedNotify);
      nestedAttached = false;
    }
    if (whenAttached) {
      whenNode.removeListener(_onWhenNotify);
      whenAttached = false;
    }
  }

  void dispose() {
    detachPrimary();
    if (choiceAttached) {
      choiceBranchNode.removeListener(_onChoiceNotify);
      selectNode.removeListener(_onChoiceNotify);
      choiceAttached = false;
    }
    if (otherBranchAttached) {
      fallbackBranch.removeListener(_onOtherBranchNotify);
      otherBranchAttached = false;
    }
    cond.dispose();
    sharedSrc.dispose();
    nullableSrc.dispose();
    bridgeExt.dispose();
    choice.dispose();
    leftSrc.dispose();
    rightSrc.dispose();
    selectHandlerSrc.dispose();
    optSrc.dispose();
  }
}

void _recordSelectiveStep(
  _SelectiveVm vm,
  String event,
  PbtContext ctx,
  void Function() body,
) {
  ctx.classify(event);
  try {
    vm.lastWaveOk = true;
    body();
    vm.monitor.onStateChange(vm.observe(), event: event);
  } catch (err) {
    final zone = TemporalTestZone.current;
    if (zone == null) rethrow;
    zone.reportViolation(
      TemporalViolation.fromSnapshots(
        monitorName: 'FpListenableSelective',
        propertyName: event,
        propertyKind: 'Invariant',
        formulaDescription: event,
        reason: '$err',
        stepIndex: 0,
        trace: const [],
      ),
    );
  }
}

List<PbtAction<_SelectiveVm>> _selectiveActions() {
  final intGen = Gen.integer(min: 1, max: 12);
  final nullableGen = Gen.integer(min: 1, max: 12).nullable();
  return <PbtAction<_SelectiveVm>>[
    PbtAction.withInput<_SelectiveVm, (bool, int?)>(
      name: 'SetCond',
      weight: 3,
      input: Gen.combine2(Gen.boolean(), nullableGen),
      run: (vm, input, ctx) => _recordSelectiveStep(vm, 'SetCond', ctx, () {
        final (nextCond, nextNull) = input;
        vm.cov.switches++;
        final wasDirectFallbackToTrue =
            vm.nestedAttached &&
            !vm.whenAttached &&
            vm.cond.value != nextCond &&
            (vm.cond.value == false &&
                    vm.nullableSrc.value == null &&
                    nextCond ||
                vm.cond.value == true && !nextCond && nextNull == null);
        final dropsBefore = vm.sharedSrc.dropsToZeroAfterAttach;
        final n0 = vm.nestedNotifications;

        ListenableBatch.run(() {
          vm.cond.value = nextCond;
          vm.nullableSrc.value = nextNull;
        });

        final deltaN = vm.nestedNotifications - n0;
        vm.lastWaveOk = deltaN <= 1;
        expect(deltaN, lessThanOrEqualTo(1));
        if (wasDirectFallbackToTrue) {
          vm.cov.sharedPreserved++;
          expect(vm.sharedSrc.addCalls, greaterThan(0));
          vm.cov.sharedAddCallsSeen++;
          expect(vm.sharedSrc.dropsToZeroAfterAttach, dropsBefore);
        }
        if (vm.nestedAttached && vm.checkBridgeClean()) {
          vm.cov.bridgeDedups++;
        }
      }),
    ),
    PbtAction.withInput<_SelectiveVm, int>(
      name: 'WriteInactiveBranch',
      weight: 2,
      input: intGen,
      run: (vm, val, ctx) =>
          _recordSelectiveStep(vm, 'WriteInactiveBranch', ctx, () {
            if (vm.nestedAttached && vm.cond.value && !vm.otherBranchAttached) {
              vm.cov.inactiveWrites++;
              final beforeEvals = vm.fallbackEvals;
              final beforeNotifies = vm.nestedNotifications;
              vm.nullableSrc.value = vm.nullableSrc.value == null ? val : null;
              expect(vm.fallbackEvals, beforeEvals);
              expect(vm.nestedNotifications, beforeNotifies);
            } else if (vm.nestedAttached &&
                !vm.cond.value &&
                !vm.whenAttached &&
                vm.nullableSrc.value != null &&
                !vm.otherBranchAttached) {
              vm.cov.inactiveWrites++;
              final beforeTrue = vm.trueEvals;
              final beforeFall = vm.fallbackEvals;
              final beforeNotifies = vm.nestedNotifications;
              vm.sharedSrc.value = val;
              vm.bridgeExt.value = val + 1;
              expect(vm.trueEvals, beforeTrue);
              expect(vm.fallbackEvals, beforeFall);
              expect(vm.nestedNotifications, beforeNotifies);
            } else {
              vm.cov.inactiveWrites++;
              final isLeft = vm.choice.value is SignalLeft<int, int>;
              final target = isLeft ? vm.rightSrc : vm.leftSrc;
              final beforeNotifies = vm.choiceNotifications;
              target.value = val;
              expect(vm.choiceNotifications, beforeNotifies);
            }
          }),
    ),
    PbtAction.withInput<_SelectiveVm, (bool, int)>(
      name: 'SetChoice',
      weight: 2,
      input: Gen.combine2(Gen.boolean(), intGen),
      run: (vm, input, ctx) => _recordSelectiveStep(vm, 'SetChoice', ctx, () {
        final (isLeft, v) = input;
        final before = vm.choiceNotifications;
        vm.choice.value = isLeft
            ? SignalLeft<int, int>(v)
            : SignalRight<int, int>(v);
        final delta = vm.choiceNotifications - before;
        vm.lastWaveOk = delta <= 2;
        expect(delta, lessThanOrEqualTo(2));
      }),
    ),
    PbtAction.withInput<
      _SelectiveVm,
      (bool, int, int?, int, bool, int, int, int)
    >(
      name: 'BatchSwitch',
      weight: 3,
      input: Gen.combine8(
        Gen.boolean(),
        intGen,
        nullableGen,
        intGen,
        Gen.boolean(),
        intGen,
        intGen,
        intGen,
      ),
      run: (vm, input, ctx) => _recordSelectiveStep(vm, 'BatchSwitch', ctx, () {
        final (nc, nShared, nNull, nBridge, nl, nLeft, nRight, nBias) = input;
        vm.cov.switches++;
        final n0 = vm.nestedNotifications;
        final c0 = vm.choiceNotifications;
        ListenableBatch.run(() {
          vm.cond.value = nc;
          vm.sharedSrc.value = nShared;
          vm.nullableSrc.value = nNull;
          vm.bridgeExt.value = nBridge;
          vm.choice.value = nl
              ? SignalLeft<int, int>(nLeft)
              : SignalRight<int, int>(nRight);
          vm.leftSrc.value = nLeft;
          vm.rightSrc.value = nRight;
          vm.selectHandlerSrc.value = nBias;
        });
        final dn = vm.nestedNotifications - n0;
        final dc = vm.choiceNotifications - c0;
        vm.lastWaveOk = dn <= 1 && dc <= 2;
        expect(dn, lessThanOrEqualTo(1));
        expect(dc, lessThanOrEqualTo(2));
        if (vm.nestedAttached && vm.checkBridgeClean()) {
          vm.cov.bridgeDedups++;
        }
      }),
    ),
    PbtAction.withInput<_SelectiveVm, bool>(
      name: 'ToggleNestedAttach',
      weight: 2,
      input: Gen.boolean(),
      run: (vm, attachWhen, ctx) =>
          _recordSelectiveStep(vm, 'ToggleNestedAttach', ctx, () {
            if (vm.nestedAttached) {
              vm.detachPrimary();
            } else {
              vm.attachPrimary(withWhen: attachWhen);
            }
          }),
    ),
    PbtAction<_SelectiveVm>.guided(
      name: 'ToggleChoiceAttach',
      run: (vm, ctx) => _recordSelectiveStep(vm, 'ToggleChoiceAttach', ctx, () {
        if (vm.choiceAttached) {
          vm.choiceBranchNode.removeListener(vm._onChoiceNotify);
          vm.selectNode.removeListener(vm._onChoiceNotify);
          vm.choiceAttached = false;
        } else {
          vm.choiceBranchNode.addListener(vm._onChoiceNotify);
          vm.selectNode.addListener(vm._onChoiceNotify);
          vm.choiceAttached = true;
        }
      }),
    ),
    PbtAction<_SelectiveVm>.guided(
      name: 'ToggleOtherBranchListener',
      run: (vm, ctx) =>
          _recordSelectiveStep(vm, 'ToggleOtherBranchListener', ctx, () {
            if (vm.otherBranchAttached) {
              vm.fallbackBranch.removeListener(vm._onOtherBranchNotify);
              vm.otherBranchAttached = false;
            } else {
              vm.fallbackBranch.addListener(vm._onOtherBranchNotify);
              vm.otherBranchAttached = true;
            }
          }),
    ),
    PbtAction.withInput<_SelectiveVm, int>(
      name: 'SelectiveMidFlushPull',
      weight: 2,
      input: intGen,
      run: (vm, nextShared, ctx) =>
          _recordSelectiveStep(vm, 'SelectiveMidFlushPull', ctx, () {
            vm.cov.otherBranchMidFlushPulls++;
            vm.attachPrimary();
            vm.cond.value = true;
            vm.nullableSrc.value = 1;
            final hadOther = vm.otherBranchAttached;
            if (!hadOther) {
              vm.fallbackBranch.addListener(vm._onOtherBranchNotify);
              vm.otherBranchAttached = true;
            }

            int? pulledValue;
            int? fallbackDeltaDuringPull;
            late VoidCallback midHook;
            midHook = () {
              final fBefore = vm.fallbackEvals;
              pulledValue = vm.nestedNode.value;
              fallbackDeltaDuringPull = vm.fallbackEvals - fBefore;
            };
            vm.sharedSrc.addListener(midHook);
            final nextVal = vm.sharedSrc.value + nextShared;
            final trueBefore = vm.trueEvals;
            final fallbackBefore = vm.fallbackEvals;
            final n0 = vm.nestedNotifications;
            vm.sharedSrc.value = nextVal;
            vm.sharedSrc.removeListener(midHook);

            expect(pulledValue, vm.expectedNested());
            expect(fallbackDeltaDuringPull, 0);
            expect(vm.trueEvals, trueBefore + 1);
            expect(vm.fallbackEvals, fallbackBefore + 1);
            expect(vm.nestedNotifications - n0, lessThanOrEqualTo(1));
            if (!hadOther) {
              vm.fallbackBranch.removeListener(vm._onOtherBranchNotify);
              vm.otherBranchAttached = false;
            }
          }),
    ),
    PbtAction.withInput<_SelectiveVm, (bool, int)>(
      name: 'BatchedAttachToggle',
      weight: 2,
      input: Gen.combine2(Gen.boolean(), intGen),
      run: (vm, input, ctx) =>
          _recordSelectiveStep(vm, 'BatchedAttachToggle', ctx, () {
            final (revert, nextShared) = input;
            vm.detachPrimary();
            final prevCond = vm.cond.value;
            final prevShared = vm.sharedSrc.value;
            final prevNull = vm.nullableSrc.value;

            ListenableBatch.run(() {
              vm.cond.value = !prevCond;
              vm.sharedSrc.value = prevShared + nextShared;
              vm.nullableSrc.value = null;
              vm.attachPrimary();
              if (revert) {
                vm.cond.value = prevCond;
                vm.sharedSrc.value = prevShared;
                vm.nullableSrc.value = prevNull;
              }
            });
            if (revert) {
              vm.cov.batchedAttachReverts++;
            } else {
              vm.cov.batchedAttachCommits++;
            }
            expect(vm.nestedNode.value, vm.expectedNested());
            expect(vm.checkSubscriptionsClean(), isTrue);
          }),
    ),
    PbtAction.withInput<_SelectiveVm, int>(
      name: 'RejectAsyncBatch',
      input: intGen,
      run: (vm, delta, ctx) =>
          _recordSelectiveStep(vm, 'RejectAsyncBatch', ctx, () {
            vm.cov.asyncBatchRejections++;
            final prevShared = vm.sharedSrc.value;
            final prevCond = vm.cond.value;
            expect(
              () => ListenableBatch.run(() async {
                vm.cond.value = !prevCond;
                vm.sharedSrc.value = prevShared + delta;
              }),
              throwsArgumentError,
            );
            expect(ListenableBatch.isBatching, isFalse);
            expect(vm.sharedSrc.value, prevShared);
            expect(vm.cond.value, prevCond);
            expect(vm.nestedNode.value, vm.expectedNested());

            // N1: nested async batch inside synchronous outer batch discards
            // staged writes (both uncaught and caught).
            vm.cov.nestedAsyncRejects++;
            expect(
              () => ListenableBatch.run(() {
                return ListenableBatch.run(() async {
                  vm.cond.value = !prevCond;
                  vm.sharedSrc.value = prevShared + delta;
                });
              }),
              throwsArgumentError,
            );
            expect(ListenableBatch.isBatching, isFalse);
            expect(vm.sharedSrc.value, prevShared);
            expect(vm.cond.value, prevCond);

            ListenableBatch.run(() {
              try {
                ListenableBatch.run(() async {
                  vm.cond.value = !prevCond;
                  vm.sharedSrc.value = prevShared + delta;
                });
              } on ArgumentError {
                // Caught by caller; outer synchronous batch still discards.
              }
            });
            expect(ListenableBatch.isBatching, isFalse);
            expect(vm.sharedSrc.value, prevShared);
            expect(vm.cond.value, prevCond);
            expect(vm.nestedNode.value, vm.expectedNested());
          }),
    ),
    PbtAction<_SelectiveVm>.guided(
      name: 'GuardedSwitchO1',
      run: (vm, ctx) => _recordSelectiveStep(vm, 'GuardedSwitchO1', ctx, () {
        vm.cov.guardedDefers++;
        void noop() {}
        vm.guardedNode.addListener(noop);
        try {
          vm.optSrc.value = 'abc';
          expect(vm.guardedNode.value, 3);
          final evalsBefore = vm.guardedTrueEvals;
          vm.optSrc.value = null;
          expect(vm.guardedNode.value, -1);
          expect(vm.guardedTrueEvals, evalsBefore);
        } finally {
          vm.guardedNode.removeListener(noop);
        }
      }),
    ),
    PbtAction<_SelectiveVm>.guided(
      name: 'ExternalBatchAttachRevert',
      run: (vm, ctx) =>
          _recordSelectiveStep(vm, 'ExternalBatchAttachRevert', ctx, () {
            vm.cov.externalBatchAttachReverts++;
            final prev = vm.bridgeExt.value;
            expect(vm.extDerived.value, prev * 10);
            void noop() {}
            ListenableBatch.run(() {
              vm.bridgeExt.value = prev + 1;
              vm.extDerived.addListener(noop);
              vm.extDerived.removeListener(noop);
            });
            vm.bridgeExt.value = prev;
            expect(vm.extDerived.value, prev * 10);
            expect(vm.checkBridgeClean(), isTrue);
          }),
    ),
    PbtAction<_SelectiveVm>.guided(
      name: 'SwitchThrowRollback',
      run: (vm, ctx) =>
          _recordSelectiveStep(vm, 'SwitchThrowRollback', ctx, () {
            vm.cov.switchRollbacks++;
            final hadOther = vm.otherBranchAttached;
            if (hadOther) {
              vm.fallbackBranch.removeListener(vm._onOtherBranchNotify);
              vm.otherBranchAttached = false;
            }
            vm.cond.value = true;
            vm.nullableSrc.value = null;
            vm.attachPrimary();
            vm.sharedSrc.value = vm.sharedSrc.value + 1;
            final savedValue = vm.nestedNode.value;
            vm.armThrow = true;
            expect(() => vm.cond.value = false, throwsStateError);
            expect(vm.nestedNode.value, savedValue);
            expect(vm.sharedSrc.hasListeners, isTrue);
            expect(vm.nullableSrc.hasListeners, isFalse);
            vm.armThrow = false;
            vm.cond.value = true;
            if (hadOther) {
              vm.fallbackBranch.addListener(vm._onOtherBranchNotify);
              vm.otherBranchAttached = true;
            }
            expect(vm.nestedNode.value, vm.expectedNested());
          }),
    ),
    PbtAction<_SelectiveVm>.guided(
      name: 'InspectSelectiveShape',
      run: (vm, ctx) =>
          _recordSelectiveStep(vm, 'InspectSelectiveShape', ctx, () {
            vm.cov.shapeChecks++;
            final t0 = vm.trueEvals;
            final f0 = vm.fallbackEvals;
            final b0 = vm.bridgeExt.listenerCount;
            final shape = ValueShapeGraph.of(vm.nestedNode);
            expect(vm.trueEvals, t0);
            expect(vm.fallbackEvals, f0);
            expect(vm.bridgeExt.listenerCount, b0);
            expect(shape.root.identityKey, same(vm.nestedNode.identityKey));
            expect(shape.hasDiamond, isTrue);
            expect(shape.toMermaid(), contains('-.->'));
            expect(shape.toJsonObject()['format'], ValueShapeGraph.format);
          }),
    ),
  ];
}
