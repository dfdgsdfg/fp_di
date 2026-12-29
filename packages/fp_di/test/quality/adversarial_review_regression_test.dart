import 'dart:async';

import 'package:fp_di/contract.dart' as contracts;
import 'package:fp_di/fp_di.dart';
import 'package:fp_di/testing.dart';
import 'package:fp_di/tooling.dart';
import 'package:temporal_prop/temporal_prop.dart' show DisposalLeakTracker;
import 'package:test/test.dart';

import '../support/devtools_fixture.dart';

final _kA = TypedIdentityKey<String>.named('a');
final _kB = TypedIdentityKey<String>.named('b');
final _kC = TypedIdentityKey<String>.named('c');
final _kOpt = TypedIdentityKey<String>.named('opt');
final _kFlag = TypedIdentityKey<bool>.named('flag');
final _kSet = DiSetKey<String>(name: 'set');
final _kMap = DiMapKey<String>(name: 'map');

final class _ThrowingCancelController implements contracts.CancelController {
  _ThrowingCancelController({
    this.throwInCancel = false,
    this.throwInDispose = false,
    contracts.CancelToken? parent,
  }) : _inner = CancelSource(parent: parent);

  final CancelSource _inner;
  final bool throwInCancel;
  final bool throwInDispose;

  @override
  contracts.CancelToken get token => _inner.token;

  @override
  bool get isCancelled => _inner.isCancelled;

  @override
  contracts.CancelReason? get reason => _inner.reason;

  @override
  Future<contracts.CancelReason> get whenCancelled => _inner.whenCancelled;

  @override
  contracts.CancelListener addListener(contracts.CancelListener onCancel) =>
      _inner.addListener(onCancel);

  @override
  void cancel([contracts.CancelReason? reason]) {
    _inner.cancel(reason);
    if (throwInCancel) throw StateError('cancel controller failed');
  }

  @override
  void dispose() {
    _inner.dispose();
    if (throwInDispose) throw StateError('dispose controller failed');
  }
}

void main() {
  test(
    'U-01: root.dispose() completes when errors subscriber is paused',
    () async {
      final root = await Scope(
        module: Module(
          components: [Component.value(value: 'ok', key: _kA)],
        ),
      ).initialize();
      final sub = root.errors.listen((_) {})..pause();
      await root.dispose().timeout(const Duration(seconds: 2));
      expect(root.state.phase, ScopePhase.disposed);
      await sub.cancel();

      // `await for` over `errors` also completes root.dispose() in loop.
      final seen = <DiException>[];
      final autoRoot = Scope(
        module: Module(
          components: [Component.value(value: 'x', key: _kA)],
        ),
      );
      final autoChild = autoRoot.child(
        module: Module(
          components: [
            Component<String>(
              key: _kB,
              dependency: Dependency.require<String>(
                key: _kA,
              ).map((_) => throw StateError('trigger error')),
            ),
          ],
        ),
      );
      await autoChild.initialize();
      unawaited(autoRoot.initialize());
      await for (final err in autoRoot.errors.timeout(
        const Duration(seconds: 2),
      )) {
        seen.add(err);
        await autoRoot.dispose().timeout(const Duration(seconds: 2));
        break;
      }
      expect(seen, hasLength(1));
      expect(autoRoot.isDisposed, isTrue);
    },
  );

  group('U-02: synchronous token listener calling dispose() joins cleanly', () {
    test('no hold with throwing dispose shares DisposeException', () async {
      final parent = await Scope(
        module: Module(
          components: [
            Component<String>.effect(
              dependency: Dependency<String>(
                create: () => 'ok',
                dispose: (_) => throw StateError('eff boom'),
              ),
            ),
          ],
        ),
      ).initialize();
      late Future<void> inner;
      final started = Completer<void>();
      final child = parent.child(
        module: Module(
          components: [
            Component<String>(
              key: _kB,
              dependency: Dependency.cancellation().map((token) async {
                token.addListener(() {
                  inner = parent.dispose();
                });
                started.complete();
                await token.whenCancelled;
                return 'b';
              }),
            ),
          ],
        ),
      );
      unawaited(child.initialize().catchError((Object _) => child));
      await started.future;
      final outer = parent.dispose();
      await expectLater(outer, throwsA(isA<DisposeException>()));
      await expectLater(inner, throwsA(isA<DisposeException>()));
    });

    test('open hold joins outer without orphaned slow timer', () async {
      final slowReports = <SlowMutation>[];
      late Scope parent;
      parent = await Scope(
        onSlowMutation: slowReports.add,
        slowMutationThreshold: const Duration(milliseconds: 20),
        module: Module(
          components: [
            Component<String>.effect(
              dependency: Dependency<String>(
                create: () => 'ok',
                dispose: (_) => throw StateError('held dispose boom'),
              ),
            ),
          ],
        ),
      ).initialize();
      late Future<void> inner;
      final started = Completer<void>();
      final child = parent.child(
        module: Module(
          components: [
            Component<String>(
              key: _kA,
              dependency: Dependency.cancellation().map((token) async {
                token.addListener(() {
                  inner = parent.dispose();
                });
                started.complete();
                await token.whenCancelled;
                return 'a';
              }),
            ),
          ],
        ),
      );
      unawaited(child.initialize().catchError((Object _) => child));
      await started.future;
      final hold = parent.disposeHold(debugLabel: 'h');
      final outer = parent.dispose();
      hold.close();
      await expectLater(outer, throwsA(isA<DisposeException>()));
      await expectLater(inner, throwsA(isA<DisposeException>()));
      slowReports.clear();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(slowReports, isEmpty);
    });

    test('node.dispose() listener shares DisposeException', () async {
      final scope = await Scope(
        module: Module(
          components: [
            Component<String>(
              key: _kA,
              dependency: Dependency<String>(
                create: () => 'a',
                dispose: (_) => throw StateError('node dispose boom'),
              ),
            ),
          ],
        ),
      ).initialize();
      late Future<void> inner;
      final started = Completer<void>();
      final child = scope.child(
        module: Module(
          components: [
            Component<String>(
              key: _kB,
              dependency:
                  (
                    Dependency.require<String>(key: _kA),
                    Dependency.cancellation(),
                  ).zip.map((pair) async {
                    final token = pair.$2;
                    token.addListener(() {
                      inner = scope.findNode<String>(key: _kA)!.dispose();
                    });
                    started.complete();
                    await token.whenCancelled;
                    return 'b';
                  }),
            ),
          ],
        ),
      );
      unawaited(child.initialize().catchError((Object _) => child));
      await started.future;
      final outer = scope.findNode<String>(key: _kA)!.dispose();
      await expectLater(outer, throwsA(isA<DisposeException>()));
      await expectLater(inner, throwsA(isA<DisposeException>()));
      await scope.dispose();
    });
  });

  group('U-03: custom CancelController errors stay isolated', () {
    test('throwing cancel() and dispose() still release all nodes', () async {
      for (final mode in ['cancel', 'dispose']) {
        final released = <String>[];
        final zoneErrors = <Object>[];
        late Scope scope;
        await runZonedGuarded(() async {
          scope = await Scope(
            cancelControllerFactory: ({parent}) => _ThrowingCancelController(
              parent: parent,
              throwInCancel: mode == 'cancel',
              throwInDispose: mode == 'dispose',
            ),
            module: Module(
              components: [
                Component<String>(
                  key: _kA,
                  dependency: Dependency<String>(
                    create: () => 'a',
                    dispose: (_) => released.add('a'),
                  ),
                ),
                Component<String>(
                  key: _kB,
                  dependency: (
                    Dependency.require<String>(key: _kA),
                    Dependency.cancellation(),
                  ).zip.map((_) => 'b', dispose: (_) => released.add('b')),
                ),
                Component<String>(
                  key: _kC,
                  dependency: Dependency.require<String>(
                    key: _kB,
                  ).map((_) => 'c', dispose: (_) => released.add('c')),
                ),
              ],
            ),
          ).initialize();
          await scope.dispose();
          await scope.dispose();
        }, (error, _) => zoneErrors.add(error));

        expect(scope.state.phase, ScopePhase.disposed);
        expect(released, ['c', 'b', 'a']);
        expect(zoneErrors, [isA<StateError>()]);
      }
    });

    test('external cancel of custom controller signals cancellation', () async {
      late _ThrowingCancelController exposed;
      final gate = Completer<void>();
      final scope = Scope(
        cancelControllerFactory: ({parent}) {
          exposed = _ThrowingCancelController(parent: parent);
          return exposed;
        },
        module: Module(
          components: [
            Component<String>(
              key: _kA,
              dependency: Dependency.cancellation().map((_) async {
                await gate.future;
                return 'a';
              }),
            ),
          ],
        ),
      );
      final initFuture = scope.initialize();
      await Future<void>.delayed(Duration.zero);
      exposed.cancel();
      gate.complete();
      await expectLater(
        initFuture,
        throwsA(isA<ActivationCanceledException>()),
      );
      await scope.dispose();
    });
  });

  test(
    'U-04: child dispose(ignoreHolds: true) respects ancestor sibling holds',
    () async {
      final released = <String>[];
      final root = await Scope(
        module: Module(
          components: [
            Component<String>(
              key: _kA,
              dependency: Dependency<String>(
                create: () => 'root',
                dispose: (_) => released.add('root'),
              ),
            ),
          ],
        ),
      ).initialize();
      final childA = await root
          .child(
            module: Module(
              components: [
                Component<String>(
                  key: _kB,
                  dependency: Dependency<String>(
                    create: () => 'a',
                    dispose: (_) => released.add('childA'),
                  ),
                ),
              ],
            ),
          )
          .initialize();
      final childB = await root
          .child(
            module: Module(
              components: [
                Component<String>(
                  key: _kC,
                  dependency: Dependency<String>(
                    create: () => 'b',
                    dispose: (_) => released.add('childB'),
                  ),
                ),
              ],
            ),
          )
          .initialize();

      final errors = <DiException>[];
      final sub = root.errors.listen(errors.add);
      final holdA = childA.disposeHold(debugLabel: 'holdA');
      final holdB = childB.disposeHold(debugLabel: 'holdB');

      var rootDone = false;
      final rootDispose = root.dispose().whenComplete(() => rootDone = true);
      await Future<void>.delayed(Duration.zero);
      expect(rootDone, isFalse);

      // Ignoring holds on childA disposes ONLY childA; root waits on B.
      await childA.dispose(ignoreHolds: true);
      expect(childA.state.phase, ScopePhase.disposed);
      expect(childA.openHolds, isEmpty);
      expect(root.state.phase, ScopePhase.disposeRequested);
      expect(childB.state.phase, ScopePhase.disposeRequested);
      expect(childB.get<String>(key: _kC), 'b');
      expect(released, ['childA']);
      expect(rootDone, isFalse);

      await Future<void>.delayed(Duration.zero);
      expect(
        errors.whereType<IgnoredHoldsException>().single.holds.map(
          (h) => h.debugLabel,
        ),
        ['holdA'],
      );
      holdA.close();

      holdB.close();
      await rootDispose;
      expect(root.state.phase, ScopePhase.disposed);
      expect(released, ['childA', 'childB', 'root']);
      await sub.cancel();
    },
  );

  test(
    'U-04b: child dispose(ignoreHolds: true) wakes ancestor on sole hold',
    () async {
      final root = await Scope().initialize();
      final child = await root.child().initialize();
      child.disposeHold(debugLabel: 'only');
      final rootDispose = root.dispose();
      await child.dispose(ignoreHolds: true);
      await rootDispose.timeout(const Duration(seconds: 2));
      expect(root.state.phase, ScopePhase.disposed);
    },
  );

  test(
    'U-05: co-parked child and parent share child DisposeException',
    () async {
      final root = await Scope(
        module: Module(
          components: [Component.value(value: 'r', key: _kA)],
        ),
      ).initialize();
      final child = await root
          .child(
            module: Module(
              components: [
                Component<String>(
                  key: _kB,
                  dependency: Dependency<String>(
                    create: () => 'c',
                    dispose: (_) => throw StateError('child release failed'),
                  ),
                ),
              ],
            ),
          )
          .initialize();

      final hold = child.disposeHold(debugLabel: 'co-parked');
      final childDispose = child.dispose();
      final rootDispose = root.dispose();
      hold.close();

      await expectLater(childDispose, throwsA(isA<DisposeException>()));
      await expectLater(rootDispose, throwsA(isA<DisposeException>()));
    },
  );

  group('U-06: Lazy cancellation during async teardown and deactivation', () {
    test(
      'cooperative Lazy.force() throws DisposedLazyException during teardown',
      () async {
        final depGate = Completer<void>();
        final createGate = Completer<void>();
        final ownerKey = TypedIdentityKey<Lazy<String>>.named('ownerLazy');
        final scope = await Scope(
          module: Module(
            components: [
              Component<Lazy<String>>(
                key: ownerKey,
                dependency: Dependency.cancellation().map((token) async {
                  await Future.any([createGate.future, token.whenCancelled]);
                  return token.isCancelled ? 'aborted' : 'ok';
                }).lazy(),
              ),
              Component<String>.effect(
                dependency: Dependency.require<Lazy<String>>(
                  key: ownerKey,
                ).map((_) => 'dep', dispose: (_) => depGate.future),
              ),
            ],
          ),
        ).initialize();

        final lazy = scope.get<Lazy<String>>(key: ownerKey);
        final forcedExpectation = expectLater(
          lazy.force(),
          throwsA(isA<DisposedLazyException>()),
        );
        await Future<void>.delayed(Duration.zero);

        final nodeDispose = scope.findNode(key: ownerKey)!.dispose();
        await forcedExpectation;
        expect(lazy.isCreated, isFalse);

        depGate.complete();
        await nodeDispose;
        createGate.complete();
        await scope.dispose();
      },
    );

    test(
      'fresh Lazy.force() throws DisposedLazyException while deactivating',
      () async {
        final depGate = Completer<void>();
        final lazyKey = TypedIdentityKey<Lazy<String>>.named('ownerLazy2');
        final forceExpectation = Completer<Future<void>>();
        final root = await Scope(
          module: Module(
            components: [Component.value(value: 'v1', key: _kOpt)],
          ),
        ).initialize();
        final child = await root
            .child(
              module: Module(
                components: [
                  Component<Lazy<String>>(
                    key: lazyKey,
                    dependency: Dependency.require<String>(
                      key: _kOpt,
                    ).map((_) => 'inner').lazy(),
                  ),
                  Component<Lazy<String>>.effect(
                    dependency: Dependency.require<Lazy<String>>(key: lazyKey)
                        .map(
                          (lazy) => lazy,
                          dispose: (lazy) async {
                            forceExpectation.complete(
                              expectLater(
                                lazy.force(),
                                throwsA(isA<DisposedLazyException>()),
                              ),
                            );
                            await depGate.future;
                          },
                        ),
                  ),
                ],
              ),
            )
            .initialize();

        // Disposing _kOpt triggers temporary deactivation of the lazy owner.
        final disposeOpt = root.findNode(key: _kOpt)!.dispose();
        await (await forceExpectation.future);
        depGate.complete();
        await disposeOpt;
        await child.dispose();
        await root.dispose();
      },
    );
  });

  group('U-07: TemporalScope error routing, reentrancy, and holds', () {
    test(
      'ReentrantMutationError keeps monitor live without false ScopeDisposed',
      () async {
        final violations = <TemporalViolation>[];
        late TemporalScope ts;
        final scope = Scope(
          module: Module(
            components: [
              Component<String>(
                key: _kA,
                dependency: Dependency<String>(
                  create: () {
                    unawaited(ts.dispose().catchError((Object _) {}));
                    return 'a';
                  },
                ),
              ),
            ],
          ),
        );
        ts = TemporalScope(
          scope,
          spec: DiTemporalSpecs.lifecycle(disposalWithinSteps: 10),
          onTemporalViolation: (v, _) => violations.add(v),
        );
        await ts.initialize();
        await Future<void>.delayed(Duration.zero);

        expect(ts.isDisposed, isFalse);
        expect(ts.monitor.trace.any((s) => s.event is ScopeDisposed), isFalse);
        expect(violations, isEmpty);

        await ts.dispose();
        expect(ts.monitor.trace.any((s) => s.event is ScopeDisposed), isTrue);
        expect(violations, isEmpty);
      },
    );

    test(
      'onTemporalViolation catches clean init/dispose violations & disposes',
      () async {
        final routed = <String>[];
        final ts = TemporalScope(
          Scope(
            module: Module(
              components: [Component.value(value: 'v', key: _kA)],
            ),
          ),
          spec: DiTemporalSpecs.all([
            DiTemporalSpecs.never(
              'initReq',
              (s) => s.event is ScopeInitializeRequested,
            ),
            DiTemporalSpecs.never(
              'initDone',
              (s) => s.event is ScopeInitialized,
            ),
            DiTemporalSpecs.never(
              'disposeReq',
              (s) => s.event is ScopeDisposalRequested,
            ),
            DiTemporalSpecs.never(
              'disposeDone',
              (s) => s.event is ScopeDisposed,
            ),
          ]),
          onTemporalViolation: (v, _) => routed.add(v.propertyName),
        );
        await ts.initialize();
        await ts.dispose();
        expect(routed, ['initReq', 'initDone', 'disposeReq', 'disposeDone']);

        // Without handler, a request violation still disposes delegate.
        final tsNoHandler = TemporalScope(
          Scope(),
          spec: DiTemporalSpecs.never(
            'noDisposeReq',
            (s) => s.event is ScopeDisposalRequested,
          ),
        );
        await tsNoHandler.initialize();
        await expectLater(
          tsNoHandler.dispose(),
          throwsA(isA<TemporalViolation>()),
        );
        expect(tsNoHandler.state.phase, ScopePhase.disposed);
      },
    );

    test(
      '_TemporalDisposeHold closes inner hold even when onClose throws',
      () async {
        final ts = TemporalScope(
          Scope(),
          spec: DiTemporalSpecs.never(
            'forbidHoldClose',
            (s) => s.event is ScopeHoldClosed,
          ),
          onTemporalViolation: (_, _) => throw StateError('handler boom'),
        );
        await ts.initialize();
        final hold = ts.disposeHold(debugLabel: 'h');
        expect(() => hold.close(), throwsStateError);
        expect(ts.openHolds, isEmpty);
        await ts.dispose();
      },
    );
  });

  test(
    'U-08: ancestor commit does not deactivate held disposeRequested reader',
    () async {
      final gp = Scope(
        module: Module(
          components: [Component.value(value: 'opt', key: _kOpt)],
        ),
      );
      final mid = gp.child();
      await mid.initialize();
      final heldChild = await mid
          .child(
            module: Module(
              components: [
                Component<String>(
                  key: _kA,
                  dependency: Dependency.maybe<String>(
                    key: _kOpt,
                  ).map((opt) => 'val:${opt ?? 'none'}'),
                ),
              ],
            ),
          )
          .initialize();
      final h = heldChild.disposeHold(debugLabel: 'page');
      final disposing = heldChild.dispose();
      expect(heldChild.get<String>(key: _kA), 'val:none');

      await gp.initialize();
      expect(heldChild.state.phase, ScopePhase.disposeRequested);
      expect(heldChild.get<String>(key: _kA), 'val:none');

      h.close();
      await disposing;
      await gp.dispose();
    },
  );

  test(
    'U-10: activation failure with rollback dispose failure blocks retry',
    () async {
      final outer = Scope(
        module: Module(
          components: [Component.value(value: 'trigger', key: _kOpt)],
        ),
      );
      var dormantCreates = 0;
      final dormantScope = await outer
          .child(
            module: Module(
              components: [
                Component<String>(
                  key: _kA,
                  dependency: (
                    Dependency.require<String>(key: _kOpt),
                    Dependency<String>(
                      create: () {
                        dormantCreates++;
                        return 'v';
                      },
                      dispose: (_) => throw StateError('rollback boom'),
                    ),
                  ).zip.map((_) => throw StateError('step boom')),
                ),
              ],
            ),
          )
          .initialize();
      final errors = <DiException>[];
      final sub = outer.errors.listen(errors.add);
      await outer.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(
        dormantScope.state.nodeStates.single.phase,
        NodePhase.disposeFailed,
      );
      expect(dormantCreates, 1);

      // Unrelated mutations MUST NOT reactivate the disposeFailed node.
      final other1 = await outer.child().initialize();
      final other2 = await outer.child().initialize();
      expect(dormantCreates, 1);

      await other2.dispose();
      await other1.dispose();
      await sub.cancel();
      await outer.dispose();
    },
  );

  test(
    'U-12: runtime_inspector classifies conditionalRequire & collections',
    () async {
      final recorder = InspectorRecorder()..install();
      Scope.debugInspector = true;
      late Scope root;
      try {
        root = await Scope(
          module: Module(
            components: [
              Component.value(value: true, key: _kFlag),
              Component.value(value: 'a', key: _kA),
              Component<String>.into(
                key: _kSet,
                dependency: Dependency<String>(create: () => 's'),
              ),
              Component<String>(
                key: _kB,
                debugLabel: 'selectiveReader',
                dependency: Dependency.require<bool>(key: _kFlag).choose(
                  onTrue: Dependency.require<String>(key: _kA),
                  onFalse: Dependency.requireSet<String>(
                    key: _kSet,
                  ).map((s) => s.first),
                ),
              ),
              Component<String>(
                key: _kC,
                debugLabel: 'overlapSetReader',
                dependency: (
                  Dependency.requireSet<String>(key: _kSet),
                  Dependency.maybeSet<String>(key: _kSet),
                ).zip.map((pair) => '${pair.$1.length}:${pair.$2.length}'),
              ),
            ],
          ),
        ).initialize();

        final roots = (await recorder.call('roots'))['roots']! as List;
        final rootId = (roots.single as Map)['id'] as int;
        final state = await recorder.call('state', {'root': '$rootId'});
        final nodeStates = (state['scope']! as Map)['nodes']! as List;

        Map<String, Object?> findByLabel(String label) => nodeStates
            .cast<Map<String, Object?>>()
            .firstWhere((n) => n['label'] == label);

        final selAnswer = await recorder.call('node', {
          'root': '$rootId',
          'node': '${findByLabel('selectiveReader')['id']}',
        });
        final selReads = (selAnswer['reads']! as List)
            .cast<Map<String, Object?>>();
        expect(
          selReads.map((r) => (r['key'], r['kind'])),
          unorderedEquals([
            ('$_kFlag', 'require'),
            ('$_kA', 'conditionalRequire'),
            ('$_kSet', 'conditionalCollection'),
          ]),
        );

        final overlapAnswer = await recorder.call('node', {
          'root': '$rootId',
          'node': '${findByLabel('overlapSetReader')['id']}',
        });
        final overlapReads = (overlapAnswer['reads']! as List)
            .cast<Map<String, Object?>>();
        expect(
          overlapReads.where((r) => r['key'] == '$_kSet').toList(),
          hasLength(1),
        );
        expect(overlapReads.single['kind'], 'collection');
      } finally {
        await root.dispose();
        recorder.uninstall();
        Scope.debugInspector = false;
      }
    },
  );

  test(
    'U-13: child.openHolds is empty after dispose(ignoreHolds: true)',
    () async {
      final root = await Scope().initialize();
      final child = await root.child().initialize();
      final hold = child.disposeHold(debugLabel: 'sheet');
      await child.dispose(ignoreHolds: true);
      expect(child.openHolds, isEmpty);
      hold.close();
      await root.dispose();
    },
  );

  test(
    'U-14: DiShapeGraph.toMermaid draws edges for self-shadowing decorator',
    () {
      final parent = Module(
        debugLabel: 'parent',
        components: [
          Component.value(value: 'base', key: _kA),
          Component<String>(
            key: _kMap.entryKey('p'),
            dependency: Dependency<String>(create: () => 'pm'),
          ),
        ],
      );
      final child = Module(
        debugLabel: 'child',
        components: [
          Component<String>(
            key: _kA,
            dependency: Dependency.require<String>(
              key: _kA,
            ).map((s) => '$s+wrapped'),
          ),
          Component<String>(
            key: _kMap.entryKey('c'),
            dependency: Dependency.requireMap<String>(
              key: _kMap,
            ).map((m) => 'size:${m.length}'),
          ),
        ],
      );

      final mermaid = DiShapeGraph.of(
        child,
        ancestorModules: [parent],
      ).toMermaid();
      expect(mermaid, contains('parent'));
      expect(mermaid, contains('==>'));
    },
  );

  test('U-16: _disposeNode early return reconciles waiting readers', () async {
    final root = await Scope(
      module: Module(
        components: [Component.value(value: 'rootK', key: _kA)],
      ),
    ).initialize();
    final mid = root.child(
      module: Module(
        components: [
          Component<bool>(
            key: _kFlag,
            dependency: Dependency.maybe<String>(key: _kOpt).map((opt) {
              if (opt != null) throw StateError('fail P on pass 2');
              return false;
            }),
          ),
          Component<String>(
            key: _kOpt,
            dependency: Dependency.require<bool>(key: _kFlag).map((_) => 'opt'),
          ),
          Component.value(value: 'midK', key: _kA),
        ],
      ),
    );
    var leafActivations = 0;
    final leafInFlight = Completer<void>();
    final leaf = await mid
        .child(
          module: Module(
            components: [
              Component<String>(
                key: _kB,
                dependency:
                    (
                      Dependency.require<String>(key: _kA),
                      Dependency.cancellation(),
                    ).zip.map((pair) async {
                      leafActivations++;
                      if (leafActivations == 2) {
                        leafInFlight.complete();
                        await pair.$2.whenCancelled;
                      }
                      return 'w:${pair.$1}';
                    }),
              ),
            ],
          ),
        )
        .initialize();
    expect(leaf.get<String>(key: _kB), 'w:rootK');

    final midInit = expectLater(
      mid.initialize(),
      throwsA(isA<DependencyCycleError>()),
    );
    await leafInFlight.future;

    // Disposing mid's _kA while leaf is in-flight marks leaf awaiting
    // withdrawal; P then fails during reconcile() and removes mid._kA before
    // ComponentNode.dispose runs.
    final midNodeDispose = mid.findNode<String>(key: _kA)!.dispose();
    await midInit;
    await midNodeDispose;

    expect(leaf.get<String>(key: _kB), 'w:rootK');
    await root.dispose();
  });

  test(
    'U-17: failed and branch-parked nodes release activationContext payloads',
    () async {
      final tracker = DisposalLeakTracker();
      final triggerScope = Scope(
        module: Module(
          components: [Component.value(value: 'go', key: _kOpt)],
        ),
      );
      final failedScope = await triggerScope
          .child(
            module: Module(
              components: [
                Component<String>(
                  key: _kA,
                  dependency: (
                    Dependency.require<String>(key: _kOpt),
                    Dependency<Object>(
                      create: () {
                        final failedObj = Object();
                        tracker.trackCreated(
                          failedObj,
                          label: 'failed-payload',
                        );
                        return failedObj;
                      },
                      dispose: tracker.trackDisposed,
                    ),
                  ).zip.map((_) => throw StateError('fail after object')),
                ),
              ],
            ),
          )
          .initialize();

      final errors = <DiException>[];
      final sub = triggerScope.errors.listen(errors.add);
      await triggerScope.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(
        failedScope.state.nodeStates.single.phase,
        NodePhase.activationFailed,
      );

      final parkedScope = await Scope().initialize().then(
        (parent) => parent
            .child(
              module: Module(
                components: [
                  Component.value(value: true, key: _kFlag),
                  Component<String>(
                    key: _kB,
                    dependency: (
                      Dependency<Object>(
                        create: () {
                          final parkedObj = Object();
                          tracker.trackCreated(
                            parkedObj,
                            label: 'parked-payload',
                          );
                          return parkedObj;
                        },
                        dispose: tracker.trackDisposed,
                      ),
                      Dependency.require<bool>(key: _kFlag).choose(
                        onTrue: Dependency.require<String>(key: _kOpt),
                        onFalse: Dependency<String>(create: () => 'fallback'),
                      ),
                    ).zip.map((pair) => pair.$2),
                  ),
                ],
              ),
            )
            .initialize()
            .then((child) => (parent: parent, child: child)),
      );
      expect(parkedScope.child.state.nodeStates[1].phase, NodePhase.waiting);

      final report = await tracker.collectLeaks(
        autoConnectVmService: false,
        resolveRetainingPaths: false,
        gcCycles: 3,
      );
      expect(report.notDisposed, isEmpty);
      expect(report.notGced, isEmpty);
      expect(report.hasLeaks, isFalse);

      await sub.cancel();
      await triggerScope.dispose();
      await parkedScope.parent.dispose();
    },
  );
}
