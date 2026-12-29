import 'dart:async';
import 'dart:math';

import 'package:fp_di/fp_di.dart';
import 'package:fp_di/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

const _authKey = TypedIdentityKey<String>.named('auth');
const _repoKey = TypedIdentityKey<String>.named('repo');
const _overrideKey = TypedIdentityKey<String>.named('override');
const _leftKey = TypedIdentityKey<String>.named('leftOnly');
const _branchKey = TypedIdentityKey<String>.named('branch');
const _childDepKey = TypedIdentityKey<String>.named('childDep');

final class _HostSpec implements DiTemporalSpecifiable {
  const _HostSpec(this.temporalSpec);

  @override
  final DiTemporalSpec? temporalSpec;
}

final class _ChildEntry {
  _ChildEntry(this.scope);

  final TemporalScope scope;
  final List<DisposeHold> holds = <DisposeHold>[];
  bool initStarted = false;
  bool disposedRequested = false;
  bool disposeFinished = false;
  Future<void>? pendingDispose;
}

final class _DiPbtHarness {
  _DiPbtHarness({
    required this.root,
    required this.fuzz,
    required this.failChildActivation,
  });

  final TemporalScope root;
  final AsyncFuzzController fuzz;
  final bool failChildActivation;

  final List<DisposeHold> rootHolds = <DisposeHold>[];
  final List<DisposeHold> closedRootHolds = <DisposeHold>[];
  final List<_ChildEntry> children = <_ChildEntry>[];

  bool initStarted = false;
  bool initSettled = false;
  bool disposeRequested = false;
  bool disposeFinished = false;
  bool authNodeDisposed = false;
  bool overrideNodeDisposed = false;
  bool parkedDispose = false;
  Future<void>? pendingRootInit;
  Future<void>? pendingRootDispose;
}

DiTemporalSpec _buildRootOracle() => DiTemporalSpecs.all([
  DiTemporalSpecs.lifecycle(disposalWithinSteps: 48),
  DiTemporalSpecs.nodeActiveRequiresKey(_repoKey, _authKey),
  DiTemporalSpecs.nodeActiveRequiresKey(_leftKey, _overrideKey),
], debugLabel: 'pbtRootOracle');

DiTemporalSpec _buildChildOracle() =>
    DiTemporalSpecs.lifecycle(disposalWithinSteps: 48);

void _rethrowIfTemporalViolation(Object error, StackTrace stack) {
  if (error is TemporalViolation) {
    Error.throwWithStackTrace(error, stack);
  }
}

_DiPbtHarness _createHarness(Random rng, AsyncFuzzController fuzz) {
  final failChildActivation = rng.nextInt(3) == 0;
  final failAuthDispose = rng.nextInt(5) == 0;
  final oracle = _buildRootOracle();

  final rawRoot = Scope(
    module: Module(
      components: [
        Component<String>(
          key: _authKey,
          dependency: Dependency.cancellation().map<String>(
            (token) async => fuzz.schedule<String>('auth.create', () {
              if (token.isCancelled) {
                throw StateError('cancelled-before-read');
              }
              return 'auth-async';
            }, onError: () => StateError('injected-auth-failure')),
            dispose: (_) {
              if (failAuthDispose) {
                throw StateError('injected-auth-dispose-failure');
              }
            },
          ),
        ),
        Component<String>(
          key: _repoKey,
          dependency: Dependency.require<String>(
            key: _authKey,
          ).map((auth) => 'repo:$auth', dispose: (_) {}),
        ),
        Component<String>(
          key: _overrideKey,
          dependency: Dependency<String>(
            create: () => 'override-on',
            dispose: (_) {},
          ),
        ),
        Component<String>(
          key: _leftKey,
          dependency: Dependency.require<String>(
            key: _overrideKey,
          ).map((v) => 'left:$v', dispose: (_) {}),
        ),
        Component<String>(
          key: _branchKey,
          dependency: Dependency.maybe<String>(key: _overrideKey)
              .map<DiChoice<String, String>>(
                (v) => v != null ? DiLeft(v) : const DiRight('fallback-right'),
              )
              .branch<String>(
                onLeft: Dependency.require<String>(key: _authKey).map(
                  (auth) =>
                      (String ov) => 'branch-left:$auth:$ov',
                ),
                onRight: Dependency<FutureOr<String> Function(String)>(
                  create: () =>
                      (String r) => 'branch-right:$r',
                ),
                dispose: (_) {},
              ),
        ),
      ],
    ),
  );

  final entrypoint = rng.nextInt(3);
  final TemporalScope root = switch (entrypoint) {
    0 => TemporalScope(
      rawRoot,
      spec: oracle,
      name: 'pbtRoot',
      childSpec: (_) => _buildChildOracle(),
    ),
    1 => TemporalScope.attachHost(
      _HostSpec(oracle),
      rawRoot,
      name: 'pbtHostRoot',
      childSpec: (_) => _buildChildOracle(),
    )!,
    _ =>
      TemporalScope.wrap(
            rawRoot,
            spec: () => oracle,
            name: 'pbtWrappedRoot',
            childSpec: (_) => _buildChildOracle(),
          )
          as TemporalScope,
  };

  return _DiPbtHarness(
    root: root,
    fuzz: fuzz,
    failChildActivation: failChildActivation,
  );
}

void _startRootInit(_DiPbtHarness h) {
  h.initStarted = true;
  h.pendingRootInit = h.root
      .initialize()
      .then<void>((_) {
        h.initSettled = true;
      })
      .catchError((Object error, StackTrace stack) {
        h.initSettled = true;
        _rethrowIfTemporalViolation(error, stack);
      });
}

Future<void> _startRootDispose(_DiPbtHarness h, {required bool ignoreHolds}) {
  h.disposeRequested = true;
  if (!ignoreHolds && h.rootHolds.isNotEmpty) {
    h.parkedDispose = true;
  }
  final fut = h.root
      .dispose(ignoreHolds: ignoreHolds)
      .then<void>((_) {
        h.disposeFinished = true;
      })
      .catchError((Object error, StackTrace stack) {
        h.disposeFinished = true;
        _rethrowIfTemporalViolation(error, stack);
      });
  h.pendingRootDispose = fut;
  return fut;
}

Future<void> _teardownHarness(_DiPbtHarness h) async {
  for (final child in h.children) {
    for (final hold in child.holds) {
      hold.close();
    }
    child.holds.clear();
  }
  for (final hold in h.rootHolds) {
    hold.close();
  }
  h.rootHolds.clear();

  for (final child in h.children) {
    if (!child.disposeFinished) {
      try {
        await (child.pendingDispose ?? child.scope.dispose(ignoreHolds: true));
      } on Object catch (error, stack) {
        _rethrowIfTemporalViolation(error, stack);
      }
      child.disposeFinished = true;
    }
  }

  if (!h.disposeFinished) {
    try {
      await (h.pendingRootDispose ?? h.root.dispose(ignoreHolds: true));
    } on Object catch (error, stack) {
      _rethrowIfTemporalViolation(error, stack);
    }
    h.disposeFinished = true;
  }

  if (h.pendingRootInit != null && !h.initSettled) {
    try {
      await h.pendingRootInit;
    } on Object catch (error, stack) {
      _rethrowIfTemporalViolation(error, stack);
    }
  }
}

TemporalGenerator<_DiPbtHarness> _buildDeepDiGenerator() =>
    TemporalGenerator<_DiPbtHarness>(
      name: 'hardened_temporal_scope_pbt',
      create: _createHarness,
      actions: [
        PbtAction<_DiPbtHarness>.guided(
          name: 'initRoot',
          weight: 4,
          guard: (h) => !h.initStarted && !h.disposeRequested,
          run: (h, ctx) {
            ctx.classify('init_root');
            _startRootInit(h);
          },
        ),
        PbtAction<_DiPbtHarness>.guided(
          name: 'openRootHold',
          weight: 3,
          guard: (h) => !h.root.isDisposed && h.rootHolds.length < 3,
          run: (h, ctx) {
            final idx = h.rootHolds.length + 1;
            ctx.tag('rootHold.depth', '$idx');
            ctx.classify('open_root_hold');
            h.rootHolds.add(h.root.disposeHold(debugLabel: 'hold-$idx'));
          },
        ),
        PbtAction<_DiPbtHarness>.guided(
          name: 'closeRootHold',
          weight: 4,
          guard: (h) => h.rootHolds.isNotEmpty || h.closedRootHolds.isNotEmpty,
          run: (h, ctx) {
            if (h.rootHolds.isNotEmpty &&
                (h.closedRootHolds.isEmpty || ctx.rng.nextInt(4) != 0)) {
              final hold = h.rootHolds.removeLast();
              hold.close();
              h.closedRootHolds.add(hold);
              ctx.classify('close_root_hold');
            } else {
              h.closedRootHolds.last.close();
              ctx.classify('double_close_root_hold');
            }
          },
        ),
        PbtAction<_DiPbtHarness>.guided(
          name: 'parkDisposeRoot',
          weight: 2,
          guard: (h) =>
              !h.disposeFinished && !h.parkedDispose && h.rootHolds.isNotEmpty,
          run: (h, ctx) {
            ctx.classify('park_dispose_root');
            _startRootDispose(h, ignoreHolds: false);
            unawaited(
              ctx.fuzz.schedule<void>('releaseParkedHolds', () {
                for (final hold in h.rootHolds) {
                  hold.close();
                  h.closedRootHolds.add(hold);
                }
                h.rootHolds.clear();
                for (final child in h.children) {
                  for (final hold in child.holds) {
                    hold.close();
                  }
                  child.holds.clear();
                }
              }),
            );
          },
        ),
        PbtAction<_DiPbtHarness>.guided(
          name: 'disposeRootIgnoreHolds',
          weight: 2,
          guard: (h) => !h.disposeFinished,
          run: (h, ctx) {
            if (h.parkedDispose) ctx.classify('race_ignore_holds_after_park');
            if (h.initStarted && !h.initSettled) {
              ctx.classify('dispose_during_init');
            }
            ctx.classify('dispose_root_ignore_holds');
            final fut = _startRootDispose(h, ignoreHolds: true);
            if (!h.initStarted || h.initSettled) return fut;
          },
        ),
        PbtAction<_DiPbtHarness>.guided(
          name: 'disposeRootNormal',
          weight: 2,
          guard: (h) =>
              !h.disposeRequested &&
              h.rootHolds.isEmpty &&
              h.children.every((c) => c.holds.isEmpty),
          run: (h, ctx) {
            if (h.initStarted && !h.initSettled) {
              ctx.classify('dispose_during_init');
            }
            ctx.classify('dispose_root_normal');
            final fut = _startRootDispose(h, ignoreHolds: false);
            if (!h.initStarted || h.initSettled) return fut;
          },
        ),
        PbtAction<_DiPbtHarness>.guided(
          name: 'createChild',
          weight: 3,
          guard: (h) => !h.root.isDisposed && h.children.length < 2,
          run: (h, ctx) {
            ctx.classify('create_child');
            final shouldFail = h.failChildActivation;
            final childScope = h.root.child(
              module: Module(
                components: [
                  Component<String>(
                    key: _childDepKey,
                    dependency: Dependency.require<String>(key: _authKey).map((
                      auth,
                    ) {
                      if (shouldFail) {
                        throw StateError('child-activation-boom');
                      }
                      return 'child:$auth';
                    }, dispose: (_) {}),
                  ),
                ],
              ),
            );
            h.children.add(_ChildEntry(childScope as TemporalScope));
          },
        ),
        PbtAction<_DiPbtHarness>.guided(
          name: 'initChild',
          weight: 3,
          guard: (h) =>
              !h.root.isDisposed &&
              h.children.any((c) => !c.initStarted && !c.scope.isDisposed),
          run: (h, ctx) {
            final child = h.children.firstWhere(
              (c) => !c.initStarted && !c.scope.isDisposed,
            );
            child.initStarted = true;
            ctx.classify('init_child');
            unawaited(
              child.scope.initialize().then<void>(
                (_) {},
                onError: _rethrowIfTemporalViolation,
              ),
            );
          },
        ),
        PbtAction<_DiPbtHarness>.guided(
          name: 'openChildHold',
          weight: 2,
          guard: (h) =>
              !h.root.isDisposed &&
              h.children.any((c) => !c.scope.isDisposed && c.holds.length < 2),
          run: (h, ctx) {
            final child = h.children.firstWhere(
              (c) => !c.scope.isDisposed && c.holds.length < 2,
            );
            child.holds.add(child.scope.disposeHold(debugLabel: 'child-hold'));
            ctx.classify('open_child_hold');
          },
        ),
        PbtAction<_DiPbtHarness>.guided(
          name: 'closeChildHold',
          weight: 3,
          guard: (h) => h.children.any((c) => c.holds.isNotEmpty),
          run: (h, ctx) {
            final child = h.children.firstWhere((c) => c.holds.isNotEmpty);
            child.holds.removeLast().close();
            ctx.classify('close_child_hold');
          },
        ),
        PbtAction<_DiPbtHarness>.guided(
          name: 'disposeChild',
          weight: 2,
          guard: (h) =>
              !h.root.isDisposed &&
              h.children.any((c) => !c.scope.isDisposed && c.holds.isEmpty),
          run: (h, ctx) {
            final child = h.children.firstWhere(
              (c) => !c.scope.isDisposed && c.holds.isEmpty,
            );
            child.disposedRequested = true;
            final ignore = ctx.rng.nextBool();
            ctx.classify(ignore ? 'dispose_child_ignore' : 'dispose_child');
            final fut = child.scope
                .dispose(ignoreHolds: ignore)
                .then<void>((_) => child.disposeFinished = true)
                .catchError((Object error, StackTrace stack) {
                  child.disposeFinished = true;
                  _rethrowIfTemporalViolation(error, stack);
                });
            child.pendingDispose = fut;
            if (!h.initStarted || h.initSettled) return fut;
          },
        ),
        PbtAction<_DiPbtHarness>.guided(
          name: 'disposeOverrideNode',
          weight: 2,
          guard: (h) =>
              h.root.isInitialized &&
              !h.root.isDisposed &&
              !h.overrideNodeDisposed,
          run: (h, ctx) {
            h.overrideNodeDisposed = true;
            ctx.classify('dispose_override');
            unawaited(
              h.root
                  .node<String>(key: _overrideKey)
                  .dispose()
                  .catchError(_rethrowIfTemporalViolation),
            );
          },
        ),
        PbtAction<_DiPbtHarness>.guided(
          name: 'disposeAuthNode',
          weight: 2,
          guard: (h) =>
              h.root.isInitialized && !h.root.isDisposed && !h.authNodeDisposed,
          run: (h, ctx) {
            h.authNodeDisposed = true;
            ctx.classify('dispose_auth');
            unawaited(
              h.root
                  .node<String>(key: _authKey)
                  .dispose()
                  .catchError(_rethrowIfTemporalViolation),
            );
          },
        ),
        PbtAction<_DiPbtHarness>.guided(
          name: 'postDisposeCalls',
          weight: 2,
          guard: (h) => h.disposeFinished,
          run: (h, ctx) {
            ctx.classify('post_dispose_calls');
            try {
              h.root.disposeHold(debugLabel: 'after-dispose').close();
            } on DisposedScopeError {
              // Expected on disposed scope.
            }
            try {
              h.root.child();
            } on DisposedScopeError {
              // Expected on disposed scope.
            }
            unawaited(h.root.dispose().catchError(_rethrowIfTemporalViolation));
          },
        ),
      ],
      dispose: _teardownHarness,
      interleaving: AsyncInterleavingMode.mixed,
      asyncErrorProbability: 0.25,
      checkQuiescence: true,
      defaultRuns: 50,
      defaultMaxSteps: 18,
    );

void main() {
  group('temporal-hunt regression contracts', () {
    test('nodeActiveRequiresKey treats deactivating publisher as alive until '
        'dependent release completes', () async {
      final phasesDuringDependentDispose = <NodePhase>[];
      late final Scope scope;
      final raw = Scope(
        module: Module(
          components: [
            Component<String>(
              key: _authKey,
              dependency: Dependency<String>(
                create: () => 'auth',
                dispose: (_) async {
                  await Future<void>.delayed(Duration.zero);
                },
              ),
            ),
            Component<String>(
              key: _repoKey,
              dependency: Dependency.require<String>(key: _authKey).map(
                (auth) => 'repo:$auth',
                dispose: (_) {
                  phasesDuringDependentDispose.add(
                    scope.node<String>(key: _authKey).state.phase,
                  );
                },
              ),
            ),
          ],
        ),
      );

      final spec = DiTemporalSpecs.all([
        DiTemporalSpecs.lifecycle(disposalWithinSteps: 16),
        DiTemporalSpecs.nodeActiveRequiresKey(_repoKey, _authKey),
      ]);

      final violations = await TemporalTestZone.capture(() async {
        scope = TemporalScope(raw, spec: spec);
        await scope.initialize();
        await scope.node<String>(key: _authKey).dispose();
        await scope.dispose();
      });

      expect(violations, isEmpty);
      expect(phasesDuringDependentDispose, [NodePhase.deactivating]);

      // Negative control: active dependent with waiting/disposed publisher
      // still violates nodeActiveRequiresKey.
      final brokenMonitor = DiTemporalSpecs.nodeActiveRequiresKey(
        _repoKey,
        _authKey,
      ).createMonitor(name: 'brokenPublisherOrder');
      try {
        expect(
          () => brokenMonitor.onCreate(
            initialState: ScopeState(
              phase: ScopePhase.initialized,
              nodeStates: [
                NodeState(
                  id: 1,
                  label: 'auth',
                  key: _authKey,
                  phase: NodePhase.disposed,
                  commits: 1,
                ),
                NodeState(
                  id: 2,
                  label: 'repo',
                  key: _repoKey,
                  phase: NodePhase.active,
                  commits: 1,
                ),
              ],
            ),
          ),
          throwsA(isA<TemporalViolation>()),
        );
      } finally {
        brokenMonitor.disposeMonitor();
      }
    });

    test(
      'child TemporalScope holds ignored by parent dispose(ignoreHolds: true) '
      'satisfy holdsCloseBeforeDisposed via IgnoredHoldsException',
      () async {
        // Case A: wrapped TemporalScope parent + childSpec child.
        late final TemporalScope observedChild;
        final wrappedViolations = await TemporalTestZone.capture(() async {
          final parent = TemporalScope(
            Scope(),
            spec: DiTemporalSpecs.lifecycle(disposalWithinSteps: 16),
            childSpec: (_) =>
                DiTemporalSpecs.lifecycle(disposalWithinSteps: 16),
          );
          observedChild = parent.child() as TemporalScope;
          observedChild.disposeHold(debugLabel: 'child-hold');
          await parent.dispose(ignoreHolds: true);
        });
        expect(wrappedViolations, isEmpty);
        expect(
          observedChild.monitor.trace.any(
            (s) => s.notification is IgnoredHoldsException,
          ),
          isTrue,
        );
        expect(
          observedChild.monitor.trace.any((s) => s.event is ScopeDisposed),
          isTrue,
        );

        // Case B: raw Scope parent + directly wrapped child TemporalScope.
        final rawParentViolations = await TemporalTestZone.capture(() async {
          final rawParent = Scope();
          final child = TemporalScope(
            rawParent.child(),
            spec: DiTemporalSpecs.lifecycle(disposalWithinSteps: 16),
          );
          child.disposeHold(debugLabel: 'raw-parent-child-hold');
          await rawParent.dispose(ignoreHolds: true);
        });
        expect(rawParentViolations, isEmpty);

        // Negative control: disposing with an unclosed hold and ignoreHolds:
        // false still violates holdsCloseBeforeDisposed.
        final monitor = DiTemporalSpecs.lifecycle().createMonitor(
          name: 'holdLeak',
        );
        try {
          monitor
            ..onCreate(initialState: ScopeState(phase: ScopePhase.declared))
            ..onEvent(const ScopeHoldOpened('leaked', 1))
            ..onEvent(const ScopeDisposalRequested(false));
          expect(
            () => monitor.onStateChange(
              ScopeState(phase: ScopePhase.disposed),
              event: const ScopeDisposed(),
            ),
            throwsA(
              isA<TemporalViolation>().having(
                (v) => v.propertyName,
                'propertyName',
                'holdsCloseBeforeDisposed',
              ),
            ),
          );
        } finally {
          monitor.disposeMonitor();
        }
      },
    );

    test(
      'synchronous TemporalViolation on ScopeDisposalRequested does not leak '
      '_inExplicitDispose across subsequent indirect disposal',
      () async {
        late final TemporalScope child;
        final managed = await TemporalTestZone.runManaged<void>(() async {
          final rawParent = Scope();
          child = TemporalScope(
            rawParent.child(),
            spec: DiTemporalSpecs.never(
              'noExplicitDispose',
              (s) => s.event is ScopeDisposalRequested,
            ),
          );

          await expectLater(child.dispose(), throwsA(isA<TemporalViolation>()));

          // Because _inExplicitDispose stayed false when onEvent threw,
          // indirect disposal via rawParent still finalizes child's observer.
          await rawParent.dispose();
        }, throwOnViolation: true);

        expect(
          managed.session.violations.map((v) => v.propertyName),
          contains('noExplicitDispose'),
        );
        expect(
          child.monitor.trace.any((s) => s.event is ScopeDisposed),
          isTrue,
        );
      },
    );
  });

  group('hardened stateful PBT (TemporalScope & DiTemporalSpecs)', () {
    test(
      'runs 50 mixed-interleaving scenarios across all entrypoints with zero '
      'vacuous properties',
      () async {
        final generator = _buildDeepDiGenerator();
        final result = await runTemporalGenerator(
          generator,
          seed: 20261214,
          runs: 50,
          maxSteps: 18,
          throwOnFailure: false,
        );

        expect(
          result.passed,
          isTrue,
          reason: result.counterexample?.toString(),
        );
        expect(result.report, isNotNull);
        expect(result.report!.vacuousProperties, isEmpty);
      },
    );
  });
}
