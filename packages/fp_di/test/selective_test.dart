// Selective Applicative combinators and Under/Over conditional gating
// (R-UC-RT-LC-035, R-UC-RT-LC-036, V-T-RT-LC-044, V-T-RT-LC-045).
import 'dart:async';

import 'package:fp_di/fp_di.dart';
import 'package:test/test.dart';

TypedIdentityKey<int> _k(String name) => TypedIdentityKey<int>.named(name);
TypedIdentityKey<bool> _flag(String name) => TypedIdentityKey<bool>.named(name);

Future<void> _pump() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('DiChoice equality and variant tags (V-T-RT-LC-044)', () {
    test('DiLeft and DiRight implement structural equality and hashCode', () {
      const a1 = DiChoice<int, int>.left(42);
      final a2 = DiLeft<int, int>(40 + 2);
      const b1 = DiChoice<int, int>.right(42);
      final b2 = DiRight<int, int>(40 + 2);
      const diff = DiLeft<int, int>(7);

      expect(a1, equals(a2));
      expect(a1.hashCode, equals(a2.hashCode));
      expect(b1, equals(b2));
      expect(b1.hashCode, equals(b2.hashCode));
      expect(a1, isNot(equals(b1)));
      expect(a1, isNot(equals(diff)));
      expect('$a1', 'DiLeft(42)');
      expect('$b1', 'DiRight(42)');
    });
  });

  group('Selective execution, checkpoints, and ownership (V-T-RT-LC-044)', () {
    test(
      'select runs onLeft and dispose only for DiLeft and skips DiRight',
      () async {
        final events = <String>[];
        var mode = const DiChoice<int, String>.left(10);

        final key = TypedIdentityKey<String>.named('out');
        final flagKey = _k('trigger');
        final scope = Scope(
          module: Module(
            components: [
              Component<int>(
                key: flagKey,
                dependency: Dependency<int>(create: () => 1),
              ),
              Component<String>(
                key: key,
                dependency: Dependency.require<int>(key: flagKey)
                    .map<DiChoice<int, String>>((_) {
                      events.add('discriminant');
                      return mode;
                    }, dispose: (_) => events.add('dispose discriminant'))
                    .select(
                      Dependency<FutureOr<String> Function(int)>(
                        create: () {
                          events.add('onLeft.create');
                          return (int n) => 'L:$n';
                        },
                        dispose: (_) => events.add('dispose onLeft'),
                      ),
                      dispose: (v) => events.add('dispose select($v)'),
                    ),
              ),
            ],
          ),
        );
        await scope.initialize();
        expect(scope.get<String>(key: key), 'L:10');
        expect(events, ['discriminant', 'onLeft.create']);

        // Re-run with DiRight: skips onLeft and select's dispose.
        mode = const DiChoice<int, String>.right('R:ok');
        await scope.node<int>(key: flagKey).dispose();
        // Reverse release on previous commit: select -> onLeft -> discriminant.
        expect(events, [
          'discriminant',
          'onLeft.create',
          'dispose select(L:10)',
          'dispose onLeft',
          'dispose discriminant',
        ]);

        events.clear();
        final scope2 = Scope(
          module: Module(
            components: [
              Component<String>(
                key: key,
                dependency:
                    Dependency<DiChoice<int, String>>(
                      create: () {
                        events.add('discriminant');
                        return mode;
                      },
                      dispose: (_) => events.add('dispose discriminant'),
                    ).select(
                      Dependency<FutureOr<String> Function(int)>(
                        create: () {
                          events.add('thrower');
                          throw StateError('onLeft must not run on DiRight');
                        },
                      ),
                      dispose: (v) => events.add('dispose select($v)'),
                    ),
              ),
            ],
          ),
        );
        await scope2.initialize();
        expect(scope2.get<String>(key: key), 'R:ok');
        await scope2.dispose();
        expect(events, ['discriminant', 'dispose discriminant']);
        await scope.dispose();
      },
    );

    test(
      'branch, choose, when, and orElse evaluate only chosen branch',
      () async {
        final log = <String>[];
        final bFlag = _flag('flag');
        final optKey = TypedIdentityKey<String>.named('opt');
        final chosenKey = _k('chosen');
        final whenKey = TypedIdentityKey<int?>.named('when');
        final elseKey = TypedIdentityKey<String>.named('orElse');

        final scope = Scope(
          module: Module(
            components: [
              Component<bool>.value(value: false, key: bFlag),
              Component<int>(
                key: chosenKey,
                dependency: Dependency.require<bool>(key: bFlag).choose<int>(
                  onTrue: Dependency<int>(
                    create: () => throw StateError('onTrue must not run'),
                    dispose: (_) => log.add('dispose onTrue'),
                  ),
                  onFalse: Dependency<int>(
                    create: () {
                      log.add('onFalse');
                      return 99;
                    },
                    dispose: (_) => log.add('dispose onFalse'),
                  ),
                ),
              ),
              Component<int?>(
                key: whenKey,
                dependency: Dependency.require<bool>(key: bFlag).when<int>(
                  Dependency<int>(
                    create: () => throw StateError('when branch must not run'),
                  ),
                ),
              ),
              Component<String>(
                key: elseKey,
                dependency: Dependency.maybe<String>(key: optKey).orElse(
                  Dependency<String>(
                    create: () {
                      log.add('fallback');
                      return 'default';
                    },
                    dispose: (_) => log.add('dispose fallback'),
                  ),
                ),
              ),
            ],
          ),
        );

        await scope.initialize();
        expect(scope.get<int>(key: chosenKey), 99);
        expect(scope.get<int?>(key: whenKey), isNull);
        expect(scope.get<String>(key: elseKey), 'default');
        expect(log, unorderedEquals(['onFalse', 'fallback']));
        log.clear();
        await scope.dispose();
        expect(log, ['dispose fallback', 'dispose onFalse']);
      },
    );

    test('async fn(value) canceled in flight registers dispose before next '
        'checkpoint without leaking lease', () async {
      final log = <String>[];
      final fnStarted = Completer<void>();
      final fnGate = Completer<int>();
      final errors = <DiException>[];

      final scope = Scope(
        module: Module(
          components: [
            Component<int>(
              key: _k('target'),
              dependency:
                  Dependency<DiChoice<int, int>>(
                        create: () => const DiLeft<int, int>(5),
                        dispose: (_) => log.add('dispose disc'),
                      )
                      .select(
                        Dependency<FutureOr<int> Function(int)>(
                          create: () => (v) async {
                            fnStarted.complete();
                            return fnGate.future;
                          },
                          dispose: (_) => log.add('dispose onLeft'),
                        ),
                        dispose: (res) => log.add('dispose fn($res)'),
                      )
                      .map((v) => v + 1),
            ),
          ],
        ),
      );
      scope.errors.listen(errors.add);

      final initFuture = scope.initialize();
      await fnStarted.future;

      // Cancel while fn(value) is suspended in flight.
      final disposeFuture = scope.dispose();
      fnGate.complete(77);

      await expectLater(
        initFuture,
        throwsA(isA<ActivationCanceledException>()),
      );
      await disposeFuture;
      expect(errors, isEmpty);
      expect(log, ['dispose fn(77)', 'dispose onLeft', 'dispose disc']);
    });

    test('failed chosen branch rolls back branch then discriminant', () async {
      final log = <String>[];
      final scope = Scope(
        module: Module(
          components: [
            Component<int>(
              key: _k('fail'),
              dependency:
                  Dependency<DiChoice<int, int>>(
                    create: () => const DiLeft<int, int>(1),
                    dispose: (_) => log.add('dispose disc'),
                  ).branch<int>(
                    onLeft: Dependency<FutureOr<int> Function(int)>(
                      create: () =>
                          (int x) => x,
                      dispose: (_) => log.add('dispose branch'),
                    ).map((_) => throw StateError('branch boom')),
                    onRight: Dependency<FutureOr<int> Function(int)>(
                      create: () =>
                          (int _) => 2,
                    ),
                    dispose: (_) => log.add('dispose output'),
                  ),
            ),
          ],
        ),
      );

      await expectLater(
        scope.initialize(),
        throwsA(
          isA<ActivationException>().having(
            (e) => e.cause,
            'cause',
            isA<StateError>(),
          ),
        ),
      );
      expect(log, ['dispose branch', 'dispose disc']);
      await scope.dispose();
    });

    test(
      'core-value-type unnamed key in unchosen branch throws ArgumentError',
      () {
        expect(
          () => Component<int>(
            key: _k('bad'),
            dependency: Dependency<bool>(create: () => false).choose<int>(
              onTrue: Dependency.require<int>(), // unnamed core value key!
              onFalse: Dependency<int>(create: () => 0),
            ),
          ),
          throwsArgumentError,
        );
      },
    );

    test('Dependency.lazy() handles conditionalRequires with absent keys and '
        'nullable keys', () async {
      final log = <String>[];
      final flagKey = _flag('useA');
      final optAKey = _k('branchA');
      final nullKey = TypedIdentityKey<int?>.named('nullableBranch');
      final lazyKey = TypedIdentityKey<Lazy<int>>.named('lazy');

      var flagVal = true;
      final parent = Scope(
        module: Module(
          components: [
            Component<bool>(
              key: flagKey,
              dependency: Dependency<bool>(create: () => flagVal),
            ),
            Component<int?>(
              key: nullKey,
              dependency: Dependency<int?>(
                create: () => null,
                dispose: (_) => log.add('dispose nullKey'),
              ),
            ),
          ],
        ),
      );
      await parent.initialize();

      final child = parent.child(
        module: Module(
          components: [
            Component<Lazy<int>>(
              key: lazyKey,
              dependency: Dependency.require<bool>(key: flagKey)
                  .choose<int>(
                    onTrue: Dependency.require<int>(key: optAKey),
                    onFalse: Dependency.require<int?>(
                      key: nullKey,
                    ).map((v) => (v ?? 0) + 123),
                  )
                  .lazy(),
            ),
          ],
        ),
      );
      await child.initialize();

      // Missing branch key: force() throws without caching.
      final firstLazy = child.get<Lazy<int>>(key: lazyKey);
      await expectLater(
        firstLazy.force(),
        throwsA(
          isA<UnavailableKeyException>().having((e) => e.key, 'key', optAKey),
        ),
      );

      // Nullable `null` value counts as present; switching flag runs branch.
      flagVal = false;
      await parent.node<bool>(key: flagKey).dispose();

      final parent2 = Scope(
        module: Module(
          components: [
            Component<bool>.value(value: false, key: flagKey),
            Component<int?>(
              key: nullKey,
              dependency: Dependency<int?>(
                create: () => null,
                dispose: (_) => log.add('dispose nullKey2'),
              ),
            ),
          ],
        ),
      );
      await parent2.initialize();
      final child2 = parent2.child(
        module: Module(
          components: [
            Component<Lazy<int>>(
              key: lazyKey,
              dependency: Dependency.require<bool>(key: flagKey)
                  .choose<int>(
                    onTrue: Dependency.require<int>(key: optAKey),
                    onFalse: Dependency.require<int?>(key: nullKey).map(
                      (v) => (v ?? 0) + 123,
                      dispose: (v) => log.add('dispose lazyVal($v)'),
                    ),
                  )
                  .lazy(),
            ),
          ],
        ),
      );
      await child2.initialize();

      final secondLazy = child2.get<Lazy<int>>(key: lazyKey);
      expect(await secondLazy.force(), 123);

      // Withdrawing snapshotted publisher releases lazy owner first.
      await parent2.node<int?>(key: nullKey).dispose();
      expect(log, ['dispose lazyVal(123)', 'dispose nullKey2']);

      // Returning optAKey when flag becomes true reactivates lazy owner.
      await child.dispose();
      await parent.dispose();
      await child2.dispose();
      await parent2.dispose();
    });

    test(
      'Dependency.lazy() tracks completeness for conditionalCollectionKeys',
      () async {
        const setKey = DiSetKey<int>(name: 'items');
        const mapKey = DiMapKey<int>(name: 'entries');
        final gateKey = _k('gate');
        final lazySetKey = TypedIdentityKey<Lazy<Set<int>>>.named('lazySet');
        final lazyMapKey = TypedIdentityKey<Lazy<Map<String, int>>>.named(
          'lazyMap',
        );

        final boot = Scope(
          module: Module(
            components: [Component<int>.value(value: 2, key: gateKey)],
          ),
        );
        final parent = boot.child(
          module: Module(
            components: [
              Component<int>.into(
                key: setKey,
                dependency: Dependency<int>(create: () => 1),
              ),
              Component<int>.into(
                key: setKey,
                dependency: Dependency.require<int>(key: gateKey),
              ),
              Component<int>(
                key: mapKey.entryKey('a'),
                dependency: Dependency<int>(create: () => 10),
              ),
              Component<int>(
                key: mapKey.entryKey('b'),
                dependency: Dependency.require<int>(key: gateKey),
              ),
            ],
          ),
        );
        await parent.initialize();

        final child = parent.child(
          module: Module(
            components: [
              Component<Lazy<Set<int>>>(
                key: lazySetKey,
                dependency: Dependency<bool>(create: () => true)
                    .choose<Set<int>>(
                      onTrue: Dependency.requireSet<int>(key: setKey),
                      onFalse: Dependency<Set<int>>(create: () => const {}),
                    )
                    .lazy(),
              ),
              Component<Lazy<Map<String, int>>>(
                key: lazyMapKey,
                dependency: Dependency<bool>(create: () => true)
                    .choose<Map<String, int>>(
                      onTrue: Dependency.maybeMap<int>(key: mapKey),
                      onFalse: Dependency.requireMap<int>(key: mapKey),
                    )
                    .lazy(),
              ),
            ],
          ),
        );
        await child.initialize();

        // Strict conditional set snapshot is incomplete -> throws.
        final setHolder = child.get<Lazy<Set<int>>>(key: lazySetKey);
        await expectLater(
          setHolder.force(),
          throwsA(
            isA<UnavailableKeyException>().having((e) => e.key, 'key', setKey),
          ),
        );

        // Optional read over the partial map snapshot returns the active entry!
        final mapHolder = child.get<Lazy<Map<String, int>>>(key: lazyMapKey);
        expect(await mapHolder.force(), {'a': 10});

        await boot.dispose();
      },
    );

    test('Dependency.lazy() reactivates owner when dormant conditional '
        'contributor activates', () async {
      const setKey = DiSetKey<int>(name: 'dynSet');
      final gateKey = _k('gate');
      final lazyKey = TypedIdentityKey<Lazy<Set<int>>>.named('lazySet');

      final boot = Scope(
        module: Module(
          components: [Component<int>.value(value: 2, key: gateKey)],
        ),
      );
      final mid = boot.child(
        module: Module(
          components: [
            Component<int>.into(
              key: setKey,
              dependency: Dependency<int>(create: () => 1),
            ),
            Component<int>.into(
              key: setKey,
              dependency: Dependency.require<int>(key: gateKey),
            ),
          ],
        ),
      );
      final leaf = mid.child(
        module: Module(
          components: [
            Component<Lazy<Set<int>>>(
              key: lazyKey,
              dependency: Dependency<bool>(create: () => true)
                  .choose<Set<int>>(
                    onTrue: Dependency.requireSet<int>(key: setKey),
                    onFalse: Dependency<Set<int>>(create: () => const {}),
                  )
                  .lazy(),
            ),
          ],
        ),
      );
      await mid.initialize();
      await leaf.initialize();

      // Contributor 2 is dormant because `boot` is not initialized yet.
      final oldHolder = leaf.get<Lazy<Set<int>>>(key: lazyKey);
      await expectLater(
        oldHolder.force(),
        throwsA(isA<UnavailableKeyException>()),
      );

      // Initializing `boot` activates contributor 2 and reloads `leaf`.
      await boot.initialize();
      final newHolder = leaf.get<Lazy<Set<int>>>(key: lazyKey);
      expect(newHolder, isNot(same(oldHolder)));
      expect(await newHolder.force(), {1, 2});

      await boot.dispose();
    });
  });

  group(
    'Under/Over gating, dormancy, and withdrawal isolation (V-T-RT-LC-045)',
    () {
      test('branch-only conditionalRequires do not throw UndeclaredKeyError or '
          'filter with Module.requiring', () async {
        final flagKey = _flag('flag');
        final absentKey = _k('absentBranchOnly');
        final presentKey = _k('present');
        final outKey = _k('out');

        final comp = Component<int>(
          key: outKey,
          dependency: Dependency.require<bool>(key: flagKey).choose<int>(
            onTrue: Dependency.require<int>(key: absentKey),
            onFalse: Dependency.require<int>(key: presentKey),
          ),
        );
        expect(comp.requires, {flagKey});
        expect(comp.conditionalRequires, {absentKey, presentKey});

        final module = Module(
          components: [
            Component<bool>.value(value: false, key: flagKey),
            Component<int>.value(value: 7, key: presentKey),
            comp,
          ],
        );
        expect(module.requires, isEmpty);
        expect(module.reads, {absentKey});
        expect(module.requiring(keys: {absentKey}).components, isEmpty);
        expect(
          module.withoutRequiring(keys: {absentKey}).components,
          hasLength(3),
        );

        // No UndeclaredKeyError even though absentKey has no publisher.
        final scope = Scope(module: module);
        await scope.initialize();
        expect(scope.get<int>(key: outKey), 7);
        await scope.dispose();
      });

      test(
        'initialize schedules Over reads before conditional readers',
        () async {
          final order = <String>[];
          final flagKey = _flag('flag');
          final lateKey = _k('lateDecl');
          final readerKey = _k('reader');

          final scope = Scope(
            module: Module(
              components: [
                Component<bool>.value(value: true, key: flagKey),
                // Reader declared BEFORE lateDecl in declaration order.
                Component<int>(
                  key: readerKey,
                  dependency: Dependency.require<bool>(key: flagKey)
                      .choose<int>(
                        onTrue: Dependency.require<int>(key: lateKey).map((v) {
                          order.add('reader:$v');
                          return v + 1;
                        }),
                        onFalse: Dependency<int>(create: () => 0),
                      ),
                ),
                Component<int>(
                  key: lateKey,
                  dependency: Dependency<int>(
                    create: () async {
                      await Future<void>.delayed(
                        const Duration(milliseconds: 10),
                      );
                      order.add('lateDecl');
                      return 41;
                    },
                  ),
                ),
              ],
            ),
          );

          await scope.initialize();
          expect(scope.get<int>(key: readerKey), 42);
          expect(order, ['lateDecl', 'reader:41']);
          await scope.dispose();
        },
      );

      test(
        'coreTargetChanged dead-branch isolation ignores active or '
        'late-published unchosen maybe(k) keys and dead-branch withdrawals',
        () async {
          final flagKey = _flag('flag');
          final aKey = _k('activeMaybeInDeadBranch');
          final lateKey = _k('lateMaybeInDeadBranch');
          final deadBranchStrictKey = _k('deadStrict');
          final outKey = _k('out');
          var commits = 0;

          final root = Scope(
            module: Module(
              components: [
                Component<bool>.value(value: false, key: flagKey),
                Component<int>.value(value: 1, key: aKey),
                Component<int>.value(value: 2, key: deadBranchStrictKey),
                Component<int>(
                  key: outKey,
                  dependency: Dependency.require<bool>(key: flagKey)
                      .choose<int>(
                        onTrue: (
                          Dependency.require<int>(key: deadBranchStrictKey),
                          Dependency.maybe<int>(key: aKey),
                          Dependency.maybe<int>(key: lateKey),
                        ).zip.mapN((s, a, l) => s + (a ?? 0) + (l ?? 0)),
                        onFalse: Dependency<int>(
                          create: () {
                            commits++;
                            return 55;
                          },
                        ),
                      ),
                ),
              ],
            ),
          );
          await root.initialize();
          expect(commits, 1);
          expect(root.get<int>(key: outKey), 55);

          // Child publishes lateKey; parent never read it -> 0 reloads.
          final child = root.child(
            module: Module(
              components: [
                Component<int>(
                  key: outKey,
                  dependency: Dependency.require<bool>(key: flagKey)
                      .choose<int>(
                        onTrue: Dependency.maybe<int>(
                          key: lateKey,
                        ).map((v) => v ?? 0),
                        onFalse: Dependency<int>(
                          create: () {
                            commits++;
                            return 99;
                          },
                        ),
                      ),
                ),
                Component<int>.value(value: 88, key: lateKey),
              ],
            ),
          );
          await child.initialize();
          expect(commits, 2); // 1 for root, 1 for child

          // Disposing unchosen strict publisher leaves active outKey untouched.
          await root.node<int>(key: deadBranchStrictKey).dispose();
          await root.node<int>(key: aKey).dispose();
          expect(root.node<int>(key: outKey).isActive, isTrue);
          expect(commits, 2);

          // Unchosen optional key causes no DependencyCycleError.unsettled.
          final cycleSafeRoot = Scope(
            module: Module(
              components: [
                Component<bool>.value(value: false, key: flagKey),
                Component<int>(
                  key: aKey,
                  dependency: Dependency<int>(create: () => 5),
                ),
                Component<int>(
                  key: outKey,
                  dependency: Dependency.require<bool>(key: flagKey)
                      .choose<int>(
                        onTrue: Dependency.maybe<int>(
                          key: aKey,
                        ).map((v) => v ?? 0),
                        onFalse: Dependency<int>(create: () => 10),
                      ),
                ),
              ],
            ),
          );
          await cycleSafeRoot.initialize();
          expect(cycleSafeRoot.get<int>(key: outKey), 10);

          await cycleSafeRoot.dispose();
          await root.dispose();
        },
      );

      test('unsatisfied branch rolls back full episode prefix (zip + outer + '
          'inner) and parks dormant without error', () async {
        final log = <String>[];
        var outerDiscRuns = 0;
        final errors = <DiException>[];
        final optDiscKey = _k('optDisc');
        final innerMissing1 = _k('innerMissing1');
        final innerMissing2 = _k('innerMissing2');
        final outKey = _k('out');

        final dep =
            (
                  Dependency<int>(
                    create: () {
                      log.add('create prefixZip');
                      return 1;
                    },
                    dispose: (_) => log.add('dispose prefixZip'),
                  ),
                  Dependency.maybe<int>(key: optDiscKey).map((v) {
                    outerDiscRuns++;
                    log.add('create outerDisc($v)');
                    return v == null
                        ? const DiLeft<int, int>(10)
                        : const DiRight<int, int>(20);
                  }, dispose: (_) => log.add('dispose outerDisc')),
                ).zip
                .map<DiChoice<int, int>>((r) => r.$2)
                .select(
                  Dependency<FutureOr<int> Function(int)>(
                        create: () {
                          log.add('create outerBranch');
                          return (int x) => x;
                        },
                        dispose: (_) => log.add('dispose outerBranch'),
                      )
                      .map<DiChoice<int, int>>(
                        (fn) => DiLeft<int, int>(fn(0) as int),
                        dispose: (_) => log.add('dispose innerDisc'),
                      )
                      .select(
                        (
                          Dependency.require<int>(key: innerMissing1),
                          Dependency.require<int>(key: innerMissing2),
                        ).zip.mapN(
                          (a, b) =>
                              (int _) => a + b,
                        ),
                      )
                      .map(
                        (v) =>
                            (int _) => v,
                      ),
                );

        final root = Scope(
          module: Module(
            components: [Component<int>(key: outKey, dependency: dep)],
          ),
        );
        root.errors.listen(errors.add);
        await root.initialize();

        // Clean rollback across prefix; parked waiting without exception.
        expect(errors, isEmpty);
        final outNode = root.node<int>(key: outKey);
        expect(outNode.isActive, isFalse);
        expect(outNode.activationException, isNull);
        expect(outNode.state.phase, NodePhase.waiting);
        expect(outNode.missing, [innerMissing1, innerMissing2]);
        expect(log, [
          'create prefixZip',
          'create outerDisc(null)',
          'create outerBranch',
          'dispose innerDisc',
          'dispose outerBranch',
          'dispose outerDisc',
          'dispose prefixZip',
        ]);
        expect(
          () => root.get<int>(key: outKey),
          throwsA(
            isA<UnavailableKeyException>().having(
              (e) => e.failedNodeStates,
              'failedNodeStates',
              isEmpty,
            ),
          ),
        );

        // Unrelated scope mutations do NOT re-run the episode prefix.
        final unrelated = root.child(
          module: Module(
            components: [Component<int>.value(value: 99, key: _k('unrelated'))],
          ),
        );
        await unrelated.initialize();
        await unrelated.dispose();
        expect(outerDiscRuns, 1);

        // Verify unbound `optDiscKey` maybe(k) == null wakes on arrival.
        final optScope = root.child(
          module: Module(
            components: [
              Component<int>.value(value: 1, key: optDiscKey),
              Component<int>(key: _k('childOut'), dependency: dep),
            ],
          ),
        );
        await optScope.initialize();
        expect(optScope.get<int>(key: _k('childOut')), 20);
        await root.dispose();
      });

      test('unbound discriminant maybe(k) == null wakes on key publication and '
          'bound discriminant wakes on withdrawal', () async {
        final modeKey = _k('mode');
        final missingKey = _k('missing');
        final outKey = _k('out');
        var discRuns = 0;

        final boot = Scope(
          module: Module(
            components: [Component<int>.value(value: 1, key: modeKey)],
          ),
        );
        final app = boot.child(
          module: Module(
            components: [
              Component<int>(
                key: outKey,
                dependency: Dependency.maybe<int>(key: modeKey)
                    .map((v) {
                      discRuns++;
                      return v != null;
                    })
                    .choose<int>(
                      // Null mode -> false -> selects missingKey -> parks.
                      // When mode arrives -> true -> selects satisfied branch!
                      onTrue: Dependency<int>(create: () => 200),
                      onFalse: Dependency.require<int>(key: missingKey),
                    ),
              ),
            ],
          ),
        );
        await app.initialize();
        expect(discRuns, 1);
        expect(app.node<int>(key: outKey).state.phase, NodePhase.waiting);
        expect(app.node<int>(key: outKey).missing, [missingKey]);

        // Boot publishes modeKey (null -> active) -> wakes & commits 200!
        await boot.initialize();
        expect(discRuns, 2);
        expect(app.get<int>(key: outKey), 200);

        // Reverse: parked on `mode == true`, then mode withdraws.
        final app2Boot = Scope(
          module: Module(
            components: [Component<int>.value(value: 1, key: modeKey)],
          ),
        );
        await app2Boot.initialize();
        final app2 = app2Boot.child(
          module: Module(
            components: [
              Component<int>(
                key: outKey,
                dependency: Dependency.maybe<int>(key: modeKey)
                    .map((v) => v != null)
                    .choose<int>(
                      onTrue: Dependency.require<int>(key: missingKey),
                      onFalse: Dependency<int>(create: () => 300),
                    ),
              ),
            ],
          ),
        );
        await app2.initialize();
        expect(app2.node<int>(key: outKey).state.phase, NodePhase.waiting);

        await app2Boot.node<int>(key: modeKey).dispose();
        expect(app2.get<int>(key: outKey), 300);

        await app2.dispose();
        await app2Boot.dispose();
        await boot.dispose();
      });

      test('permanently disposing last dormant contributor of missing strict '
          'conditional collection wakes parked node', () async {
        const setKey = DiSetKey<int>(name: 'handlers');
        final gateKey = _k('gate');
        final outKey = _k('out');

        final module = Module(
          components: [
            Component<int>.into(
              key: setKey,
              dependency: Dependency<int>(create: () => 10),
            ),
            Component<int>.into(
              key: setKey,
              dependency: Dependency.require<int>(key: gateKey),
            ),
            Component<int>(
              key: outKey,
              dependency: Dependency<bool>(create: () => true).choose<int>(
                onTrue: Dependency.requireSet<int>(
                  key: setKey,
                ).map((s) => s.fold<int>(0, (a, b) => a + b)),
                onFalse: Dependency<int>(create: () => 0),
              ),
            ),
          ],
        );
        final missingBoot = Scope(
          module: Module(
            components: [Component<int>.value(value: 1, key: gateKey)],
          ),
        );
        final child = missingBoot.child(module: module);
        await child.initialize();
        expect(child.node<int>(key: outKey).state.phase, NodePhase.waiting);
        expect(child.node<int>(key: outKey).missing, [setKey]);

        // Permanently dispose the dormant contributor at index 1.
        await child.nodes[1].dispose();
        expect(child.node<int>(key: outKey).isActive, isTrue);
        expect(child.get<int>(key: outKey), 10);

        await missingBoot.dispose();
      });

      test('rollback dispose failure during unsatisfied branch blocks node and '
          'reports to Scope.errors', () async {
        final errors = <DiException>[];
        final missingKey = _k('missing');
        final outKey = _k('out');

        final boot = Scope(
          module: Module(
            components: [Component<int>.value(value: 1, key: missingKey)],
          ),
        );
        final app = boot.child(
          module: Module(
            components: [
              Component<int>(
                key: outKey,
                dependency:
                    Dependency<bool>(
                      create: () => true,
                      dispose: (_) => throw StateError('rollback dispose boom'),
                    ).choose<int>(
                      onTrue: Dependency.require<int>(key: missingKey),
                      onFalse: Dependency<int>(create: () => 0),
                    ),
              ),
            ],
          ),
        );
        app.errors.listen(errors.add);
        await app.initialize();
        await _pump();

        expect(app.node<int>(key: outKey).state.phase, NodePhase.disposeFailed);
        expect(errors.whereType<DisposeException>(), hasLength(1));

        // Blocked node does not automatically retry when missingKey arrives.
        await boot.initialize();
        expect(app.node<int>(key: outKey).isActive, isFalse);

        await boot.dispose();
      });

      test(
        'withdrawing unchosen Over key in flight cancels activation',
        () async {
          final started = Completer<void>();
          final gate = Completer<bool>();
          final overKey = _k('overBranchKey');
          final outKey = _k('out');
          var discRuns = 0;
          late CancelToken firstToken;

          final root = Scope(
            module: Module(
              components: [Component<int>.value(value: 7, key: overKey)],
            ),
          );
          await root.initialize();

          final child = root.child(
            module: Module(
              components: [
                Component<int>(
                  key: outKey,
                  dependency: Dependency.cancellation()
                      .map<bool>((token) async {
                        discRuns++;
                        if (discRuns == 1) {
                          firstToken = token;
                          started.complete();
                          return gate.future;
                        }
                        return false;
                      })
                      .choose<int>(
                        onTrue: Dependency.require<int>(key: overKey),
                        onFalse: Dependency<int>(create: () => 42),
                      ),
                ),
              ],
            ),
          );

          final initFuture = child.initialize();
          await started.future;
          expect(firstToken.isCancelled, isFalse);

          // Disposing overKey while discriminant suspends cancels `outKey`.
          final disposeOver = root.node<int>(key: overKey).dispose();
          expect(firstToken.isCancelled, isTrue);
          gate.complete(false);

          await initFuture;
          await disposeOver;
          // After withdrawal finishes, outKey activates cleanly with 42.
          expect(child.get<int>(key: outKey), 42);
          await root.dispose();
        },
      );
    },
  );
}
