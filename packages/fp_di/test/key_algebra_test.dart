import 'package:fp_di/fp_di.dart';
import 'package:fp_di/tooling.dart';
import 'package:test/test.dart';

class _Logger {
  final List<String> entries = <String>[];
}

class _Endpoint {
  const _Endpoint(this.url);

  final String url;
}

class _Client {
  _Client(this.endpoint, this.logger, {this.onDispose});

  final _Endpoint endpoint;
  final _Logger logger;
  final void Function()? onDispose;

  void close() => onDispose?.call();
}

class _LazyCache {
  const _LazyCache(this.client);

  final _Client client;
}

void main() {
  const payments = ValueIdentityKey<String>('payments');
  const analytics = ValueIdentityKey<String>('analytics');
  const region = ValueIdentityKey<String>('us');
  const env = ValueIdentityKey<String>('prod');

  group('DiCollectionKey generalization and closure (P0/P2)', () {
    test('DiSetKey.key and DiMapKey.key support any IdentityKey qualifier', () {
      const namedSet = DiSetKey<int>(name: 'tags');
      const keySet = DiSetKey<int>.key(key: ValueIdentityKey<String>('tags'));
      const namedMap = DiMapKey<String>(name: 'routes');
      const keyMap = DiMapKey<String>.key(
        key: ValueIdentityKey<String>('routes'),
      );

      expect(keySet, namedSet);
      expect(keySet.hashCode, namedSet.hashCode);
      expect(keySet.name, 'tags');
      expect('$keySet', 'DiSetKey<int>(tags)');

      expect(keyMap, namedMap);
      expect(keyMap.hashCode, namedMap.hashCode);
      expect(keyMap.name, 'routes');
      expect('$keyMap', 'DiMapKey<String>(routes)');

      final unique = UniqueIdentityKey('tenant');
      final tenantSet = DiSetKey<int>.key(key: payments / unique);
      final tenantMap = DiMapKey<String>.key(key: payments / unique);
      expect(tenantSet.name, isNull);
      expect(tenantMap.name, isNull);
      expect(tenantSet, DiSetKey<int>.key(key: payments / unique));
      expect(
        tenantSet,
        isNot(DiSetKey<int>.key(key: payments / UniqueIdentityKey('tenant'))),
      );
      expect(tenantSet, isNot(tenantMap));
      expect(
        tenantSet,
        isNot(TypedIdentityKey<DiCollectionKey<int>>(payments / unique)),
      );
    });

    test(
      'DiSetKey, DiMapKey, and DiMapEntryKey are closed under under/scoped',
      () {
        const baseSet = DiSetKey<int>(name: 'items');
        const baseMap = DiMapKey<String>(name: 'endpoints');
        final baseEntry = baseMap.entryKey('primary');

        expect(identical(baseSet.under(IdentityKey.root), baseSet), isTrue);
        expect(identical(baseSet.scoped(IdentityKey.root), baseSet), isTrue);
        expect(identical(baseMap.under(IdentityKey.root), baseMap), isTrue);
        expect(identical(baseMap.scoped(IdentityKey.root), baseMap), isTrue);
        expect(identical(baseEntry.under(IdentityKey.root), baseEntry), isTrue);
        expect(
          identical(baseEntry.scoped(IdentityKey.root), baseEntry),
          isTrue,
        );

        final DiSetKey<int> scopedSet = baseSet.under(payments).scoped(env);
        final DiMapKey<String> scopedMap = baseMap.under(payments).scoped(env);
        final DiMapEntryKey<String> scopedEntry = baseEntry
            .under(payments)
            .scoped(env);

        // Associativity & bimodule laws.
        expect(
          baseSet.under(region).under(payments),
          baseSet.under(payments / region),
        );
        expect(
          baseSet.scoped(region).scoped(env),
          baseSet.scoped(region / env),
        );
        expect(scopedSet, baseSet.scoped(env).under(payments));

        expect(
          baseMap.under(region).under(payments),
          baseMap.under(payments / region),
        );
        expect(
          baseMap.scoped(region).scoped(env),
          baseMap.scoped(region / env),
        );
        expect(scopedMap, baseMap.scoped(env).under(payments));

        // DiMapEntryKey naturality with respect to mapKey.entryKey(id).
        expect(
          baseEntry.under(payments),
          baseMap.under(payments).entryKey('primary'),
        );
        expect(baseEntry.scoped(env), baseMap.scoped(env).entryKey('primary'));
        expect(scopedEntry, scopedMap.entryKey('primary'));
        expect(
          baseEntry.under(region).under(payments),
          baseEntry.under(payments / region),
        );
        expect(
          baseEntry.scoped(region).scoped(env),
          baseEntry.scoped(region / env),
        );
        expect(scopedEntry, baseEntry.scoped(env).under(payments));
      },
    );

    test('rejects collection keys passed as plain keys fail-fast', () async {
      const setKey = DiSetKey<int>(name: 's');
      const mapKey = DiMapKey<String>(name: 'm');

      expect(() => Dependency.require(key: setKey), throwsArgumentError);
      expect(() => Dependency.require(key: mapKey), throwsArgumentError);
      expect(() => Dependency.maybe(key: setKey), throwsArgumentError);
      expect(() => Dependency.maybe(key: mapKey), throwsArgumentError);
      expect(
        () => Dependency.require2<DiCollectionKey<int>, int>(key1: setKey),
        throwsArgumentError,
      );
      expect(
        () => Dependency1<DiCollectionKey<int>, int>(
          key1: setKey,
          create: (_) => 1,
        ),
        throwsArgumentError,
      );
      expect(
        () => Dependency2<DiCollectionKey<String>, int, int>(
          key1: mapKey,
          create: (_, _) => 1,
        ),
        throwsArgumentError,
      );

      final mod = Module(
        components: [
          Component<int>.value(
            value: 1,
            key: const TypedIdentityKey<int>.named('x'),
          ),
        ],
      );
      expect(() => mod.without(key: setKey), throwsArgumentError);
      expect(
        () => mod.replacing<DiCollectionKey<int>>(
          key: setKey,
          component: Component<DiCollectionKey<int>>.value(
            value: setKey,
            key: const TypedIdentityKey<DiCollectionKey<int>>.named('other'),
          ),
        ),
        throwsArgumentError,
      );

      final scope = Scope(module: mod);
      await scope.initialize();
      expect(() => scope.get(key: setKey), throwsArgumentError);
      expect(() => scope.node(key: mapKey), throwsArgumentError);
      await scope.dispose();
    });
  });

  group('DiIdentityKey.isUnder and Module prefix filtering (P2)', () {
    test('isUnder respects segment boundaries and DI key types', () {
      final payKey = TypedIdentityKey<_Endpoint>(payments / region);
      const partialPrefix = ValueIdentityKey<String>('pay');
      final setKey = const DiSetKey<int>(name: 'items').under(payments);
      final mapKey = const DiMapKey<String>(name: 'routes').under(payments);
      final entryKey = mapKey.entryKey('home');

      expect(payKey.isUnder(payments), isTrue);
      expect(payKey.isUnder(payments / region), isTrue);
      expect(payKey.isUnder(partialPrefix), isFalse);
      expect(payKey.isUnder(analytics), isFalse);
      expect(payKey.isUnder(IdentityKey.root), isTrue);

      expect(setKey.isUnder(payments), isTrue);
      expect(mapKey.isUnder(payments), isTrue);
      expect(entryKey.isUnder(payments), isTrue);
      expect(entryKey.isUnder(analytics), isFalse);

      expect(payments.isUnder(payments), isTrue);
      expect((payments / region).isUnder(payments), isTrue);
      expect(const TypedIdentityKey<int>().isUnder(payments), isFalse);
      expect(const TypedIdentityKey<int>().isUnder(IdentityKey.root), isTrue);
    });

    test('Module.wherePrefix and withoutPrefix preserve order, origins, and '
        'debugLabel', () {
      const tags = DiSetKey<String>(name: 'tags');
      const routes = DiMapKey<String>(name: 'routes');

      final payMod = Module(
        debugLabel: 'pay',
        components: [
          Component<_Endpoint>.value(
            value: const _Endpoint('pay'),
            key: const TypedIdentityKey<_Endpoint>().under(payments),
          ),
          Component<String>.into(
            key: tags.under(payments),
            dependency: Dependency(create: () => 'p-tag'),
          ),
          Component<String>.value(
            value: '/pay',
            key: routes.under(payments).entryKey('root'),
          ),
        ],
      );
      final sharedMod = Module(
        debugLabel: 'shared',
        components: [
          Component<_Logger>.value(value: _Logger()),
          Component<int>.effect(dependency: Dependency(create: () => 0)),
        ],
      );

      final combined = Module.all(
        debugLabel: 'app',
        modules: [payMod, sharedMod],
      );

      final onlyPay = combined.wherePrefix(payments);
      expect(onlyPay.debugLabel, 'app');
      expect(onlyPay.origins, ['pay', 'pay', 'pay']);
      expect(onlyPay.components, hasLength(3));
      expect(onlyPay.contributes, {tags.under(payments): 1});

      final withoutPay = combined.withoutPrefix(payments);
      expect(withoutPay.debugLabel, 'app');
      expect(withoutPay.origins, ['shared', 'shared']);
      expect(withoutPay.publishes, {const TypedIdentityKey<_Logger>()});
      expect(withoutPay.components, hasLength(2));
    });
  });

  group('Dependency, Component, and Module under/scoped lifting (P1)', () {
    test('Dependency.under remaps every step and filters with where', () async {
      const k1 = TypedIdentityKey<int>.named('a');
      const k2 = TypedIdentityKey<String>.named('b');
      const k3 = TypedIdentityKey<double>.named('c');
      const optK = TypedIdentityKey<bool>.named('flag');
      const leftK = TypedIdentityKey<String>.named('left');
      const rightK = TypedIdentityKey<String>.named('right');
      const fallbackK = TypedIdentityKey<String>.named('fallback');
      const setK = DiSetKey<int>(name: 'set');
      const mapK = DiMapKey<int>(name: 'map');

      final leaf = Dependency<int>(create: () => 1);
      final cancel = Dependency.cancellation();
      expect(identical(leaf.under(payments), leaf), isTrue);
      expect(identical(cancel.under(payments), cancel), isTrue);
      expect(
        identical(
          Dependency.require(key: k1).under(IdentityKey.root),
          Dependency.require(key: k1),
        ),
        isFalse,
      );

      final baseReq = Dependency.require(key: k1);
      expect(identical(baseReq.under(IdentityKey.root), baseReq), isTrue);
      expect(identical(baseReq.scoped(IdentityKey.root), baseReq), isTrue);

      // Composite covering Read, Maybe, ReadSet, ReadMap, ReadAll,
      // ReadAllMap, Map, Zip, ZipMap2, ZipAll, Lazy, Select/Branch.
      final dReadAll = Dependency.require3<int, String, double>(
        key1: k1,
        key2: k2,
        key3: k3,
      );
      final dReadAllMap = Dependency2<int, String, String>(
        key1: k1,
        key2: k2,
        create: (a, b) => '$a:$b',
      );
      final dZipRaw3 = (
        Dependency.require<int>(key: k1),
        Dependency.require<String>(key: k2),
        Dependency.maybe<bool>(key: optK),
      ).zip;
      final dZipFused3 = dZipRaw3.mapN((a, b, f) => '$a:$b:$f');
      final dZip2 = (
        Dependency.require<int>(key: k1),
        Dependency.requireSet<int>(key: setK),
      ).zip;
      final dZipMap2 = (
        Dependency.maybeSet<int>(key: setK),
        Dependency.requireMap<int>(key: mapK),
      ).zip.mapN((s, m) => '${s.length}:${m.length}');
      final dLazy = Dependency.require<int>(key: k1).lazy();
      final dChoose = Dependency.maybe<bool>(key: optK)
          .orElse(Dependency(create: () => false))
          .choose<String>(
            onTrue: Dependency.require<String>(key: leftK),
            onFalse: Dependency.require<String>(key: rightK),
          );
      final dWhen = Dependency.maybe<bool>(key: optK)
          .orElse(Dependency(create: () => false))
          .when<String>(Dependency.require<String>(key: fallbackK));
      final dOptMap = Dependency.maybeMap<int>(key: mapK);

      final combined = (
        dReadAll,
        dReadAllMap,
        dZipFused3,
        dZip2,
        dZipMap2,
        dLazy,
        dChoose,
        (
          dWhen,
          dOptMap,
          Dependency.cancellation(),
        ).zip.mapN((w, m, _) => '$w:${m.length}'),
      ).zip;

      final filtered = combined.under(payments, where: (k) => k != k2);

      expect(filtered.requires, {
        k1.under(payments),
        k2, // excluded by where
        k3.under(payments),
      });
      expect(filtered.optional, {optK.under(payments)});
      expect(filtered.conditionalRequires, {
        leftK.under(payments),
        rightK.under(payments),
        fallbackK.under(payments),
      });
      expect(filtered.collectionKeys, {
        setK.under(payments),
        mapK.under(payments),
      });
      expect(filtered.optionalCollectionKeys, {
        setK.under(payments),
        mapK.under(payments),
      });

      final scoped = Dependency.require<int>(
        key: k1,
      ).scoped(region).scoped(env);
      expect(scoped.requires, {k1.scoped(region / env)});

      // Verify ReadAllStep/ReadAllMapStep also run with remapped keys end-to-end.
      final runtimeCombined = (
        Dependency.require3<int, String, double>(key1: k1, key2: k2, key3: k3),
        Dependency2<int, String, String>(
          key1: k1,
          key2: k2,
          create: (a, b) => '$a+$b',
        ),
        (
          Dependency.require<int>(key: k1),
          Dependency.require<String>(key: k2),
        ).zip.mapN((a, b) => '$a*$b'),
      ).zip.under(payments);

      final scope = Scope(
        module: Module(
          components: [
            Component<int>.value(value: 7, key: k1.under(payments)),
            Component<String>.value(value: 'ok', key: k2.under(payments)),
            Component<double>.value(value: 2.5, key: k3.under(payments)),
            Component<String>(
              key: const TypedIdentityKey<String>.named('out').under(payments),
              dependency: runtimeCombined.map(
                (r) => '${r.$1.$1}-${r.$1.$2}-${r.$1.$3}|${r.$2}|${r.$3}',
              ),
            ),
          ],
        ),
      );
      await scope.initialize();
      expect(
        scope.get<String>(
          key: const TypedIdentityKey<String>.named('out').under(payments),
        ),
        '7-ok-2.5|7+ok|7*ok',
      );
      await scope.dispose();
    });

    test('Module.under satisfies identity, associativity, bimodule, and + '
        'homomorphism', () {
      const mSet = DiSetKey<int>(name: 'mset');
      final m = Module(
        debugLabel: 'feature',
        components: [
          Component<int>.value(
            value: 1,
            key: const TypedIdentityKey<int>.named('port'),
          ),
          Component<String>(
            key: const TypedIdentityKey<String>.named('url'),
            dependency: Dependency1<int, String>(
              key1: const TypedIdentityKey<int>.named('port'),
              create: (p) => 'http://$p',
            ),
          ),
          Component<int>.into(
            key: mSet,
            dependency: Dependency.require<int>(
              key: const TypedIdentityKey<int>.named('port'),
            ),
          ),
        ],
      );

      final valComp = Component<_Endpoint>.value(value: const _Endpoint('v'));
      expect(identical(valComp.under(IdentityKey.root), valComp), isTrue);
      expect(
        valComp.under(payments).key,
        const TypedIdentityKey<_Endpoint>().under(payments),
      );
      expect(
        valComp.scoped(env).key,
        const TypedIdentityKey<_Endpoint>().scoped(env),
      );
      final effectComp = Component<int>.effect(
        dependency: Dependency.require<int>(
          key: const TypedIdentityKey<int>.named('port'),
        ),
      );
      expect(effectComp.under(payments).requires, {
        const TypedIdentityKey<int>.named('port').under(payments),
      });

      expect(identical(m.under(IdentityKey.root), m), isTrue);
      expect(identical(m.scoped(IdentityKey.root), m), isTrue);

      final nested = m.under(region).under(payments);
      final fused = m.under(payments / region);
      expect(nested.publishes, fused.publishes);
      expect(nested.requires, fused.requires);
      expect(nested.reads, fused.reads);
      expect(nested.contributes, fused.contributes);
      expect(nested.debugLabel, 'feature');
      expect(nested.origins, m.origins);

      final biLeft = m.under(payments).scoped(env);
      final biRight = m.scoped(env).under(payments);
      expect(biLeft.publishes, biRight.publishes);
      expect(biLeft.reads, biRight.reads);
      expect(biLeft.contributes, biRight.contributes);

      final m2 = Module(
        debugLabel: 'extra',
        components: [
          Component<bool>.value(
            value: true,
            key: const TypedIdentityKey<bool>.named('flag'),
          ),
        ],
      );
      final homLeft = (m + m2).under(payments);
      final homRight = m.under(payments) + m2.under(payments);
      expect(homLeft.publishes, homRight.publishes);
      expect(homLeft.reads, homRight.reads);
      expect(homLeft.contributes, homRight.contributes);
      expect(homLeft.origins, homRight.origins);
    });

    test('multi-instance feature modules share external dependencies with '
        'localOnly', () async {
      final disposed = <String>[];
      const handlers = DiSetKey<String>(name: 'handlers');
      const endpoints = DiMapKey<_Endpoint>(name: 'endpoints');
      const flagKey = TypedIdentityKey<bool>.named('useV2');

      Module featureTemplate(String baseUrl, {required bool useV2}) => Module(
        debugLabel: 'feature',
        components: [
          Component<bool>.value(value: useV2, key: flagKey),
          Component<_Endpoint>.value(
            value: _Endpoint('$baseUrl/v1'),
            key: endpoints.entryKey('v1'),
          ),
          Component<_Endpoint>.value(
            value: _Endpoint('$baseUrl/v2'),
            key: endpoints.entryKey('v2'),
          ),
          Component<String>.into(
            key: handlers,
            dependency: Dependency.require<_Client>().map(
              (c) => c.endpoint.url,
            ),
          ),
          Component<_Client>(
            dependency:
                (
                  Dependency.require<bool>(key: flagKey).choose<_Endpoint>(
                    onTrue: Dependency.require<_Endpoint>(
                      key: endpoints.entryKey('v2'),
                    ),
                    onFalse: Dependency.require<_Endpoint>(
                      key: endpoints.entryKey('v1'),
                    ),
                  ),
                  Dependency.require<
                    _Logger
                  >(), // External: preserved by localOnly
                ).zip.mapN((endpoint, logger) {
                  logger.entries.add('open:${endpoint.url}');
                  return _Client(
                    endpoint,
                    logger,
                    onDispose: () => disposed.add(endpoint.url),
                  );
                }, dispose: (client) => client.close()),
          ),
          Component<Lazy<_LazyCache>>(
            dependency: Dependency.require<_Client>()
                .map((client) => _LazyCache(client))
                .lazy(),
          ),
          Component<List<String>>(
            key: const TypedIdentityKey<List<String>>.named('snapshot'),
            dependency: (
              Dependency.requireSet<String>(key: handlers),
              Dependency.requireMap<_Endpoint>(key: endpoints),
            ).zip.mapN((h, e) => <String>[...h, 'map:${e.length}']),
          ),
        ],
      );

      final logger = _Logger();
      final appModule =
          Module(
            debugLabel: 'base',
            components: [Component<_Logger>.value(value: logger)],
          ) +
          featureTemplate(
            'https://pay.example',
            useV2: true,
          ).under(payments, localOnly: true) +
          featureTemplate(
            'https://analytics.example',
            useV2: false,
          ).under(analytics, localOnly: true);

      final graph = DiShapeGraph.of(appModule);
      expect(graph.undeclared, isEmpty);
      expect(graph.duplicates, isEmpty);
      expect(graph.cycles, isEmpty);

      final scope = Scope(module: appModule);
      await scope.initialize();

      final payClient = scope.get<_Client>(
        key: const TypedIdentityKey<_Client>().under(payments),
      );
      final analyticsClient = scope.get<_Client>(
        key: const TypedIdentityKey<_Client>().under(analytics),
      );
      expect(payClient.endpoint.url, 'https://pay.example/v2');
      expect(analyticsClient.endpoint.url, 'https://analytics.example/v1');
      expect(identical(payClient.logger, logger), isTrue);
      expect(identical(analyticsClient.logger, logger), isTrue);
      expect(
        logger.entries,
        containsAll(<String>[
          'open:https://pay.example/v2',
          'open:https://analytics.example/v1',
        ]),
      );

      final payLazy = scope.get<Lazy<_LazyCache>>(
        key: const TypedIdentityKey<Lazy<_LazyCache>>().under(payments),
      );
      final cache = await payLazy.force();
      expect(identical(cache.client, payClient), isTrue);

      expect(
        scope.get<List<String>>(
          key: const TypedIdentityKey<List<String>>.named(
            'snapshot',
          ).under(payments),
        ),
        ['https://pay.example/v2', 'map:2'],
      );
      expect(
        scope.get<List<String>>(
          key: const TypedIdentityKey<List<String>>.named(
            'snapshot',
          ).under(analytics),
        ),
        ['https://analytics.example/v1', 'map:2'],
      );

      await scope.dispose();
      expect(
        disposed,
        containsAll(<String>[
          'https://pay.example/v2',
          'https://analytics.example/v1',
        ]),
      );
    });
  });

  group('Algebraic review regressions (#1-#10)', () {
    test(
      '#1 eager snapshot semantics on ReadAll/ReadAllMap & mapN parity',
      () async {
        const k1 = TypedIdentityKey<int>.named('a');
        const k2 = TypedIdentityKey<String>.named('b');
        final selected = <IdentityKey>{k1};

        final depReq = Dependency.require2<int, String>(
          key1: k1,
          key2: k2,
        ).under(payments, where: selected.contains);
        final depFused = Dependency2<int, String, String>(
          key1: k1,
          key2: k2,
          create: (a, b) => '$a:$b',
        ).under(payments, where: selected.contains);
        final depMapN = Dependency.require2<int, String>(
          key1: k1,
          key2: k2,
        ).under(payments, where: selected.contains).mapN((a, b) => '$a:$b');
        final chainedReq = Dependency.require2<int, String>(
          key1: k1,
          key2: k2,
        ).under(region).under(payments);

        // Mutating the predicate's backing set afterwards must not affect runs.
        selected.clear();

        final scope = Scope(
          module: Module(
            components: [
              Component<int>.value(value: 10, key: k1.under(payments)),
              Component<String>.value(value: 'raw', key: k2),
              Component<int>.value(value: 99, key: k1.under(payments / region)),
              Component<String>.value(
                value: 'deep',
                key: k2.under(payments / region),
              ),
              Component<String>(
                key: const TypedIdentityKey<String>.named('r1'),
                dependency: depReq.map((t) => '${t.$1}:${t.$2}'),
              ),
              Component<String>(
                key: const TypedIdentityKey<String>.named('r2'),
                dependency: depFused,
              ),
              Component<String>(
                key: const TypedIdentityKey<String>.named('r3'),
                dependency: depMapN,
              ),
              Component<String>(
                key: const TypedIdentityKey<String>.named('r4'),
                dependency: chainedReq.map((t) => '${t.$1}:${t.$2}'),
              ),
            ],
          ),
        );
        await scope.initialize();
        expect(
          scope.get<String>(key: const TypedIdentityKey<String>.named('r1')),
          '10:raw',
        );
        expect(
          scope.get<String>(key: const TypedIdentityKey<String>.named('r2')),
          '10:raw',
        );
        expect(
          scope.get<String>(key: const TypedIdentityKey<String>.named('r3')),
          '10:raw',
        );
        expect(
          scope.get<String>(key: const TypedIdentityKey<String>.named('r4')),
          '99:deep',
        );
        await scope.dispose();
      },
    );

    test(
      '#2 Scope.maybeGet, findNode, getWhenAvailable reject DiCollectionKey',
      () async {
        const setKey = DiSetKey<int>(name: 's');
        const mapKey = DiMapKey<String>(name: 'm');
        final scope = Scope(
          module: Module(
            components: [
              Component<int>.into(
                key: setKey,
                dependency: Dependency(create: () => 1),
              ),
            ],
          ),
        );
        await scope.initialize();
        expect(() => scope.maybeGet(key: setKey), throwsArgumentError);
        expect(() => scope.maybeGet(key: mapKey), throwsArgumentError);
        expect(() => scope.findNode(key: setKey), throwsArgumentError);
        expect(() => scope.findNode(key: mapKey), throwsArgumentError);
        expect(() => scope.getWhenAvailable(key: setKey), throwsArgumentError);
        expect(() => scope.getWhenAvailable(key: mapKey), throwsArgumentError);
        await scope.dispose();
      },
    );

    test(
      '#3 isUnder is reflexive and relates DiMapEntryKey to its DiMapKey',
      () {
        const port = TypedIdentityKey<int>.named('port');
        const tags = DiSetKey<int>(name: 'tags');
        const routes = DiMapKey<String>(name: 'routes');
        final home = routes.entryKey('home');

        expect(port.isUnder(port), isTrue);
        expect(tags.isUnder(tags), isTrue);
        expect(routes.isUnder(routes), isTrue);
        expect(home.isUnder(home), isTrue);
        expect(home.isUnder(routes), isTrue);
        expect(home.under(payments).isUnder(routes.under(payments)), isTrue);
        expect(home.isUnder(const DiMapKey<String>(name: 'other')), isFalse);

        final mod = Module(
          components: [
            Component<int>.value(value: 8080, key: port),
            Component<int>.into(
              key: tags,
              dependency: Dependency(create: () => 1),
            ),
            Component<String>.value(value: '/', key: home),
          ],
        );
        expect(mod.wherePrefix(routes).publishes, {home});
        expect(mod.wherePrefix(tags).contributes, {tags: 1});
        expect(mod.wherePrefix(port).publishes, {port});
      },
    );

    test(
      '#4 localOnly preserves self-reads of ancestors across child scopes',
      () async {
        const items = DiSetKey<String>(name: 'items');
        const entries = DiMapKey<String>(name: 'entries');
        const clientKey = TypedIdentityKey<_Endpoint>.named('endpoint');

        final parent = Scope(
          module: Module(
            components: [
              Component<_Endpoint>.value(
                value: const _Endpoint('base'),
                key: clientKey,
              ),
              Component<String>.into(
                key: items,
                dependency: Dependency(create: () => 'parent-item'),
              ),
              Component<String>.value(
                value: 'parent-entry',
                key: entries.entryKey('p'),
              ),
            ],
          ),
        );
        await parent.initialize();

        final childTemplate = Module(
          components: [
            // Publishes `endpoint` while decorating ancestor's `endpoint`.
            Component<_Endpoint>(
              key: clientKey,
              dependency: Dependency.require<_Endpoint>(
                key: clientKey,
              ).map((base) => _Endpoint('${base.url}+pay')),
            ),
            // Sole set contributor reading its own set key (ancestor items).
            Component<String>.into(
              key: items,
              dependency: Dependency.requireSet<String>(
                key: items,
              ).map((s) => s.join(',')),
            ),
            // Sole map entry reading its own map key (gets ancestor entries).
            Component<String>(
              key: entries.entryKey('c'),
              dependency: Dependency.requireMap<String>(
                key: entries,
              ).map((m) => m['p'] ?? 'none'),
            ),
          ],
        );

        final child = parent.child(
          module: childTemplate.under(payments, localOnly: true),
        );
        await child.initialize();
        expect(
          child.get<_Endpoint>(key: clientKey.under(payments)).url,
          'base+pay',
        );
        expect(
          child.get<String>(key: entries.under(payments).entryKey('c')),
          'parent-entry',
        );
        await child.dispose();
        await parent.dispose();
      },
    );

    test(
      '#6-#10 congruence, where filter, 5000-chain, sharing, and JSON',
      () async {
        // #6 ValueIdentityKey<Object?> congruence
        const setA = DiSetKey<int>(name: 'tags');
        const setB = DiSetKey<int>.key(key: ValueIdentityKey<Object?>('tags'));
        expect(setA, setB);
        expect(setB.name, 'tags');
        expect('$setB', '$setA');

        // #7 Keep DiMapKey + entries together with !k.isUnder(map)
        const routes = DiMapKey<String>(name: 'routes');
        const helper = TypedIdentityKey<int>.named('helper');
        final routeMod = Module(
          components: [
            Component<int>.value(value: 1, key: helper),
            Component<String>.value(value: '/', key: routes.entryKey('root')),
            Component<String>(
              key: const TypedIdentityKey<String>.named('summary'),
              dependency: (
                Dependency.require<int>(key: helper),
                Dependency.requireMap<String>(key: routes),
              ).zip.mapN((h, m) => '$h:${m.length}'),
            ),
          ],
        );
        final mapped = routeMod.under(
          payments,
          where: (k) => !k.isUnder(routes),
        );
        expect(mapped.publishes, {
          helper.under(payments),
          routes.entryKey('root'),
          const TypedIdentityKey<String>.named('summary').under(payments),
        });

        // #8 Deep chain does not overflow stack on under/scoped
        var chain = Dependency.require<int>(
          key: const TypedIdentityKey<int>.named('seed'),
        );
        for (var i = 0; i < 5000; i++) {
          chain = chain.map((v) => v + 1);
        }
        final remappedChain = chain.under(payments);
        expect(remappedChain.requires, {
          const TypedIdentityKey<int>.named('seed').under(payments),
        });

        // #9 Module.under returns identical `this` when no member changes
        expect(
          identical(routeMod.under(payments, where: (_) => false), routeMod),
          isTrue,
        );

        // #10 ShapeGraph JSON preserves colliding DiSetKey labels
        final tenantA = DiSetKey<int>.key(key: UniqueIdentityKey('tenant'));
        final tenantB = DiSetKey<int>.key(key: UniqueIdentityKey('tenant'));
        final collisionMod = Module(
          components: [
            Component<int>.into(
              key: tenantA,
              dependency: Dependency(create: () => 1),
            ),
            Component<int>.into(
              key: tenantB,
              dependency: Dependency(create: () => 2),
            ),
          ],
        );
        final contributesJson =
            DiShapeGraph.of(collisionMod).toJsonObject()['contributes']
                as Map<String, Object?>;
        expect(contributesJson, hasLength(2));

        // Parked selective branch wakeup after .under(payments)
        const flagKey = TypedIdentityKey<bool>.named('flag');
        const optKey = TypedIdentityKey<String>.named('branchVal');
        final selRoot = Scope(
          module: Module(
            components: [Component<bool>.value(value: true, key: flagKey)],
          ).under(payments),
        );
        await selRoot.initialize();
        final branchParent = selRoot.child(
          module: Module(
            components: [Component<String>.value(value: 'ok', key: optKey)],
          ).under(payments),
        );
        final gatedBranch = branchParent.child(
          module: Module(
            components: [
              Component<String?>(
                key: const TypedIdentityKey<String?>.named('out'),
                dependency: Dependency.require<bool>(
                  key: flagKey,
                ).when<String>(Dependency.require<String>(key: optKey)),
              ),
            ],
          ).under(payments),
        );
        await gatedBranch.initialize();
        expect(
          gatedBranch
              .findNode<String?>(
                key: const TypedIdentityKey<String?>.named(
                  'out',
                ).under(payments),
              )
              ?.missing,
          [optKey.under(payments)],
        );
        await branchParent.initialize();
        expect(
          gatedBranch.get<String?>(
            key: const TypedIdentityKey<String?>.named('out').under(payments),
          ),
          'ok',
        );
        await selRoot.dispose();
      },
    );
  });
}
