import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_di/contract.dart' as contract;
import 'package:fp_di/fp_di.dart';
import 'package:fp_di_flutter/fp_di_flutter.dart';

const _count = TypedIdentityKey<int>.named('count');

void main() {
  testWidgets('di is non-listening and watchDi observes publisher identity', (
    tester,
  ) async {
    // Every scope is declared up front. The later ones initialize after the
    // widgets build, so their publications arrive as late changes.
    final root = Scope(
      module: Module(
        components: [
          Component.value(value: 1, key: TypedIdentityKey<int>.named('count')),
        ],
      ),
    );
    final local = root.child(
      module: Module(
        components: [
          Component.value(value: 2, key: TypedIdentityKey<int>.named('count')),
        ],
      ),
    );
    final unrelated = local.child(
      module: Module(
        components: [
          Component.value(
            value: 'unrelated',
            key: TypedIdentityKey<String>.named('text'),
          ),
        ],
      ),
    );
    final child = unrelated.child();
    final sibling = root.child(
      module: Module(
        components: [
          Component.value(value: 99, key: TypedIdentityKey<int>.named('count')),
        ],
      ),
    );
    await root.initialize();
    await child.initialize();
    var plainBuilds = 0;
    var watchedBuilds = 0;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ScopeProvider.fixed(
          scope: child,
          child: Row(
            children: [
              Builder(
                builder: (context) {
                  plainBuilds++;
                  final count = context.di<int>(key: _count);
                  return Text('plain:$count');
                },
              ),
              Builder(
                builder: (context) {
                  watchedBuilds++;
                  final count = context.watchDi<int>(key: _count);
                  return Text('watch:$count');
                },
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('plain:1'), findsOneWidget);
    expect(find.text('watch:1'), findsOneWidget);

    await local.initialize();
    await tester.pump();
    expect(plainBuilds, 1);
    expect(watchedBuilds, 2);
    expect(find.text('plain:1'), findsOneWidget);
    expect(find.text('watch:2'), findsOneWidget);

    await unrelated.initialize();
    await sibling.initialize();
    await tester.pump();
    expect(plainBuilds, 1);
    expect(watchedBuilds, 2);

    await root.dispose();
  });

  testWidgets('ScopeProvider and ScopeBoundary work with ScopeBase decorator '
      'and standalone FakeScope implements Scope', (tester) async {
    final events = <String>[];
    final decorated = _DecoratedScope(
      Scope(
        module: Module(components: [Component.value(value: 10, key: _count)]),
      ),
      events: events,
    );
    await decorated.initialize();

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ScopeBoundary(
          scope: decorated,
          debugLabel: 'decorated-boundary',
          builder: (context, snapshot, child) =>
              Text('base:${context.watchDi<int>(key: _count)}'),
        ),
      ),
    );
    expect(find.text('base:10'), findsOneWidget);
    expect(events, contains('hold:decorated-boundary'));
    expect(events, contains('get:TypedIdentityKey<int>(count)'));

    const labelKey = TypedIdentityKey<String>.named('label');
    final fake = _WidgetFakeScope(_count, 'initial');
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ScopeProvider.fixed(
          scope: fake,
          child: Builder(
            builder: (context) =>
                Text('fake:${context.watchDi<String>(key: labelKey)}'),
          ),
        ),
      ),
    );
    expect(find.text('fake:initial'), findsOneWidget);

    fake.update('updated');
    await tester.pump();
    await tester.pump();
    expect(find.text('fake:updated'), findsOneWidget);

    await decorated.dispose();
  });
}

final class _DecoratedScope extends ScopeBase {
  _DecoratedScope(super.delegate, {required this.events});

  final List<String> events;

  @override
  T get<T>({TypedIdentityKey<T>? key}) {
    events.add('get:${key ?? TypedIdentityKey<T>()}');
    return super.get<T>(key: key);
  }

  @override
  DisposeHold disposeHold({String? debugLabel}) {
    events.add('hold:$debugLabel');
    return super.disposeHold(debugLabel: debugLabel);
  }
}

final class _WidgetFakeNode<A> implements contract.ComponentNode<A> {
  _WidgetFakeNode(this._scope, this._key);

  final _WidgetFakeScope _scope;
  final contract.TypedIdentityKey<A> _key;

  @override
  A get value => _scope.get<A>(key: _key);

  @override
  bool get isActive => true;

  @override
  Future<A> get whenActive => Future<A>.value(value);

  @override
  List<contract.IdentityKey> get missing => const [];

  @override
  contract.NodeState get state => contract.NodeState(
    id: 1,
    label: '$_key',
    key: _key,
    phase: contract.NodePhase.active,
    commits: _scope._commits,
  );

  @override
  contract.ActivationException? get activationException => null;

  @override
  Future<void> dispose() async {}
}

final class _WidgetFakeScope implements contract.Scope {
  _WidgetFakeScope(TypedIdentityKey<int> intKey, String initialLabel)
    : _values = {
        intKey: 1,
        const TypedIdentityKey<String>.named('label'): initialLabel,
      };

  final Map<contract.IdentityKey, Object?> _values;
  final _listeners = <void Function()>[];
  final _errors = StreamController<contract.DiException>.broadcast();
  int _revision = 1;
  int _commits = 1;

  void update(String nextLabel) {
    _values[const TypedIdentityKey<String>.named('label')] = nextLabel;
    _revision++;
    _commits++;
    for (final listener in List<void Function()>.of(_listeners)) {
      listener();
    }
  }

  @override
  void addListener(void Function() listener) => _listeners.add(listener);

  @override
  contract.Scope child({contract.Module? module}) => throw UnimplementedError();

  @override
  String describe() => 'WidgetFakeScope';

  @override
  Future<void> dispose({bool ignoreHolds = false}) async {
    await _errors.close();
  }

  @override
  contract.DisposeHold disposeHold({String? debugLabel}) =>
      throw UnimplementedError();

  @override
  Stream<contract.DiException> get errors => _errors.stream;

  @override
  contract.ComponentNode<T>? findNode<T>({contract.TypedIdentityKey<T>? key}) {
    final actual = key ?? contract.TypedIdentityKey<T>();
    if (!_values.containsKey(actual)) return null;
    return _WidgetFakeNode<T>(this, actual);
  }

  @override
  T get<T>({contract.TypedIdentityKey<T>? key}) =>
      _values[key ?? contract.TypedIdentityKey<T>()] as T;

  @override
  Future<T> getWhenAvailable<T>({contract.TypedIdentityKey<T>? key}) =>
      Future<T>.value(get<T>(key: key));

  @override
  bool get isDisposed => false;

  @override
  bool get isInitialized => true;

  @override
  T? maybeGet<T>({contract.TypedIdentityKey<T>? key}) =>
      _values[key ?? contract.TypedIdentityKey<T>()] as T?;

  @override
  contract.Module get module => contract.Module(components: const []);

  @override
  contract.ComponentNode<T> node<T>({
    required contract.TypedIdentityKey<T> key,
  }) => throw UnimplementedError();

  @override
  List<contract.ComponentNode<Object?>> get nodes => const [];

  @override
  List<contract.HoldState> get openHolds => const [];

  @override
  void removeListener(void Function() listener) => _listeners.remove(listener);

  @override
  int get revision => _revision;

  @override
  contract.ScopeState get state =>
      contract.ScopeState(phase: contract.ScopePhase.initialized);

  @override
  Future<contract.Scope> initialize() async => this;
}
