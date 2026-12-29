import 'dart:async';

import 'package:fp_di/fp_di.dart';
import 'package:fp_di/src/runtime/runtime_inspector_hooks.dart';
import 'package:fp_di/testing.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:test/test.dart';

final class _Payload {
  _Payload(this.label);

  final String label;
  final List<int> padding = List<int>.filled(64, 7);
}

final class _PayloadError extends Error {
  _PayloadError(this.payload);

  final _Payload payload;
}

const _depKey = TypedIdentityKey<_Payload>.named('dep');
const _sibKey = TypedIdentityKey<_Payload>.named('sib');
const _lazyKey = TypedIdentityKey<Lazy<_Payload>>.named('lazy');
const _parentKey = TypedIdentityKey<_Payload>.named('parent');
const _childKey = TypedIdentityKey<_Payload>.named('child');
const _flagKey = TypedIdentityKey<bool>.named('flag');
const _outKey = TypedIdentityKey<_Payload>.named('out');
const _dormantReqKey = TypedIdentityKey<_Payload>.named('dormantReq');
const _dormantOutKey = TypedIdentityKey<_Payload>.named('dormantOut');

void Function() _makeListener(_Payload cap) => () {
  if (cap.label.isEmpty) throw StateError('unreachable');
};

void Function() _makeThrowingListener(_Payload cap) => () {
  throw _PayloadError(cap);
};

DiTemporalSpec? Function(Scope) _makeChildSpec(_Payload cap) => (_) {
  if (cap.label.isEmpty) return null;
  return DiTemporalSpecs.empty();
};

void Function(TemporalViolation, StackTrace) _makeViolationHandler(
  _Payload cap,
) => (_, _) {
  if (cap.label.isEmpty) throw StateError('unreachable');
};

Future<void> _collectAndExpectClean(DisposalLeakTracker tracker) async {
  // Follow the 3 Dart VM testing guardrails:
  // - autoConnectVmService: false avoids shared VM Service shutdown races in
  //   parallel `dart test` runs.
  // - resolveRetainingPaths: false avoids ObjectIdRing pinning targets.
  // - All allocations and disposals live in helper frames outside this await.
  final report = await tracker.collectLeaks(
    autoConnectVmService: false,
    resolveRetainingPaths: false,
    gcCycles: 3,
  );
  expect(report.notDisposed, isEmpty);
  expect(report.notGced, isEmpty);
  expect(report.hasLeaks, isFalse);
}

Future<Lazy<_Payload>> _allocateAndDisposeLazyScope(
  DisposalLeakTracker tracker, {
  required int index,
  required bool forceBeforeDispose,
}) async {
  final scope = Scope(
    module: Module(
      components: [
        Component<_Payload>(
          key: _depKey,
          dependency: Dependency<_Payload>(
            create: () {
              final value = _Payload('dep-$index');
              tracker.trackCreated(value, label: 'dep-$index');
              return value;
            },
            dispose: tracker.trackDisposed,
          ),
        ),
        Component<Lazy<_Payload>>(
          key: _lazyKey,
          dependency: Dependency.require<_Payload>(key: _depKey).map((dep) {
            final value = _Payload('lazy-$index:${dep.label}');
            tracker.trackCreated(value, label: 'lazy-$index');
            return value;
          }, dispose: tracker.trackDisposed).lazy(),
        ),
      ],
    ),
  );
  tracker.trackCreated(scope, label: 'lazy-scope-$index');
  await scope.initialize();
  final lazy = scope.get<Lazy<_Payload>>(key: _lazyKey);
  if (forceBeforeDispose) {
    await lazy.force();
  }
  await scope.dispose();
  tracker.trackDisposed(scope);
  return lazy;
}

Future<DisposeHold> _allocateAndCloseCoreHold(
  DisposalLeakTracker tracker,
  int index,
) async {
  final scope = Scope(
    module: Module(
      components: [
        Component<_Payload>(
          key: _depKey,
          dependency: Dependency<_Payload>(
            create: () {
              final value = _Payload('hold-core-$index');
              tracker.trackCreated(value, label: 'hold-core-dep-$index');
              return value;
            },
            dispose: tracker.trackDisposed,
          ),
        ),
      ],
    ),
  );
  tracker.trackCreated(scope, label: 'hold-core-scope-$index');
  await scope.initialize();
  final hold = scope.disposeHold(debugLabel: 'core-hold-$index');
  hold.close();
  await scope.dispose();
  tracker.trackDisposed(scope);
  return hold;
}

Future<DisposeHold> _allocateAndCloseTemporalHold(
  DisposalLeakTracker tracker,
  int index,
) async {
  final scope = TemporalScope(
    Scope(
      module: Module(
        components: [
          Component<_Payload>(
            key: _depKey,
            dependency: Dependency<_Payload>(
              create: () {
                final value = _Payload('hold-temporal-$index');
                tracker.trackCreated(value, label: 'hold-temporal-dep-$index');
                return value;
              },
              dispose: tracker.trackDisposed,
            ),
          ),
        ],
      ),
    ),
    spec: DiTemporalSpecs.lifecycle(disposalWithinSteps: 32),
  );
  tracker.trackCreated(scope, label: 'hold-temporal-scope-$index');
  tracker.trackCreated(scope.monitor, label: 'hold-temporal-monitor-$index');
  await scope.initialize();
  final hold = scope.disposeHold(debugLabel: 'temporal-hold-$index');
  hold.close();
  await scope.dispose();
  tracker.trackDisposed(scope.monitor);
  tracker.trackDisposed(scope);
  return hold;
}

Future<ComponentNode<_Payload>> _disposeNodeAndRetainHandle(
  Scope liveScope,
) async {
  final node = liveScope.node<_Payload>(key: _depKey);
  await node.dispose();
  return node;
}

Future<TemporalScope> _allocateAndDisposeTemporalScopeWithCaptures(
  DisposalLeakTracker tracker,
) async {
  final childSpecCap = _Payload('ts-childSpec-cap');
  final violationCap = _Payload('ts-violation-cap');
  tracker.trackCreated(childSpecCap, label: 'ts-childSpec-cap');
  tracker.trackCreated(violationCap, label: 'ts-violation-cap');

  final raw = Scope(
    module: Module(
      components: [
        Component<_Payload>(
          key: _depKey,
          dependency: Dependency<_Payload>(
            create: () {
              final value = _Payload('ts-dep-val');
              tracker.trackCreated(value, label: 'ts-dep-val');
              return value;
            },
            dispose: tracker.trackDisposed,
          ),
        ),
      ],
    ),
  );
  final ts = TemporalScope(
    raw,
    spec: DiTemporalSpecs.lifecycle(disposalWithinSteps: 32),
    childSpec: _makeChildSpec(childSpecCap),
    onTemporalViolation: _makeViolationHandler(violationCap),
  );
  await ts.initialize();
  await ts.dispose();
  tracker.trackDisposed(childSpecCap);
  tracker.trackDisposed(violationCap);
  return ts;
}

Future<void> _churnCoreChild(
  Scope parent,
  DisposalLeakTracker tracker,
  int index,
) async {
  final child = parent.child(
    module: Module(
      components: [
        Component<_Payload>(
          key: _childKey,
          dependency: Dependency.require<_Payload>(key: _parentKey).map((
            parentValue,
          ) {
            final value = _Payload('core-child-$index:${parentValue.label}');
            tracker.trackCreated(value, label: 'core-child-val-$index');
            return value;
          }, dispose: tracker.trackDisposed),
        ),
      ],
    ),
  );
  tracker.trackCreated(child, label: 'core-child-scope-$index');
  await child.initialize();
  await child.dispose();
  tracker.trackDisposed(child);
}

Future<void> _churnTemporalChild(
  TemporalScope parent,
  DisposalLeakTracker tracker,
  int index,
) async {
  final child =
      parent.child(
            module: Module(
              components: [
                Component<_Payload>(
                  key: _childKey,
                  dependency: Dependency.require<_Payload>(key: _parentKey).map(
                    (parentValue) {
                      final value = _Payload(
                        'temporal-child-$index:${parentValue.label}',
                      );
                      tracker.trackCreated(
                        value,
                        label: 'temporal-child-val-$index',
                      );
                      return value;
                    },
                    dispose: tracker.trackDisposed,
                  ),
                ),
              ],
            ),
          )
          as TemporalScope;
  tracker.trackCreated(child, label: 'temporal-child-scope-$index');
  tracker.trackCreated(child.monitor, label: 'temporal-child-monitor-$index');
  await child.initialize();
  await child.dispose();
  tracker.trackDisposed(child.monitor);
  tracker.trackDisposed(child);
}

Future<void> _switchBranchAndDropChild(
  Scope parent,
  DisposalLeakTracker tracker,
) async {
  final child = parent.child(
    module: Module(
      components: [
        Component<_Payload>(
          key: _depKey,
          dependency: Dependency<_Payload>(
            create: () {
              final value = _Payload('child-override');
              tracker.trackCreated(value, label: 'child-override');
              return value;
            },
            dispose: tracker.trackDisposed,
          ),
        ),
      ],
    ),
  );
  await child.initialize();
  expect(child.get<_Payload>(key: _depKey).label, 'child-override');
  await child.dispose();

  await parent.node<bool>(key: _flagKey).dispose();
  expect(parent.get<_Payload>(key: _outKey).label, 'branch-false');
}

Future<void> _runExceptionTeardownAndThrowingListener(
  Scope liveScope,
  DisposalLeakTracker tracker,
) async {
  final listenerCap = _Payload('throwing-listener-cap');
  tracker.trackCreated(listenerCap, label: 'throwing-listener-cap');
  final errSub = liveScope.errors.listen((_) {});
  liveScope.addListener(_makeThrowingListener(listenerCap));
  await liveScope.node<bool>(key: _flagKey).dispose();
  tracker.trackDisposed(listenerCap);
  await errSub.cancel();

  final faulty = await Scope(
    module: Module(
      components: [
        Component<_Payload>(
          key: _depKey,
          dependency: Dependency<_Payload>(
            create: () {
              final value = _Payload('good-sibling');
              tracker.trackCreated(value, label: 'good-sibling');
              return value;
            },
            dispose: tracker.trackDisposed,
          ),
        ),
        Component<_Payload>(
          key: _sibKey,
          dependency: Dependency<_Payload>(
            create: () {
              final value = _Payload('throwing-dep');
              tracker.trackCreated(value, label: 'throwing-dep');
              return value;
            },
            dispose: (value) {
              tracker.trackDisposed(value);
              throw StateError('dispose boom');
            },
          ),
        ),
      ],
    ),
  ).initialize();
  tracker.trackCreated(faulty, label: 'faulty-scope');
  await expectLater(faulty.dispose(), throwsA(isA<DisposeException>()));
  tracker.trackDisposed(faulty);
}

Future<DisposeHold> _runNonLifoDetach(
  Scope liveScope,
  DisposalLeakTracker tracker,
) async {
  final capA = _Payload('listener-A');
  final capB = _Payload('listener-B');
  tracker.trackCreated(capA, label: 'listener-A');
  final listenerA = _makeListener(capA);
  final listenerB = _makeListener(capB);

  liveScope.addListener(listenerA);
  liveScope.addListener(listenerB);
  liveScope.removeListener(listenerA);
  tracker.trackDisposed(capA);

  final scoped = await Scope(
    module: Module(
      components: [
        Component<_Payload>(
          key: _depKey,
          dependency: Dependency<_Payload>(
            create: () {
              final value = _Payload('nonlifo-dep');
              tracker.trackCreated(value, label: 'nonlifo-dep');
              return value;
            },
            dispose: tracker.trackDisposed,
          ),
        ),
      ],
    ),
  ).initialize();
  tracker.trackCreated(scoped, label: 'nonlifo-scope');
  final holdA = scoped.disposeHold(debugLabel: 'holdA');
  final holdB = scoped.disposeHold(debugLabel: 'holdB');
  holdA.close();
  holdB.close();
  await scoped.dispose();
  tracker.trackDisposed(scoped);
  return holdA;
}

Future<void> _runLateAttachDuringAndAfterDisposal(
  DisposalLeakTracker tracker,
) async {
  final neverReady = Completer<_Payload>();
  final reqScope = Scope(
    module: Module(
      components: [
        Component<_Payload>(
          key: _dormantReqKey,
          dependency: Dependency<_Payload>(create: () => neverReady.future),
        ),
      ],
    ),
  );
  final parked = reqScope.child(
    module: Module(
      components: [
        Component<_Payload>(
          key: _depKey,
          dependency: Dependency<_Payload>(
            create: () {
              final value = _Payload('parked-dep');
              tracker.trackCreated(value, label: 'parked-dep');
              return value;
            },
            dispose: tracker.trackDisposed,
          ),
        ),
        Component<_Payload>(
          key: _dormantOutKey,
          dependency: Dependency.require<_Payload>(
            key: _dormantReqKey,
          ).map((value) => value),
        ),
      ],
    ),
  );
  await parked.initialize();
  tracker.trackCreated(parked, label: 'parked-scope');

  final hold = parked.disposeHold(debugLabel: 'park');
  final disposeFuture = parked.dispose();

  final lateListenerCap = _Payload('late-listener-cap');
  tracker.trackCreated(lateListenerCap, label: 'late-listener-cap');
  parked.addListener(_makeListener(lateListenerCap));

  final waiterCap = _Payload('whenActive-cap');
  tracker.trackCreated(waiterCap, label: 'whenActive-cap');
  final activeWaiter = parked.node<_Payload>(key: _dormantOutKey).whenActive;
  unawaited(
    activeWaiter.then<void>(
      (_) {},
      onError: (_) {
        if (waiterCap.label.isEmpty) throw StateError('unreachable');
      },
    ),
  );

  expect(parked.disposeHold, throwsA(isA<DisposedScopeError>()));
  hold.close();
  await disposeFuture;
  tracker.trackDisposed(lateListenerCap);
  tracker.trackDisposed(waiterCap);
  tracker.trackDisposed(parked);

  final failChildCap = _Payload('late-ts-child');
  final failViolCap = _Payload('late-ts-viol');
  tracker.trackCreated(failChildCap, label: 'late-ts-child');
  tracker.trackCreated(failViolCap, label: 'late-ts-viol');
  expect(
    () => TemporalScope(
      parked,
      spec: DiTemporalSpecs.empty(),
      childSpec: _makeChildSpec(failChildCap),
      onTemporalViolation: _makeViolationHandler(failViolCap),
    ),
    throwsA(isA<DisposedScopeError>()),
  );
  tracker.trackDisposed(failChildCap);
  tracker.trackDisposed(failViolCap);
  await reqScope.dispose();
}

Future<void> _invalidateResolveCache(Scope child, Scope parent) async {
  expect(child.get<_Payload>(key: _depKey).label, 'cached-parent-v1');
  await parent.node<_Payload>(key: _depKey).dispose();
  expect(child.maybeGet<_Payload>(key: _depKey), isNull);
}

Future<void> _churnTemporalHistory(
  Scope rootForEvents,
  DisposalLeakTracker tracker,
) async {
  for (var i = 0; i < 12; i++) {
    final payload = _Payload('err-payload-$i');
    tracker.trackCreated(payload, label: 'err-payload-$i');
    rootForEvents.addListener(_makeThrowingListener(payload));
    final child = rootForEvents.child(module: Module(components: const []));
    await child.initialize();
    await child.dispose();
    tracker.trackDisposed(payload);
  }
}

Future<void> _abandonRootsPastPruneAt(DisposalLeakTracker tracker) async {
  for (var i = 0; i < 72; i++) {
    final scope = Scope(
      module: Module(
        components: [
          Component<_Payload>(
            key: _depKey,
            dependency: Dependency<_Payload>(
              create: () => _Payload('insp-abandoned-$i'),
            ),
          ),
        ],
      ),
    );
    tracker.trackCreated(scope, label: 'insp-abandoned-$i');
    await scope.initialize();
    tracker.trackDisposed(scope);
  }
}

void main() {
  group('Memory retention regressions (7 canonical patterns)', () {
    test('[Pattern 1] child Scope and TemporalScope churn under live parents '
        'leaves zero leaks', () async {
      final coreParent = await Scope(
        module: Module(
          components: [
            Component<_Payload>(
              key: _parentKey,
              dependency: Dependency<_Payload>(
                create: () => _Payload('core-parent'),
              ),
            ),
          ],
        ),
      ).initialize();
      final temporalParent = TemporalScope(
        Scope(
          module: Module(
            components: [
              Component<_Payload>(
                key: _parentKey,
                dependency: Dependency<_Payload>(
                  create: () => _Payload('temporal-parent'),
                ),
              ),
            ],
          ),
        ),
        spec: DiTemporalSpecs.lifecycle(disposalWithinSteps: 32),
        childSpec: (_) => DiTemporalSpecs.lifecycle(disposalWithinSteps: 32),
      );
      await temporalParent.initialize();
      try {
        final tracker = DisposalLeakTracker();
        for (var i = 0; i < 6; i++) {
          await _churnCoreChild(coreParent, tracker, i);
          await _churnTemporalChild(temporalParent, tracker, i);
        }
        await _collectAndExpectClean(tracker);
      } finally {
        await temporalParent.dispose();
        await coreParent.dispose();
      }
    });

    test('[Pattern 2] retaining stale Lazy after scope disposal does not '
        'retain Scope or values', () async {
      final tracker = DisposalLeakTracker();
      final retained = <Lazy<_Payload>>[
        await _allocateAndDisposeLazyScope(
          tracker,
          index: 0,
          forceBeforeDispose: false,
        ),
        await _allocateAndDisposeLazyScope(
          tracker,
          index: 1,
          forceBeforeDispose: true,
        ),
      ];

      for (final lazy in retained) {
        await expectLater(lazy.force(), throwsA(isA<DisposedLazyException>()));
      }

      await _collectAndExpectClean(tracker);
      expect(retained, hasLength(2));
    });

    test('[Pattern 2] LazyHolder retries after transient failure and rejects '
        'during hold-delayed disposal', () async {
      var attempts = 0;
      final retryScope = await Scope(
        module: Module(
          components: [
            Component<Lazy<int>>(
              dependency: Dependency<int>(
                create: () {
                  attempts++;
                  if (attempts == 1) throw StateError('transient');
                  return 42;
                },
              ).lazy(),
            ),
          ],
        ),
      ).initialize();
      final retryLazy = retryScope.get<Lazy<int>>();
      await expectLater(retryLazy.force(), throwsStateError);
      expect(await retryLazy.force(), 42);
      await retryScope.dispose();

      final heldScope = await Scope(
        module: Module(
          components: [
            Component<Lazy<int>>(
              dependency: Dependency<int>(create: () => 7).lazy(),
            ),
          ],
        ),
      ).initialize();
      final heldLazy = heldScope.get<Lazy<int>>();
      expect(await heldLazy.force(), 7);
      final hold = heldScope.disposeHold(debugLabel: 'delay-release');
      final disposing = heldScope.dispose();
      expect(heldScope.state.phase, ScopePhase.disposeRequested);
      await expectLater(
        heldLazy.force(),
        throwsA(isA<DisposedLazyException>()),
      );
      hold.close();
      await disposing;
    });

    test('[Pattern 2] retaining closed Scope DisposeHold does not retain '
        'disposed Scope', () async {
      final tracker = DisposalLeakTracker();
      final retainedHolds = <DisposeHold>[
        for (var i = 0; i < 3; i++) await _allocateAndCloseCoreHold(tracker, i),
      ];

      for (final hold in retainedHolds) {
        hold.close();
      }

      await _collectAndExpectClean(tracker);
      expect(retainedHolds, hasLength(3));
    });

    test('[Pattern 2] retaining closed TemporalScope DisposeHold does not '
        'retain TemporalScope or monitor', () async {
      final tracker = DisposalLeakTracker();
      final retainedHolds = <DisposeHold>[
        for (var i = 0; i < 3; i++)
          await _allocateAndCloseTemporalHold(tracker, i),
      ];

      for (final hold in retainedHolds) {
        hold.close();
      }

      await _collectAndExpectClean(tracker);
      expect(retainedHolds, hasLength(3));
    });

    test('[Pattern 2] retaining disposed ComponentNode and TemporalScope '
        'releases node values and observer closures', () async {
      final tracker = DisposalLeakTracker();
      final liveScope = await Scope(
        module: Module(
          components: [
            Component<_Payload>(
              key: _depKey,
              dependency: Dependency<_Payload>(
                create: () {
                  final value = _Payload('node-val');
                  tracker.trackCreated(value, label: 'node-val');
                  return value;
                },
                dispose: tracker.trackDisposed,
              ),
            ),
          ],
        ),
      ).initialize();

      final retainedNode = await _disposeNodeAndRetainHandle(liveScope);
      final retainedTemporalScope =
          await _allocateAndDisposeTemporalScopeWithCaptures(tracker);

      await _collectAndExpectClean(tracker);
      expect(retainedNode.isActive, isFalse);
      expect(retainedTemporalScope.isDisposed, isTrue);
      await liveScope.dispose();
    });

    test('[Pattern 3] Selective branch switching and child override teardown '
        'release inactive values', () async {
      final tracker = DisposalLeakTracker();
      final parent = await Scope(
        module: Module(
          components: [
            Component<bool>.value(value: true, key: _flagKey),
            Component<_Payload>(
              key: _depKey,
              dependency: Dependency<_Payload>(
                create: () => _Payload('parent-base'),
              ),
            ),
            Component<_Payload>(
              key: _outKey,
              dependency: Dependency.maybe<bool>(key: _flagKey)
                  .map((value) => value ?? false)
                  .choose<_Payload>(
                    onTrue: Dependency<_Payload>(
                      create: () {
                        final value = _Payload('branch-true');
                        tracker.trackCreated(value, label: 'branch-true');
                        return value;
                      },
                      dispose: tracker.trackDisposed,
                    ),
                    onFalse: Dependency<_Payload>(
                      create: () => _Payload('branch-false'),
                    ),
                  ),
            ),
          ],
        ),
      ).initialize();

      await _switchBranchAndDropChild(parent, tracker);
      await _collectAndExpectClean(tracker);
      await parent.dispose();
    });

    test('[Pattern 4] throwing dispose and throwing listener release remaining '
        'siblings and captured closures', () async {
      final tracker = DisposalLeakTracker();
      final liveScope = await Scope(
        module: Module(
          components: [Component<bool>.value(value: true, key: _flagKey)],
        ),
      ).initialize();

      await _runExceptionTeardownAndThrowingListener(liveScope, tracker);
      await _collectAndExpectClean(tracker);
      await liveScope.dispose();
    });

    test('[Pattern 5] non-LIFO listener removal and hold closing do not '
        'chain or retain detached closures', () async {
      final tracker = DisposalLeakTracker();
      final liveScope = await Scope(
        module: Module(components: const []),
      ).initialize();

      final retainedHold = await _runNonLifoDetach(liveScope, tracker);
      await _collectAndExpectClean(tracker);
      retainedHold.close();
      await liveScope.dispose();
    });

    test('[Pattern 6] late attach during disposal hold and post-disposal '
        'TemporalScope rejection leave zero leaks', () async {
      final tracker = DisposalLeakTracker();
      await _runLateAttachDuringAndAfterDisposal(tracker);
      await _collectAndExpectClean(tracker);
    });

    test('[Pattern 7] resolveCache invalidation, maxTraceHistory eviction, '
        'and inspector pruning collect stale entries', () async {
      final tracker = DisposalLeakTracker();
      final parent = await Scope(
        module: Module(
          components: [
            Component<_Payload>(
              key: _depKey,
              dependency: Dependency<_Payload>(
                create: () {
                  final value = _Payload('cached-parent-v1');
                  tracker.trackCreated(value, label: 'cached-parent-v1');
                  return value;
                },
                dispose: tracker.trackDisposed,
              ),
            ),
          ],
        ),
      ).initialize();
      final child = await parent
          .child(module: Module(components: const []))
          .initialize();
      await _invalidateResolveCache(child, parent);

      final ts = TemporalScope(
        Scope(module: Module(components: const [])),
        spec: DiTemporalSpecs.empty(maxTraceHistory: 4),
      );
      await ts.initialize();
      final sub = ts.errors.listen((_) {});
      await _churnTemporalHistory(ts, tracker);

      RuntimeInspectorHooks.reset();
      RuntimeInspectorHooks.registerExtension = (_, _) {};
      RuntimeInspectorHooks.postEvent = (_, _) {};
      final prevDebug = Scope.debugInspector;
      Scope.debugInspector = true;
      try {
        await _abandonRootsPastPruneAt(tracker);
        final triggerPrune = await Scope(
          module: Module(components: const []),
        ).initialize();
        await triggerPrune.dispose();
        await _collectAndExpectClean(tracker);
      } finally {
        Scope.debugInspector = prevDebug;
        RuntimeInspectorHooks.reset();
        await sub.cancel();
        await ts.dispose();
        await child.dispose();
        await parent.dispose();
      }
    });
  });
}
