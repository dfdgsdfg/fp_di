import 'dart:async';

import 'package:dangular/dangular.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Trigger {}

final class _Set extends Command<int, int> {
  @override
  Type get eventType => int;
  @override
  void execute(CommandContext<int, int> context) => context.emit(context.event);
}

final class _Vm extends CommandViewModel<int, String, Object> {
  _Vm(int value, {this.gate, this.failure}) : super(initialState: value) {
    on(_Set());
  }
  final Completer<void>? gate;
  final Object? failure;
  bool disposed = false;
  @override
  Future<void> onInit() async {
    if (gate != null) await gate!.future;
    if (failure != null) {
      Error.throwWithStackTrace(failure!, StackTrace.current);
    }
  }

  @override
  void onDispose() => disposed = true;
}

Widget _reader() => Builder(
  builder: (context) {
    final vm = context.vmOf<_Vm>();
    expect(context.readVm<_Vm>(), same(vm));
    return ValueListenableBuilder<int?>(
      valueListenable: vm.state.listenable,
      builder: (_, value, _) => ValueListenableSelector<int?, int>(
        valueListenable: vm.state.listenable,
        selector: (s) => s ?? 0,
        builder: (_, selected, _) => Text('$value:$selected'),
      ),
    );
  },
);

Widget _host(Scope scope, Widget child) => Directionality(
  textDirection: TextDirection.ltr,
  child: ScopeProvider.fixed(scope: scope, child: child),
);

void main() {
  group('V-T-BD-FPDI-004', () {
    testWidgets(
      'ancestor activation, state updates, and unmount preserve DI ownership',
      (tester) async {
        final gate = Completer<void>();
        final vm = _Vm(1, gate: gate);
        final key = TypedIdentityKey<_Vm>.named('screen');
        final scope = Scope(
          module: Module(
            components: [
              viewModelComponent<_Vm>(
                key: key,
                dependency: Dependency(create: () => vm),
              ),
            ],
          ),
        );
        await tester.pumpWidget(
          _host(
            scope,
            DiViewModelScope<_Vm>(
              key: key,
              placeholderBuilder: (_) => const Text('pending'),
              child: _reader(),
            ),
          ),
        );
        expect(find.text('pending'), findsOneWidget);
        final initialization = scope.initialize();
        await tester.pump();
        expect(find.text('pending'), findsOneWidget);
        gate.complete();
        await initialization;
        await tester.pumpAndSettle();
        expect(find.text('1:1'), findsOneWidget);
        await vm.addCompletable(2);
        await tester.pump();
        expect(find.text('2:2'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        expect(vm.disposed, isFalse);
        await scope.dispose();
        expect(vm.disposed, isTrue);
      },
    );

    testWidgets('reactive reactivation publishes the replacement view model', (
      tester,
    ) async {
      final parent = Scope(
        module: Module(
          components: [
            Component<_Trigger>(dependency: Dependency(create: _Trigger.new)),
          ],
        ),
      );
      final vms = <_Vm>[];
      final scope = parent.child(
        module: Module(
          components: [
            viewModelComponent<_Vm>(
              dependency: Dependency.maybe<_Trigger>().map((_) {
                final vm = _Vm(vms.length + 1);
                vms.add(vm);
                return vm;
              }),
            ),
          ],
        ),
      );
      await scope.initialize();
      await tester.pumpWidget(
        _host(scope, DiViewModelScope<_Vm>(child: _reader())),
      );
      expect(find.text('1:1'), findsOneWidget);
      await parent.initialize();
      await tester.pumpAndSettle();
      expect(find.text('2:2'), findsOneWidget);
      expect(vms.first.disposed, isTrue);
      expect(vms.last.disposed, isFalse);
      await tester.pumpWidget(const SizedBox());
      expect(vms.last.disposed, isFalse);
      await parent.dispose();
    });

    testWidgets('missing node uses the default empty placeholder', (
      tester,
    ) async {
      final scope = Scope();
      await scope.initialize();
      await tester.pumpWidget(
        _host(scope, const DiViewModelScope<_Vm>(child: Text('child'))),
      );
      expect(find.text('child'), findsNothing);
      expect(find.byType(SizedBox), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await scope.dispose();
    });

    testWidgets('automatic activation failure renders its original cause', (
      tester,
    ) async {
      final parent = Scope(
        module: Module(
          components: [
            Component<_Trigger>(dependency: Dependency(create: _Trigger.new)),
          ],
        ),
      );
      final failure = StateError('activation');
      final scope = parent.child(
        module: Module(
          components: [
            viewModelComponent<_Vm>(
              dependency: Dependency.require<_Trigger>().map(
                (_) => _Vm(0, failure: failure),
              ),
            ),
          ],
        ),
      );
      await scope.initialize();
      Object? received;
      await tester.pumpWidget(
        _host(
          scope,
          DiViewModelScope<_Vm>(
            errorBuilder: (_, error) {
              received = error;
              return const Text('failed');
            },
            child: _reader(),
          ),
        ),
      );
      await parent.initialize();
      await tester.pumpAndSettle();
      expect(find.text('failed'), findsOneWidget);
      expect(received, same(failure));
      await tester.pumpWidget(const SizedBox());
      await parent.dispose();
    });

    testWidgets(
      'child scope initializes once, publishes, and disposes on unmount',
      (tester) async {
        final parent = Scope();
        await parent.initialize();
        final gate = Completer<void>();
        final vm = _Vm(7, gate: gate);
        final key = TypedIdentityKey<_Vm>.named('child');
        var builds = 0;
        Scope? childScope;
        await tester.pumpWidget(
          _host(
            parent,
            DiViewModelScope<_Vm>.childScope(
              key: key,
              moduleBuilder: (_) {
                builds++;
                return Module(
                  components: [
                    viewModelComponent<_Vm>(
                      key: key,
                      dependency: Dependency(create: () => vm),
                    ),
                  ],
                );
              },
              placeholderBuilder: (_) => const Text('loading'),
              child: Builder(
                builder: (context) {
                  childScope = ScopeProvider.of(context);
                  return _reader();
                },
              ),
            ),
          ),
        );
        expect(find.text('loading'), findsOneWidget);
        gate.complete();
        await tester.pumpAndSettle();
        expect(find.text('7:7'), findsOneWidget);
        expect(builds, 1);
        expect(childScope, isNot(same(parent)));
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        expect(childScope!.isDisposed, isTrue);
        expect(vm.disposed, isTrue);
        expect(parent.isDisposed, isFalse);
        await parent.dispose();
      },
    );

    testWidgets(
      'child initialization failure renders error and rolls back VM',
      (tester) async {
        final parent = Scope();
        await parent.initialize();
        final vm = _Vm(0, failure: StateError('child init'));
        Object? received;
        await tester.pumpWidget(
          _host(
            parent,
            DiViewModelScope<_Vm>.childScope(
              moduleBuilder: (_) => Module(
                components: [
                  viewModelComponent<_Vm>(
                    dependency: Dependency(create: () => vm),
                  ),
                ],
              ),
              errorBuilder: (_, error) {
                received = error;
                return const Text('child failed');
              },
              child: _reader(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('child failed'), findsOneWidget);
        expect(received, isA<ActivationException>());
        expect(vm.disposed, isTrue);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await parent.dispose();
      },
    );

    testWidgets(
      'unmount during initialization cancels and disposes without setState',
      (tester) async {
        final parent = Scope();
        await parent.initialize();
        final gate = Completer<void>();
        final vm = _Vm(0, gate: gate);
        await tester.pumpWidget(
          _host(
            parent,
            DiViewModelScope<_Vm>.childScope(
              moduleBuilder: (_) => Module(
                components: [
                  viewModelComponent<_Vm>(
                    dependency: Dependency(create: () => vm),
                  ),
                ],
              ),
              child: _reader(),
            ),
          ),
        );
        await tester.pump();
        await tester.pumpWidget(const SizedBox());
        gate.complete();
        await tester.pumpAndSettle();
        expect(vm.disposed, isTrue);
        expect(tester.takeException(), isNull);
        await parent.dispose();
      },
    );

    testWidgets(
      'module builder failure renders an error without creating a child',
      (tester) async {
        final parent = Scope();
        await parent.initialize();
        final failure = StateError('module builder');
        Object? received;
        await tester.pumpWidget(
          _host(
            parent,
            DiViewModelScope<_Vm>.childScope(
              moduleBuilder: (_) => throw failure,
              errorBuilder: (_, error) {
                received = error;
                return const Text('module failed');
              },
              child: _reader(),
            ),
          ),
        );
        expect(find.text('module failed'), findsOneWidget);
        expect(received, same(failure));
        await tester.pumpWidget(const SizedBox());
        await parent.dispose();
      },
    );

    testWidgets(
      'childScope recreates child scope when ambient Scope changes (DI-L8)',
      (tester) async {
        final parentA = Scope();
        final parentB = Scope();
        await parentA.initialize();
        await parentB.initialize();
        final created = <_Vm>[];
        Widget buildTree(Scope parent) => _host(
          parent,
          DiViewModelScope<_Vm>.childScope(
            moduleBuilder: (_) {
              final vm = _Vm(created.length + 1);
              created.add(vm);
              return Module(
                components: [
                  viewModelComponent<_Vm>(
                    dependency: Dependency(create: () => vm),
                  ),
                ],
              );
            },
            child: _reader(),
          ),
        );
        await tester.pumpWidget(buildTree(parentA));
        await tester.pumpAndSettle();
        expect(find.text('1:1'), findsOneWidget);
        expect(created[0].disposed, isFalse);

        await tester.pumpWidget(buildTree(parentB));
        await tester.pumpAndSettle();
        expect(find.text('2:2'), findsOneWidget);
        expect(created[0].disposed, isTrue);
        expect(created[1].disposed, isFalse);

        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        expect(created[1].disposed, isTrue);
        await parentA.dispose();
        await parentB.dispose();
      },
    );

    testWidgets(
      'reports childScope and node activation errors via FlutterError when '
      'errorBuilder is omitted (M9)',
      (tester) async {
        final reported = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        final parent = Scope();
        await parent.initialize();
        final builderFailure = StateError('silent-builder');
        FlutterError.onError = reported.add;
        try {
          await tester.pumpWidget(
            _host(
              parent,
              DiViewModelScope<_Vm>.childScope(
                moduleBuilder: (_) => throw builderFailure,
                child: _reader(),
              ),
            ),
          );
        } finally {
          FlutterError.onError = prevOnError;
        }
        expect(
          reported.any((d) => identical(d.exception, builderFailure)),
          isTrue,
        );

        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        reported.clear();
        final initFailure = StateError('silent-child-init');
        final vm = _Vm(0, failure: initFailure);
        FlutterError.onError = reported.add;
        try {
          await tester.pumpWidget(
            _host(
              parent,
              DiViewModelScope<_Vm>.childScope(
                moduleBuilder: (_) => Module(
                  components: [
                    viewModelComponent<_Vm>(
                      dependency: Dependency(create: () => vm),
                    ),
                  ],
                ),
                child: _reader(),
              ),
            ),
          );
          await tester.pumpAndSettle();
        } finally {
          FlutterError.onError = prevOnError;
        }
        expect(reported, isNotEmpty);

        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await parent.dispose();
      },
    );
  });
}
