import 'dart:async';

import 'package:fp_di/contract.dart' as contract;
import 'package:fp_di/fp_di.dart';
import 'package:test/test.dart';

void main() {
  group('package:fp_di/contract.dart pure contracts', () {
    test('public NodeState and ScopeState constructors create defensive '
        'immutable snapshots', () {
      final sourceMissing = <contract.IdentityKey>[
        const contract.TypedIdentityKey<int>.named('missing'),
      ];
      final nodeState = contract.NodeState(
        id: 1,
        label: 'worker',
        key: const contract.TypedIdentityKey<String>.named('worker'),
        phase: contract.NodePhase.waiting,
        missing: sourceMissing,
        commits: 2,
      );
      sourceMissing.clear();
      expect(nodeState.missing, [
        const contract.TypedIdentityKey<int>.named('missing'),
      ]);
      expect(
        () => nodeState.missing.add(const contract.TypedIdentityKey<int>()),
        throwsA(isA<UnsupportedError>()),
      );

      final sourceNodes = <contract.NodeState>[nodeState];
      final sourceChildren = <contract.ScopeState>[
        contract.ScopeState(phase: contract.ScopePhase.declared),
      ];
      final scopeState = contract.ScopeState(
        phase: contract.ScopePhase.initialized,
        nodeStates: sourceNodes,
        childStates: sourceChildren,
      );
      sourceNodes.clear();
      sourceChildren.clear();
      expect(scopeState.nodeStates, [nodeState]);
      expect(scopeState.childStates, hasLength(1));
      expect(
        () => scopeState.nodeStates.add(nodeState),
        throwsA(isA<UnsupportedError>()),
      );

      final updatedNode = contract.NodeState(
        id: 1,
        label: 'worker',
        key: const contract.TypedIdentityKey<String>.named('worker'),
        phase: contract.NodePhase.active,
        commits: 3,
      );
      final updatedScope = contract.ScopeState(
        phase: contract.ScopePhase.initialized,
        nodeStates: [updatedNode],
        childStates: const [],
      );
      expect(updatedScope.changedSince(scopeState), [(nodeState, updatedNode)]);
    });

    test('standalone FakeScope, FakeComponentNode, and FakeDisposeHold satisfy '
        'contract types', () async {
      const greetingKey = contract.TypedIdentityKey<String>.named('greeting');
      final fake = _FakeScope({greetingKey: 'hello'});
      expect(fake.isInitialized, isFalse);

      final initialized = await fake.initialize();
      expect(identical(initialized, fake), isTrue);
      expect(fake.isInitialized, isTrue);
      expect(fake.get<String>(key: greetingKey), 'hello');
      expect(fake.maybeGet<int>(), isNull);
      expect(await fake.getWhenAvailable<String>(key: greetingKey), 'hello');

      final node = fake.node<String>(key: greetingKey);
      expect(node.isActive, isTrue);
      expect(node.value, 'hello');
      expect(await node.whenActive, 'hello');
      expect(fake.findNode<String>(key: greetingKey), isNotNull);

      final hold = fake.disposeHold(debugLabel: 'route');
      expect(fake.openHolds, hasLength(1));
      hold.close();
      expect(fake.openHolds, isEmpty);

      await fake.dispose();
      expect(fake.isDisposed, isTrue);
    });
  });

  group('ScopeBase and ComponentNodeBase OOP overriding', () {
    test(
      'initialize returns wrapper identity and propagates failures',
      () async {
        const key = TypedIdentityKey<int>.named('count');
        final log = <String>[];
        final scope = _TracingScope(
          Scope(
            module: Module(components: [Component.value(value: 7, key: key)]),
          ),
          log: log,
        );

        final initialized = await scope.initialize();
        expect(identical(initialized, scope), isTrue);
        expect(log, ['init:start', 'init:done']);

        final failing = _TracingScope(
          Scope(
            module: Module(
              components: [
                Component<int>(
                  key: key,
                  dependency: Dependency<int>(
                    create: () => throw StateError('bad init'),
                  ),
                ),
              ],
            ),
          ),
          log: <String>[],
        );
        await expectLater(
          failing.initialize(),
          throwsA(isA<ActivationException>()),
        );
        await scope.dispose();
      },
    );

    test('overrides get, maybeGet, child, node, findNode, and dispose cleanly '
        'while delegating remaining Scope members', () async {
      const rootKey = TypedIdentityKey<int>.named('root');
      const childKey = TypedIdentityKey<String>.named('child');
      const missingKey = TypedIdentityKey<double>.named('absent');
      final log = <String>[];

      final rawRoot = Scope(
        module: Module(
          components: [
            Component<int>(
              key: rootKey,
              dependency: Dependency<int>(create: () => 42),
            ),
          ],
        ),
      );
      final root = _TracingScope(rawRoot, log: log, name: 'root');

      var listenerCalls = 0;
      void onTransition() => listenerCalls++;
      root.addListener(onTransition);

      await root.initialize();
      expect(root.isInitialized, isTrue);
      expect(root.isDisposed, isFalse);
      expect(root.module.publishes, {rootKey});
      expect(root.state.phase, ScopePhase.initialized);
      expect(root.revision, greaterThan(0));
      expect(root.describe(), contains('root'));
      expect(root.errors, isA<Stream<DiException>>());
      expect(root.nodes, hasLength(1));

      expect(root.get<int>(key: rootKey), 42);
      expect(root.maybeGet<double>(key: missingKey), isNull);
      expect(await root.getWhenAvailable<int>(key: rootKey), 42);

      final rootNode = root.node<int>(key: rootKey);
      expect(rootNode, isA<_TracingNode<int>>());
      expect(rootNode.value, 42);
      expect(rootNode.isActive, isTrue);
      expect(await rootNode.whenActive, 42);
      expect(rootNode.missing, isEmpty);
      expect(rootNode.state.phase, NodePhase.active);
      expect(rootNode.activationException, isNull);

      final child = root.child(
        module: Module(
          components: [
            Component<String>(
              key: childKey,
              dependency: Dependency1<int, String>(
                key1: rootKey,
                create: (v) => 'n=$v',
              ),
            ),
          ],
        ),
      );
      expect(child, isA<_TracingScope>());
      await child.initialize();
      expect(child.get<String>(key: childKey), 'n=42');
      expect(child.findNode<int>(key: rootKey), isA<_TracingNode<int>>());

      final hold = root.disposeHold(debugLabel: 'exit-anim');
      expect(root.openHolds.map((h) => h.debugLabel), ['exit-anim']);
      final disposing = root.dispose();
      expect(root.isDisposed, isTrue);
      hold.close();
      await disposing;

      expect(listenerCalls, greaterThan(0));
      root.removeListener(onTransition);

      expect(log, [
        'root:init:start',
        'root:init:done',
        'root:get(TypedIdentityKey<int>(root))=42',
        'root:maybeGet(TypedIdentityKey<double>(absent))=null',
        'root:node.value(42)',
        'root:child:init:start',
        'root:child:init:done',
        'root:child:get(TypedIdentityKey<String>(child))=n=42',
        'root:dispose(ignoreHolds: false)',
      ]);
    });

    test('ComponentNodeBase forwards unoverridden calls and lets dispose '
        'override run', () async {
      const key = TypedIdentityKey<int>.named('item');
      final log = <String>[];
      final scope = _TracingScope(
        Scope(
          module: Module(components: [Component.value(value: 9, key: key)]),
        ),
        log: log,
      );
      await scope.initialize();
      final node = scope.node<int>(key: key);
      await node.dispose();
      expect(node.isActive, isFalse);
      expect(log, contains('node.dispose'));
      await scope.dispose();
    });
  });
}

final class _TracingScope extends ScopeBase {
  _TracingScope(super.delegate, {required this.log, this.name});

  final List<String> log;
  final String? name;

  String _tag(String event) => name == null ? event : '$name:$event';

  @override
  Future<Scope> initialize() async {
    log.add(_tag('init:start'));
    final result = await super.initialize();
    log.add(_tag('init:done'));
    return result;
  }

  @override
  T get<T>({TypedIdentityKey<T>? key}) {
    final value = super.get<T>(key: key);
    log.add(_tag('get(${key ?? TypedIdentityKey<T>()})=$value'));
    return value;
  }

  @override
  T? maybeGet<T>({TypedIdentityKey<T>? key}) {
    final value = super.maybeGet<T>(key: key);
    log.add(_tag('maybeGet(${key ?? TypedIdentityKey<T>()})=$value'));
    return value;
  }

  @override
  Scope child({Module? module}) => _TracingScope(
    super.child(module: module),
    log: log,
    name: name == null ? 'child' : '$name:child',
  );

  @override
  ComponentNode<T> node<T>({required TypedIdentityKey<T> key}) =>
      _TracingNode<T>(
        super.node<T>(key: key),
        log: log,
        name: name,
      );

  @override
  ComponentNode<T>? findNode<T>({TypedIdentityKey<T>? key}) {
    final inner = super.findNode<T>(key: key);
    return inner == null ? null : _TracingNode<T>(inner, log: log, name: name);
  }

  @override
  Future<void> dispose({bool ignoreHolds = false}) {
    log.add(_tag('dispose(ignoreHolds: $ignoreHolds)'));
    return super.dispose(ignoreHolds: ignoreHolds);
  }
}

final class _TracingNode<A> extends ComponentNodeBase<A> {
  _TracingNode(super.delegate, {required this.log, this.name});

  final List<String> log;
  final String? name;

  String _tag(String event) => name == null ? event : '$name:$event';

  @override
  A get value {
    final v = super.value;
    log.add(_tag('node.value($v)'));
    return v;
  }

  @override
  Future<void> dispose() {
    log.add(_tag('node.dispose'));
    return super.dispose();
  }
}

final class _FakeDisposeHold implements contract.DisposeHold {
  _FakeDisposeHold(this._onClose);

  final void Function(_FakeDisposeHold hold) _onClose;
  bool _closed = false;

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _onClose(this);
  }
}

final class _FakeComponentNode<A> implements contract.ComponentNode<A> {
  _FakeComponentNode({
    required this.id,
    required this.label,
    required contract.TypedIdentityKey<A> key,
    required A value,
  }) : _key = key,
       _value = value;

  final int id;
  final String label;
  final contract.TypedIdentityKey<A> _key;
  final A _value;
  bool _disposed = false;

  @override
  A get value {
    if (_disposed) throw contract.InactiveNodeException();
    return _value;
  }

  @override
  bool get isActive => !_disposed;

  @override
  Future<A> get whenActive => _disposed
      ? Future<A>.error(contract.InactiveNodeException())
      : Future<A>.value(_value);

  @override
  List<contract.IdentityKey> get missing => const [];

  @override
  contract.NodeState get state => contract.NodeState(
    id: id,
    label: label,
    key: _key,
    phase: _disposed ? contract.NodePhase.disposed : contract.NodePhase.active,
    commits: 1,
  );

  @override
  contract.ActivationException? get activationException => null;

  @override
  Future<void> dispose() async {
    _disposed = true;
  }
}

final class _FakeScope implements contract.Scope {
  _FakeScope(this._values);

  final Map<contract.IdentityKey, Object?> _values;
  final _listeners = <void Function()>[];
  final _errors = StreamController<contract.DiException>.broadcast();
  final _holds = <_FakeDisposeHold>[];
  int _revision = 0;
  bool _initialized = false;
  bool _disposed = false;

  @override
  Future<contract.Scope> initialize() async {
    _initialized = true;
    _revision++;
    for (final l in List<void Function()>.of(_listeners)) {
      l();
    }
    return this;
  }

  @override
  Future<void> dispose({bool ignoreHolds = false}) async {
    _disposed = true;
    _revision++;
    for (final l in List<void Function()>.of(_listeners)) {
      l();
    }
    _listeners.clear();
    await _errors.close();
  }

  @override
  contract.DisposeHold disposeHold({String? debugLabel}) {
    late final _FakeDisposeHold hold;
    hold = _FakeDisposeHold((h) => _holds.remove(h));
    _holds.add(hold);
    return hold;
  }

  @override
  List<contract.HoldState> get openHolds => [
    for (var i = 0; i < _holds.length; i++)
      const contract.HoldState(
        debugLabel: 'fake',
        scopePath: 'scope',
        elapsed: Duration.zero,
      ),
  ];

  @override
  bool get isInitialized => _initialized;

  @override
  bool get isDisposed => _disposed;

  @override
  contract.Module get module => contract.Module(components: const []);

  @override
  contract.ScopeState get state => contract.ScopeState(
    phase: _disposed
        ? contract.ScopePhase.disposed
        : _initialized
        ? contract.ScopePhase.initialized
        : contract.ScopePhase.declared,
  );

  @override
  contract.Scope child({contract.Module? module}) => _FakeScope(_values);

  @override
  T get<T>({contract.TypedIdentityKey<T>? key}) {
    final actual = key ?? contract.TypedIdentityKey<T>();
    if (!_values.containsKey(actual)) {
      throw contract.UnavailableKeyException(actual);
    }
    return _values[actual] as T;
  }

  @override
  T? maybeGet<T>({contract.TypedIdentityKey<T>? key}) =>
      _values[key ?? contract.TypedIdentityKey<T>()] as T?;

  @override
  List<contract.ComponentNode<Object?>> get nodes => const [];

  @override
  contract.ComponentNode<T> node<T>({
    required contract.TypedIdentityKey<T> key,
  }) => _FakeComponentNode<T>(
    id: 0,
    label: '$key',
    key: key,
    value: get<T>(key: key),
  );

  @override
  Future<T> getWhenAvailable<T>({contract.TypedIdentityKey<T>? key}) =>
      Future<T>.value(get<T>(key: key));

  @override
  contract.ComponentNode<T>? findNode<T>({contract.TypedIdentityKey<T>? key}) {
    final actual = key ?? contract.TypedIdentityKey<T>();
    if (!_values.containsKey(actual)) return null;
    return node<T>(key: actual);
  }

  @override
  String describe() => 'FakeScope';

  @override
  int get revision => _revision;

  @override
  Stream<contract.DiException> get errors => _errors.stream;

  @override
  void addListener(void Function() listener) => _listeners.add(listener);

  @override
  void removeListener(void Function() listener) => _listeners.remove(listener);
}
