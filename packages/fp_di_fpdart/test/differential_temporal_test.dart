// Differential temporal cross-verification between `fp_di` and `fp_di_fpdart`.
//
// Drives identical seeded multi-scope lifecycle histories in lockstep against
// both runtimes via `temporal_prop`'s `TemporalGenerator` + `TemporalSpec`,
// asserting semantic parity across scope phases, node phases, lookup values,
// operation outcomes, LIFO/dependent-first release ordering, and lease balance.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:fp_di/fp_di.dart' as core;
import 'package:fp_di_fpdart/fp_di_fpdart.dart' as fp;
import 'package:fpdart/fpdart.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Seeded graph descriptors
// ---------------------------------------------------------------------------

enum _Mode { synchronous, microtask, gate }

enum _ReadKind { required, optional }

final class _StepDesc {
  const _StepDesc(
    this.create,
    this.dispose, {
    this.failCreate = false,
    this.failDispose = false,
  });

  final _Mode create;
  final _Mode dispose;
  final bool failCreate;
  final bool failDispose;
}

final class _ReadDesc {
  const _ReadDesc(this.scope, this.index, this.kind);

  final int scope;
  final int index;
  final _ReadKind kind;
}

final class _NodeDesc {
  const _NodeDesc(
    this.scope,
    this.index,
    this.keyName,
    this.reads,
    this.steps, {
    this.isEffect = false,
    this.contributesToSet = false,
    this.isLazy = false,
  });

  final int scope;
  final int index;
  final String keyName;
  final List<_ReadDesc> reads;
  final List<_StepDesc> steps;
  final bool isEffect;
  final bool contributesToSet;
  final bool isLazy;

  bool get hasPlainKey => !isEffect && !contributesToSet;

  String get id => 's${scope}n$index';

  core.TypedIdentityKey<int> coreKey() =>
      core.TypedIdentityKey<int>.named(keyName);
  fp.DiKey<int> fpKey() => fp.DiKey<int>(name: keyName);
}

final class _ScopeDesc {
  const _ScopeDesc(this.parent, this.nodes);

  final int parent;
  final List<_NodeDesc> nodes;
}

final class _GraphDesc {
  const _GraphDesc(this.seed, this.index, this.scopes);

  final int seed;
  final int index;
  final List<_ScopeDesc> scopes;

  int get propertySeed => (seed * 1000003 + index * 9173 + 7) & 0x3fffffff;

  String scopeName(int s) => s == 0 ? 'root' : 'scope$s';

  List<int> chain(int s) => [
    for (var at = s; at >= 0; at = scopes[at].parent) at,
  ];
}

const _sharedSetName = 'diff_tags';
const _coreSetKey = core.DiSetKey<int>(name: _sharedSetName);
const _fpSetKey = fp.DiSetKey<int>(name: _sharedSetName);

_GraphDesc _buildGraph(int seed, int index) {
  final random = Random((seed * 41 + index * 29 + 5) & 0x3fffffff);
  _Mode mode() => _Mode.values[random.nextInt(3)];

  final scopeCount = 2 + random.nextInt(2); // 2 or 3 scopes
  final scopes = <_ScopeDesc>[];

  for (var s = 0; s < scopeCount; s++) {
    final parent = s == 0 ? -1 : (s == 1 ? 0 : random.nextInt(s));
    final count = 2 + random.nextInt(3);
    final nodes = <_NodeDesc>[];
    final chain = [for (var at = parent; at >= 0; at = scopes[at].parent) at];

    for (var j = 0; j < count; j++) {
      final candidates = <(int, int)>[
        for (var i = 0; i < j; i++)
          if (nodes[i].hasPlainKey) (s, i),
        for (final a in chain)
          for (var i = 0; i < scopes[a].nodes.length; i++)
            if (scopes[a].nodes[i].hasPlainKey) (a, i),
      ];

      final reads = <_ReadDesc>[];
      final readCount = candidates.isEmpty ? 0 : random.nextInt(3);
      for (var r = 0; r < readCount; r++) {
        final pick = candidates[random.nextInt(candidates.length)];
        if (reads.any((e) => e.scope == pick.$1 && e.index == pick.$2)) {
          continue;
        }
        final kind = random.nextInt(4) == 0
            ? _ReadKind.optional
            : _ReadKind.required;
        reads.add(_ReadDesc(pick.$1, pick.$2, kind));
      }

      // Shadowing: a child node may reuse an ancestor plain key name.
      final ancestorKeys = <String>[
        for (final a in chain)
          for (final n in scopes[a].nodes)
            if (n.hasPlainKey) n.keyName,
      ];
      final sameScopeKeys = <String>{
        for (final n in nodes)
          if (n.hasPlainKey) n.keyName,
      };
      final canShadow = ancestorKeys.where((k) => !sameScopeKeys.contains(k));
      final shadowList = canShadow.toList();
      final shadows = shadowList.isNotEmpty && random.nextInt(4) == 0;
      final isEffect = !shadows && j == count - 1 && random.nextInt(3) == 0;
      final isSetContribution = !shadows && !isEffect && random.nextInt(5) == 0;
      final isLazy = !isEffect && !isSetContribution && random.nextInt(5) == 0;

      final keyName = shadows
          ? shadowList[random.nextInt(shadowList.length)]
          : 'k${s}_$j';

      // Avoid reading the node's own key through a shadowed name.
      reads.removeWhere((r) {
        final target = r.scope == s
            ? nodes[r.index]
            : scopes[r.scope].nodes[r.index];
        return target.keyName == keyName;
      });

      final stepCount = 1 + random.nextInt(2);
      final steps = <_StepDesc>[
        for (var k = 0; k < stepCount; k++)
          () {
            final cMode = mode();
            final dMode = mode();
            return _StepDesc(
              cMode,
              dMode,
              failCreate: cMode != _Mode.gate && random.nextInt(7) == 0,
              failDispose: dMode != _Mode.gate && random.nextInt(6) == 0,
            );
          }(),
      ];

      nodes.add(
        _NodeDesc(
          s,
          j,
          keyName,
          reads,
          steps,
          isEffect: isEffect,
          contributesToSet: isSetContribution,
          isLazy: isLazy,
        ),
      );
    }
    scopes.add(_ScopeDesc(parent, nodes));
  }
  return _GraphDesc(seed, index, scopes);
}

// ---------------------------------------------------------------------------
// Paired runtime harness
// ---------------------------------------------------------------------------

final class _GatePair {
  _GatePair(this.id, this.kind);

  final String id;
  final String kind;
  bool coreArrived = false;
  bool fpArrived = false;
  final Completer<void> coreCompleter = Completer<void>();
  final Completer<void> fpCompleter = Completer<void>();
}

final class _OpOutcome {
  const _OpOutcome(this.label, this.coreOk, this.fpOk);

  final String label;
  final bool coreOk;
  final bool fpOk;

  bool get agrees => coreOk == fpOk;
}

final class _RuntimeSide {
  _RuntimeSide(this.name);

  final String name;
  final liveStack = <String, List<int>>{};
  final releaseLog = <String>[];
  final releaseActive = <String, int>{};
  final disposedCounts = <int, int>{};
  final createdUids = <int>[];
  final invocations = <String, int>{};
  String? violation;

  void recordViolation(String msg) {
    violation ??= '[$name] $msg';
  }
}

final class _DiffHarness {
  _DiffHarness(this.graph) {
    for (final s in graph.scopes) {
      for (final n in s.nodes) {
        _coreSide.liveStack[n.id] = <int>[];
        _fpSide.liveStack[n.id] = <int>[];
        _coreSide.releaseActive[n.id] = 0;
        _fpSide.releaseActive[n.id] = 0;
      }
    }
  }

  final _GraphDesc graph;
  final coreScopes = <int, core.Scope>{};
  final fpScopes = <int, fp.Scope>{};
  final _coreSide = _RuntimeSide('fp_di');
  final _fpSide = _RuntimeSide('fp_di_fpdart');

  final pendingGates = <_GatePair>[];
  final _gatesById = <String, _GatePair>{};

  final _coreOps = <Future<bool>>[];
  final _fpOps = <Future<bool>>[];
  final settledOutcomes = <_OpOutcome>[];
  final operations = <Future<void>>[];

  final coreLazyHandles = <String, core.Lazy<int>>{};
  final fpLazyHandles = <String, fp.Lazy<int>>{};

  bool _settling = false;

  Future<void> _waitGate(bool isCore, String gateId, String kind) {
    if (_settling) return Future<void>.value();
    final pair = _gatesById.putIfAbsent(gateId, () => _GatePair(gateId, kind));
    if (isCore) {
      pair.coreArrived = true;
      if (pair.fpArrived) {
        _gatesById.remove(gateId);
        pendingGates.add(pair);
      }
      return pair.coreCompleter.future;
    } else {
      pair.fpArrived = true;
      if (pair.coreArrived) {
        _gatesById.remove(gateId);
        pendingGates.add(pair);
      }
      return pair.fpCompleter.future;
    }
  }

  Future<void> _settle(
    bool isCore,
    _Mode mode,
    String gateId,
    String kind,
  ) async {
    switch (mode) {
      case _Mode.synchronous:
        return;
      case _Mode.microtask:
        await Future<void>.value();
      case _Mode.gate:
        await _waitGate(isCore, gateId, kind);
    }
  }

  Future<int> _runCreate(bool isCore, _NodeDesc node, int step) async {
    final side = isCore ? _coreSide : _fpSide;
    final key = 'create:${node.id}:$step';
    final call = side.invocations[key] = (side.invocations[key] ?? 0) + 1;
    final spec = node.steps[step];
    await _settle(isCore, spec.create, 'c:${node.id}:$step:$call', 'create');
    if (spec.failCreate && call == 1) {
      throw StateError('create ${node.id} $step');
    }
    // Encode (scope, index, step, call) deterministically so concurrent
    // activation scheduling of independent siblings cannot flip global IDs,
    // while every creation/reactivation stays unique for LIFO and parity checks.
    final uid = (((node.scope * 100) + node.index) * 100 + step) * 1000 + call;
    side.createdUids.add(uid);
    side.liveStack[node.id]!.add(uid);
    return uid;
  }

  Future<void> _runDispose(
    bool isCore,
    _NodeDesc node,
    int step,
    int uid,
  ) async {
    final side = isCore ? _coreSide : _fpSide;
    final id = node.id;
    final concurrent = side.releaseActive[id] = side.releaseActive[id]! + 1;
    if (concurrent > 1) {
      side.recordViolation('concurrent dispose on $id');
    }
    try {
      final stack = side.liveStack[id]!;
      if (stack.isEmpty || stack.last != uid) {
        side.recordViolation(
          'non-LIFO dispose on $id: got $uid, expected '
          '${stack.isEmpty ? 'none' : stack.last}',
        );
      } else {
        stack.removeLast();
      }
      final count = side.disposedCounts[uid] =
          (side.disposedCounts[uid] ?? 0) + 1;
      if (count > 1) {
        side.recordViolation('uid $uid disposed $count times');
      }
      side.releaseLog.add('$id:$step');
      final key = 'dispose:${node.id}:$step';
      final call = side.invocations[key] = (side.invocations[key] ?? 0) + 1;
      final spec = node.steps[step];
      await _settle(
        isCore,
        spec.dispose,
        'd:${node.id}:$step:$call',
        'dispose',
      );
      if (spec.failDispose) {
        throw StateError('dispose $id $step');
      }
    } finally {
      side.releaseActive[id] = side.releaseActive[id]! - 1;
    }
  }

  core.ComponentBase _buildCoreComponent(_NodeDesc node) {
    core.Dependency<int> dep = node.reads.isEmpty
        ? core.Dependency<int>(create: () => 0)
        : node.reads
              .map((r) {
                final target = graph.scopes[r.scope].nodes[r.index];
                return switch (r.kind) {
                  _ReadKind.required => core.Dependency.require<int>(
                    key: target.coreKey(),
                  ),
                  _ReadKind.optional => core.Dependency.maybe<int>(
                    key: target.coreKey(),
                  ).map<int>((v) => v ?? 0),
                };
              })
              .reduce((l, r) => (l, r).zip.map<int>((v) => v.$1 + v.$2));

    if (!node.contributesToSet && node.index == 1) {
      dep = (
        dep,
        core.Dependency.maybeSet<int>(key: _coreSetKey),
      ).zip.map<int>((v) => v.$1 + v.$2.length);
    }

    for (var k = 0; k < node.steps.length; k++) {
      final step = k;
      dep = dep.map<int>(
        (_) => _runCreate(true, node, step),
        dispose: (uid) => _runDispose(true, node, step, uid),
      );
    }

    if (node.isLazy) {
      dep = dep.lazy().map<int>((lazy) {
        coreLazyHandles[node.id] = lazy;
        return 700 + node.index;
      });
    }

    if (node.isEffect) {
      return core.Component<int>.effect(dependency: dep, debugLabel: node.id);
    }
    if (node.contributesToSet) {
      return core.Component<int>.into(
        key: _coreSetKey,
        dependency: dep,
        debugLabel: node.id,
      );
    }
    return core.Component<int>(
      key: node.coreKey(),
      dependency: dep,
      debugLabel: node.id,
    );
  }

  fp.Component<Object?> _buildFpComponent(_NodeDesc node) {
    fp.Dependency<int> dep = node.reads.isEmpty
        ? fp.Dependency<int>.of(0)
        : node.reads
              .map((r) {
                final target = graph.scopes[r.scope].nodes[r.index];
                return switch (r.kind) {
                  _ReadKind.required => fp.Dependency.require<int>(
                    key: target.fpKey(),
                  ),
                  _ReadKind.optional => fp.Dependency.option<int>(
                    key: target.fpKey(),
                  ).map<int>((opt) => opt.getOrElse(() => 0)),
                };
              })
              .reduce((l, r) => (l, r).zip.map<int>((v) => v.$1 + v.$2));

    if (!node.contributesToSet && node.index == 1) {
      dep = (
        dep,
        fp.Dependency.optionSet<int>(key: _fpSetKey),
      ).zip.map<int>((v) => v.$1 + v.$2.length);
    }

    for (var k = 0; k < node.steps.length; k++) {
      final step = k;
      dep = dep.mapTask<int>(
        (_) => Task(() => _runCreate(false, node, step)),
        dispose: (uid) => _runDispose(false, node, step, uid),
      );
    }

    if (node.isLazy) {
      dep = dep.lazy().map<int>((lazy) {
        fpLazyHandles[node.id] = lazy;
        return 700 + node.index;
      });
    }

    if (node.isEffect) {
      return fp.Component<int>.effect(dependency: dep, debugLabel: node.id);
    }
    if (node.contributesToSet) {
      return fp.Component<int>.into(
        key: _fpSetKey,
        dependency: dep,
        debugLabel: node.id,
      );
    }
    return fp.Component<int>(
      key: node.fpKey(),
      dependency: dep,
      debugLabel: node.id,
    );
  }

  void createRoot() {
    coreScopes[0] = core.Scope(
      module: core.Module(
        components: [
          for (final n in graph.scopes[0].nodes) _buildCoreComponent(n),
        ],
      ),
    );
    fpScopes[0] = fp.Scope(
      components: [for (final n in graph.scopes[0].nodes) _buildFpComponent(n)],
    );
    // Keep error streams drained so neither runtime buffers unhandled errors.
    coreScopes[0]!.errors.listen((_) {});
    fpScopes[0]!.errors.listen((_) {});
  }

  void createChild(int s) {
    final parent = graph.scopes[s].parent;
    coreScopes[s] = coreScopes[parent]!.child(
      module: core.Module(
        components: [
          for (final n in graph.scopes[s].nodes) _buildCoreComponent(n),
        ],
      ),
    );
    final fpChild = fpScopes[parent]!.child(
      components: [for (final n in graph.scopes[s].nodes) _buildFpComponent(n)],
    );
    fpScopes[s] = fpChild.getOrElse(
      (f) => throw StateError('unexpected fp_di_fpdart child failure: $f'),
    );
  }

  final _opLabels = <String>[];
  final _opCoreDone = <bool>[];
  final _opFpDone = <bool>[];

  void _trackPairedOp(
    String label,
    Future<bool> coreFuture,
    Future<bool> fpFuture,
  ) {
    final idx = _coreOps.length;
    _opLabels.add(label);
    _opCoreDone.add(false);
    _opFpDone.add(false);
    bool? coreDone;
    bool? fpDone;
    final cTracked = coreFuture.then((ok) {
      _opCoreDone[idx] = true;
      coreDone = ok;
      if (fpDone != null) {
        settledOutcomes.add(_OpOutcome(label, ok, fpDone!));
      }
      return ok;
    });
    final fTracked = fpFuture.then((ok) {
      _opFpDone[idx] = true;
      fpDone = ok;
      if (coreDone != null) {
        settledOutcomes.add(_OpOutcome(label, coreDone!, ok));
      }
      return ok;
    });
    _coreOps.add(cTracked);
    _fpOps.add(fTracked);
    operations.add(
      Future.wait([_coreOps[idx], _fpOps[idx]]).then<void>((_) {}),
    );
  }

  void runScope(int s) {
    final cFuture = coreScopes[s]!.initialize().then(
      (_) => true,
      onError: (Object _) => false,
    );
    final fFuture = fpScopes[s]!.run().then((exit) => exit.isRight());
    _trackPairedOp('run(${graph.scopeName(s)})', cFuture, fFuture);
  }

  void runBeforeParent(int s) {
    if (!coreScopes.containsKey(s)) createChild(s);
    runScope(s);
  }

  void disposeScope(int s) {
    final cFuture = coreScopes[s]!.dispose().then(
      (_) => true,
      onError: (Object _) => false,
    );
    final fFuture = fpScopes[s]!.dispose().then((exit) => exit.isRight());
    _trackPairedOp('dispose(${graph.scopeName(s)})', cFuture, fFuture);
  }

  void disposeNode(int s, int pick) {
    final cNodes = coreScopes[s]?.nodes;
    final fNodes = fpScopes[s]?.nodes;
    if (cNodes == null || fNodes == null || cNodes.isEmpty || fNodes.isEmpty) {
      return;
    }
    final index = pick % cNodes.length;
    final cFuture = cNodes[index].dispose().then(
      (_) => true,
      onError: (Object _) => false,
    );
    final fFuture = fNodes[index].dispose().then((exit) => exit.isRight());
    _trackPairedOp(
      'disposeNode(${graph.scopeName(s)}[$index])',
      cFuture,
      fFuture,
    );
  }

  void forceLazy(int s, int pick) {
    final lazyNodes = [
      for (final n in graph.scopes[s].nodes)
        if (n.isLazy &&
            coreLazyHandles.containsKey(n.id) &&
            fpLazyHandles.containsKey(n.id))
          n,
    ];
    if (lazyNodes.isEmpty) return;
    final target = lazyNodes[pick % lazyNodes.length];
    final cLazy = coreLazyHandles[target.id]!;
    final fLazy = fpLazyHandles[target.id]!;
    final cFuture = cLazy.force().then(
      (_) => true,
      onError: (Object _) => false,
    );
    final fFuture = fLazy.force().run().then((exit) => exit.isRight());
    _trackPairedOp('forceLazy(${target.id})', cFuture, fFuture);
  }

  void resolveGate(int pick, bool fail) {
    if (pendingGates.isEmpty) return;
    final pair = pendingGates.removeAt(pick % pendingGates.length);
    if (fail) {
      pair.coreCompleter.completeError(StateError('gate ${pair.id}'));
      pair.fpCompleter.completeError(StateError('gate ${pair.id}'));
    } else {
      pair.coreCompleter.complete();
      pair.fpCompleter.complete();
    }
  }

  Future<void> pump([int turns = 12]) async {
    for (var i = 0; i < turns; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Pumps until both runtimes stop advancing their revision or state for two
  /// consecutive event-loop turns (only open gates remain).
  Future<void> pumpQuiescent() async {
    for (var i = 0; i < 40; i++) {
      final beforeCore = [for (final s in coreScopes.values) s.state];
      final beforeFp = [for (final s in fpScopes.values) s.state];
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      var changed = false;
      var idx = 0;
      for (final s in coreScopes.values) {
        if (idx >= beforeCore.length || s.state != beforeCore[idx++]) {
          changed = true;
          break;
        }
      }
      if (!changed) {
        idx = 0;
        for (final s in fpScopes.values) {
          if (idx >= beforeFp.length || !identical(s.state, beforeFp[idx++])) {
            changed = true;
            break;
          }
        }
      }
      if (!changed && i >= 2) break;
    }
  }

  Future<void> settleAll() async {
    _settling = true;
    for (var round = 0; round < 40; round++) {
      await pump(2);
      if (pendingGates.isEmpty && _gatesById.isEmpty) {
        break;
      }
      while (pendingGates.isNotEmpty) {
        final pair = pendingGates.removeAt(0);
        pair.coreCompleter.complete();
        pair.fpCompleter.complete();
      }
      for (final pair in _gatesById.values.toList()) {
        if (!pair.coreCompleter.isCompleted) pair.coreCompleter.complete();
        if (!pair.fpCompleter.isCompleted) pair.fpCompleter.complete();
      }
      _gatesById.clear();
    }
    disposeScope(0);
    for (var round = 0; round < 40; round++) {
      await pump(2);
      while (pendingGates.isNotEmpty) {
        final pair = pendingGates.removeAt(0);
        pair.coreCompleter.complete();
        pair.fpCompleter.complete();
      }
      for (final pair in _gatesById.values.toList()) {
        if (!pair.coreCompleter.isCompleted) pair.coreCompleter.complete();
        if (!pair.fpCompleter.isCompleted) pair.fpCompleter.complete();
      }
      _gatesById.clear();
      if (pendingGates.isEmpty && _gatesById.isEmpty) break;
    }
    await Future.wait(operations).timeout(
      const Duration(seconds: 2),
      onTimeout: () {
        final stuck = [
          for (var i = 0; i < _opLabels.length; i++)
            if (!_opCoreDone[i] || !_opFpDone[i])
              '${_opLabels[i]}(core=${_opCoreDone[i]},fp=${_opFpDone[i]})',
        ];
        throw StateError(
          'settleAll operations hung: $stuck, pending=${pendingGates.length}, '
          'byId=${_gatesById.keys.toList()}',
        );
      },
    );
    await pump(4);
  }

  Future<void> close() async {
    for (final s in coreScopes.values) {
      unawaited(s.dispose().catchError((Object _) {}));
    }
    for (final s in fpScopes.values) {
      unawaited(
        s.dispose().catchError(
          (Object _) => const Right<fp.Cause<fp.DiFailure>, Unit>(unit),
        ),
      );
    }
    while (pendingGates.isNotEmpty) {
      final pair = pendingGates.removeAt(0);
      if (!pair.coreCompleter.isCompleted) pair.coreCompleter.complete();
      if (!pair.fpCompleter.isCompleted) pair.fpCompleter.complete();
    }
    for (final pair in _gatesById.values) {
      if (!pair.coreCompleter.isCompleted) pair.coreCompleter.complete();
      if (!pair.fpCompleter.isCompleted) pair.fpCompleter.complete();
    }
    _gatesById.clear();
    await pump(6);
  }

  DiffObs observe({required bool isTerminal}) {
    final scopePhases = <String>[];
    final nodePhases = <String>[];
    final lookupChecks = <String>[];
    var coreDisposed = 0;
    var fpDisposed = 0;

    for (var s = 0; s < graph.scopes.length; s++) {
      final cs = coreScopes[s];
      final fs = fpScopes[s];
      if (cs == null || fs == null) continue;
      final cPhase = cs.state.phase.name;
      final fPhase = fs.state.phase.name;
      if (cPhase == 'disposed') coreDisposed++;
      if (fPhase == 'disposed') fpDisposed++;
      if (cPhase != fPhase) {
        scopePhases.add('s$s:$cPhase!=$fPhase');
      }

      final cNodes = cs.state.nodeStates;
      final fNodes = fs.state.nodeStates;
      if (cNodes.length != fNodes.length) {
        nodePhases.add('s$s:len ${cNodes.length}!=${fNodes.length}');
      } else {
        for (var i = 0; i < cNodes.length; i++) {
          final cn = cNodes[i];
          final fn = fNodes[i];
          if (cn.phase.name != fn.phase.name) {
            nodePhases.add('s${s}n$i:${cn.phase.name}!=${fn.phase.name}');
          }
          final cMissing = [
            for (final k in cn.missing)
              '$k'.replaceFirst('TypedIdentityKey<', 'DiKey<'),
          ];
          final fMissing = [for (final k in fn.missing) '$k'];
          if (cMissing.join(',') != fMissing.join(',')) {
            nodePhases.add('s${s}n$i:missing($cMissing!=$fMissing)');
          }
        }
      }

      if (cPhase != 'disposing' &&
          cPhase != 'disposed' &&
          fPhase != 'disposing' &&
          fPhase != 'disposed') {
        final keys = {
          for (final sc in graph.scopes)
            for (final n in sc.nodes)
              if (n.hasPlainKey) n.keyName: n,
        };
        for (final node in keys.values) {
          int? cVal;
          List<String> cFailed = const [];
          var cOk = true;
          try {
            cVal = cs.get<int>(key: node.coreKey());
          } on core.UnavailableKeyException catch (e) {
            cOk = false;
            cFailed = [for (final f in e.failedNodeStates) f.label];
          } on Object {
            cOk = false;
          }

          final fRes = fs.get<int>(key: node.fpKey());
          final fOk = fRes.isRight();
          final fVal = fRes.toNullable();
          final fFailed = fRes.match(
            (err) => err is fp.UnavailableKeyFailure
                ? [for (final f in err.failedNodeStates) f.label]
                : <String>[],
            (_) => <String>[],
          );
          if (cOk != fOk || cVal != fVal) {
            lookupChecks.add(
              's$s:${node.keyName}:core($cOk,$cVal)!=fp($fOk,$fVal)',
            );
          } else if (!cOk && cFailed.join(',') != fFailed.join(',')) {
            lookupChecks.add(
              's$s:${node.keyName}:failedNodes($cFailed!=$fFailed)',
            );
          }
        }
      }
    }

    final outcomeMismatches = [
      for (final o in settledOutcomes)
        if (!o.agrees) '${o.label}(core=${o.coreOk},fp=${o.fpOk})',
    ];

    final coreActiveLeases = _coreSide.liveStack.values.fold<int>(
      0,
      (sum, s) => sum + s.length,
    );
    final fpActiveLeases = _fpSide.liveStack.values.fold<int>(
      0,
      (sum, s) => sum + s.length,
    );

    final releaseMismatches = <String>[
      if (_coreSide.violation != null) _coreSide.violation!,
      if (_fpSide.violation != null) _fpSide.violation!,
      if (isTerminal) ...[
        if (coreActiveLeases != 0 || fpActiveLeases != 0)
          'leakedLeases(core=$coreActiveLeases,fp=$fpActiveLeases)',
        if (_coreSide.releaseLog.length != _fpSide.releaseLog.length ||
            _coreSide.releaseLog.toSet().length !=
                _fpSide.releaseLog.toSet().length ||
            !_sameMultiset(_coreSide.releaseLog, _fpSide.releaseLog))
          'releaseLog(core=${_coreSide.releaseLog},fp=${_fpSide.releaseLog})',
      ],
    ];

    return DiffObs(
      scopePhaseMismatch: scopePhases.isEmpty ? null : scopePhases.join('; '),
      nodePhaseMismatch: nodePhases.isEmpty ? null : nodePhases.join('; '),
      lookupMismatch: lookupChecks.isEmpty ? null : lookupChecks.join('; '),
      outcomeMismatch: outcomeMismatches.isEmpty
          ? null
          : outcomeMismatches.join('; '),
      releaseMismatch: releaseMismatches.isEmpty
          ? null
          : releaseMismatches.join('; '),
      coreDisposedCount: coreDisposed,
      fpDisposedCount: fpDisposed,
      coreActiveLeases: coreActiveLeases,
      fpActiveLeases: fpActiveLeases,
    );
  }
}

bool _sameMultiset(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  final counts = <String, int>{};
  for (final x in a) {
    counts[x] = (counts[x] ?? 0) + 1;
  }
  for (final y in b) {
    final c = counts[y];
    if (c == null || c == 0) return false;
    counts[y] = c - 1;
  }
  return true;
}

// ---------------------------------------------------------------------------
// TemporalSpec & TemporalGenerator model
// ---------------------------------------------------------------------------

final class DiffObs {
  const DiffObs({
    required this.scopePhaseMismatch,
    required this.nodePhaseMismatch,
    required this.lookupMismatch,
    required this.outcomeMismatch,
    required this.releaseMismatch,
    required this.coreDisposedCount,
    required this.fpDisposedCount,
    required this.coreActiveLeases,
    required this.fpActiveLeases,
  });

  final String? scopePhaseMismatch;
  final String? nodePhaseMismatch;
  final String? lookupMismatch;
  final String? outcomeMismatch;
  final String? releaseMismatch;
  final int coreDisposedCount;
  final int fpDisposedCount;
  final int coreActiveLeases;
  final int fpActiveLeases;

  @override
  String toString() =>
      'DiffObs(scope=$scopePhaseMismatch, node=$nodePhaseMismatch, '
      'lookup=$lookupMismatch, outcome=$outcomeMismatch, '
      'release=$releaseMismatch, cDisp=$coreDisposedCount, '
      'fDisp=$fpDisposedCount, cLeases=$coreActiveLeases, '
      'fLeases=$fpActiveLeases)';
}

final TemporalSpec<DiffObs, void, String, void, void> _differentialSpec =
    TemporalSpec<DiffObs, void, String, void, void>.all([
      TemporalSpec.invariant(
        'ScopePhasesAgree',
        when: (s) => s.hasState,
        holds: (s) => s.state!.scopePhaseMismatch == null,
      ),
      TemporalSpec.invariant(
        'NodePhasesAgree',
        when: (s) => s.hasState,
        holds: (s) => s.state!.nodePhaseMismatch == null,
      ),
      TemporalSpec.invariant(
        'LookupValuesAgree',
        when: (s) => s.hasState,
        holds: (s) => s.state!.lookupMismatch == null,
      ),
      TemporalSpec.invariant(
        'OperationOutcomesAgree',
        when: (s) => s.hasState,
        holds: (s) => s.state!.outcomeMismatch == null,
      ),
      TemporalSpec.invariant(
        'ReleaseOrderParity',
        when: (s) => s.hasState,
        holds: (s) => s.state!.releaseMismatch == null,
      ),
      TemporalSpec.transition(
        'DisposedMonotonic',
        (prev, next, _) =>
            next.coreDisposedCount >= prev.coreDisposedCount &&
            next.fpDisposedCount >= prev.fpDisposedCount,
      ),
    ], debugLabel: 'FpDiVsFpdartDifferential');

final class _Model {
  _Model(this.graph)
    : exists = [for (var s = 0; s < graph.scopes.length; s++) s == 0],
      ran = List<bool>.filled(graph.scopes.length, false),
      disposed = List<bool>.filled(graph.scopes.length, false);

  final _GraphDesc graph;
  final List<bool> exists;
  final List<bool> ran;
  final List<bool> disposed;
  bool ended = false;

  bool isDisposed(int s) => graph.chain(s).any((a) => disposed[a]);
}

typedef _DiffVm = ({
  _Model model,
  _DiffHarness harness,
  TemporalMonitor<DiffObs, void, String, void, void> monitor,
});

List<PbtAction<_DiffVm>> _diffActions(_GraphDesc graph) {
  final actions = <PbtAction<_DiffVm>>[];

  PbtAction<_DiffVm> simple(
    String name, {
    int weight = 1,
    required bool Function(_Model) guard,
    required void Function(_Model) update,
    required FutureOr<void> Function(_DiffHarness) apply,
  }) => PbtAction<_DiffVm>.guided(
    name: name,
    weight: weight,
    guard: (vm) => !vm.model.ended && guard(vm.model),
    run: (vm, ctx) async {
      ctx.classify(name);
      update(vm.model);
      await apply(vm.harness);
      await vm.harness.pumpQuiescent();
      final obs = vm.harness.observe(isTerminal: false);
      vm.monitor.onStateChange(obs, event: name);
    },
  );

  for (var s = 0; s < graph.scopes.length; s++) {
    final label = graph.scopeName(s);
    if (s > 0) {
      final parent = graph.scopes[s].parent;
      actions
        ..add(
          simple(
            'CreateChild($label)',
            weight: 2,
            guard: (m) =>
                !m.exists[s] && m.exists[parent] && !m.isDisposed(parent),
            update: (m) => m.exists[s] = true,
            apply: (h) => h.createChild(s),
          ),
        )
        ..add(
          simple(
            'RunBeforeParent($label)',
            guard: (m) =>
                m.exists[parent] &&
                !m.ran[parent] &&
                !m.ran[s] &&
                !m.isDisposed(parent),
            update: (m) {
              m.exists[s] = true;
              m.ran[s] = true;
            },
            apply: (h) => h.runBeforeParent(s),
          ),
        );
    }

    actions
      ..add(
        simple(
          'Run($label)',
          weight: 3,
          guard: (m) => m.exists[s] && !m.ran[s] && !m.isDisposed(s),
          update: (m) => m.ran[s] = true,
          apply: (h) => h.runScope(s),
        ),
      )
      ..add(
        simple(
          'DisposeScope($label)',
          guard: (m) => m.exists[s] && !m.isDisposed(s),
          update: (m) => m.disposed[s] = true,
          apply: (h) => h.disposeScope(s),
        ),
      )
      ..add(
        simple(
          'DisposeScopeAgain($label)',
          guard: (m) => m.exists[s] && m.isDisposed(s),
          update: (_) {},
          apply: (h) => h.disposeScope(s),
        ),
      )
      ..add(
        PbtAction.withInput<_DiffVm, int>(
          name: 'DisposeNode($label)',
          input: Gen.integer(min: 0, max: 6),
          guard: (vm) =>
              !vm.model.ended && vm.model.exists[s] && vm.model.ran[s],
          run: (vm, pick, ctx) async {
            ctx.classify('DisposeNode($label)');
            vm.harness.disposeNode(s, pick);
            await vm.harness.pumpQuiescent();
            vm.monitor.onStateChange(
              vm.harness.observe(isTerminal: false),
              event: 'DisposeNode($label)',
            );
          },
        ),
      )
      ..add(
        PbtAction.withInput<_DiffVm, int>(
          name: 'ForceLazy($label)',
          input: Gen.integer(min: 0, max: 4),
          guard: (vm) =>
              !vm.model.ended && vm.model.exists[s] && vm.model.ran[s],
          run: (vm, pick, ctx) async {
            ctx.classify('ForceLazy($label)');
            vm.harness.forceLazy(s, pick);
            await vm.harness.pumpQuiescent();
            vm.monitor.onStateChange(
              vm.harness.observe(isTerminal: false),
              event: 'ForceLazy($label)',
            );
          },
        ),
      );
  }

  actions
    ..add(
      PbtAction.withInput<_DiffVm, (int, bool)>(
        name: 'ResolveGate',
        weight: 2,
        input: Gen.combine2(
          Gen.integer(min: 0, max: 16),
          Gen.frequency<bool>([
            (1, Gen.constant(true)),
            (3, Gen.constant(false)),
          ]),
        ),
        guard: (vm) => !vm.model.ended,
        run: (vm, input, ctx) async {
          ctx.classify('ResolveGate');
          vm.harness.resolveGate(input.$1, input.$2);
          await vm.harness.pumpQuiescent();
          vm.monitor.onStateChange(
            vm.harness.observe(isTerminal: false),
            event: 'ResolveGate',
          );
        },
      ),
    )
    ..add(
      PbtAction<_DiffVm>.guided(
        name: 'Terminal',
        guard: (vm) => !vm.model.ended && vm.model.exists[0],
        run: (vm, ctx) async {
          ctx.classify('Terminal');
          vm.model.ended = true;
          await vm.harness.settleAll();
          vm.monitor.onStateChange(
            vm.harness.observe(isTerminal: true),
            event: 'Terminal',
          );
        },
      ),
    );

  return actions;
}

int _envInt(String name, int fallback) {
  final raw = Platform.environment[name];
  if (raw == null) return fallback;
  return int.tryParse(raw.trim()) ?? fallback;
}

void main() {
  final seed = _envInt('FP_DI_DIFF_SEED', 20261210);
  final graphs = _envInt('FP_DI_DIFF_GRAPHS', 6);
  final cycles = _envInt('FP_DI_DIFF_CYCLES', 20);
  final steps = _envInt('FP_DI_DIFF_STEPS', 30);

  final triggers = <String, int>{
    for (final p in _differentialSpec.properties) p.name: 0,
  };

  tearDownAll(() {
    final vacuous = [
      for (final e in triggers.entries)
        if (e.value == 0) e.key,
    ];
    if (vacuous.isNotEmpty) {
      throw StateError(
        'Differential temporal properties were vacuous: ${vacuous.join(', ')}',
      );
    }
  });

  for (var g = 0; g < graphs; g++) {
    final graph = _buildGraph(seed, g);
    test('differential lockstep seed=$seed graph=$g', () async {
      final generator = TemporalGenerator<_DiffVm>(
        name: 'fp_di_vs_fpdart_differential',
        create: (_, _) {
          final harness = _DiffHarness(graph)..createRoot();
          final monitor = _differentialSpec.createMonitor(name: 'DiffMonitor')
            ..onCreate(initialState: harness.observe(isTerminal: false));
          return (model: _Model(graph), harness: harness, monitor: monitor);
        },
        actions: _diffActions(graph),
        dispose: (vm) async {
          try {
            vm.monitor.onDispose();
          } finally {
            await vm.harness.close();
          }
        },
        interleaving: AsyncInterleavingMode.sequential,
        defaultRuns: cycles,
        defaultMaxSteps: steps,
        drainBeforeCheck: false,
        checkQuiescence: true,
      );

      final result = await runTemporalGenerator<_DiffVm>(
        generator,
        runs: cycles,
        maxSteps: steps,
        seed: graph.propertySeed,
        shrink: true,
        throwOnFailure: false,
      );

      final report = result.report;
      if (report != null) {
        for (final entry in report.coverage.entries) {
          triggers[entry.key] =
              (triggers[entry.key] ?? 0) + entry.value.triggers;
        }
      }

      if (!result.passed) {
        final stepsText = result.failure?.minimalSteps
            .map((s) => s.description)
            .toList();
        fail(
          'Differential parity failed on graph $g:\n'
          '${result.failure ?? result.vacuityFailure}\n'
          'steps=$stepsText',
        );
      }
    });
  }
}
