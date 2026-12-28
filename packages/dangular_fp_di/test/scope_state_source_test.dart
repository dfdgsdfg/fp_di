import 'package:dangular_fp_di/dangular_fp_di.dart';
import 'package:fp_di/fp_di.dart';
import 'package:test/test.dart';

final class _Trigger {}

final class _Value {
  _Value(this.id);
  final int id;
  @override
  bool operator ==(Object other) => other is _Value && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

void main() {
  group('V-T-BD-FPDI-003', () {
    test(
      'seeds synchronously and emits exact activation, rebinding, withdrawal '
      'transitions',
      () async {
        final parent = Scope(
          module: Module(
            components: [
              Component<_Trigger>(dependency: Dependency(create: _Trigger.new)),
            ],
          ),
        );
        var generation = 0;
        final key = TypedIdentityKey<_Value>.named('observed');
        final child = parent.child(
          module: Module(
            components: [
              Component<_Value>(
                key: key,
                dependency: Dependency.maybe<_Trigger>().map(
                  (_) => _Value(++generation),
                ),
              ),
            ],
          ),
        );
        final source = ScopeKeyStateSource<_Value>(child, key: key);
        expect(source.valueOrNull, isNull);
        final values = <int?>[];
        source.listen((value) => values.add(value?.id));
        await child.initialize();
        expect(source.value!.id, 1);
        final seeded = ScopeKeyStateSource<_Value>(child, key: key);
        expect(seeded.hasValue, isTrue);
        expect(seeded.value, same(child.get<_Value>(key: key)));
        await parent.initialize();
        expect(source.value!.id, 2);
        await parent
            .node<_Trigger>(key: TypedIdentityKey<_Trigger>())
            .dispose();
        expect(source.value!.id, 3);
        await child.node<_Value>(key: key).dispose();
        expect(source.value, isNull);
        expect(values, [1, null, 2, null, 3, null]);
        seeded.close();
        await parent.dispose();
        source.close();
      },
    );

    test('close detaches observation before further rebinding', () async {
      final parent = Scope(
        module: Module(
          components: [
            Component<_Trigger>(dependency: Dependency(create: _Trigger.new)),
          ],
        ),
      );
      final child = parent.child(
        module: Module(
          components: [
            Component<_Value>(
              dependency: Dependency.maybe<_Trigger>().map((_) => _Value(1)),
            ),
          ],
        ),
      );
      await child.initialize();
      final source = ScopeKeyStateSource<_Value>(child);
      final values = <_Value?>[];
      source.listen(values.add);
      await parent.initialize();
      // Rebinding withdraws the old instance before publishing the replacement.
      expect(values.map((v) => v?.id), [null, 1]);
      values.clear();
      source.close();
      source.close();
      await parent.node<_Trigger>(key: TypedIdentityKey<_Trigger>()).dispose();
      expect(values, isEmpty);
      await parent.dispose();
    });

    test('unrelated transitions preserve the current value without duplicate '
        'emissions', () async {
      final value = _Value(1);
      final scope = Scope(
        module: Module(
          components: [
            Component<_Value>(dependency: Dependency(create: () => value)),
            Component<_Trigger>(dependency: Dependency(create: _Trigger.new)),
          ],
        ),
      );
      await scope.initialize();
      final source = ScopeKeyStateSource<_Value>(scope);
      final values = <_Value?>[];
      final detach = source.listen(values.add);
      await scope.node<_Trigger>(key: TypedIdentityKey<_Trigger>()).dispose();
      expect(source.value, same(value));
      expect(values, isEmpty);
      detach();
      await scope.node<_Value>(key: TypedIdentityKey<_Value>()).dispose();
      expect(values, isEmpty);
      source.close();
      await scope.dispose();
    });

    test(
      'disposal closes the stream without reading a disposed scope',
      () async {
        final scope = Scope(
          module: Module(
            components: [
              Component<_Value>(
                dependency: Dependency(create: () => _Value(1)),
              ),
            ],
          ),
        );
        await scope.initialize();
        final source = ScopeKeyStateSource<_Value>(scope);
        final done = expectLater(
          source.stream,
          emitsInOrder([_Value(1), emitsDone]),
        );
        await scope.dispose();
        await done;
        source.close();
        final disposedSource = ScopeKeyStateSource<_Value>(scope);
        expect(disposedSource.hasValue, isTrue);
        expect(disposedSource.value, isNull);
        expect(disposedSource.valueOrNull, isNull);
        await expectLater(disposedSource.stream, emitsDone);
        disposedSource.close();
      },
    );
  });
}
