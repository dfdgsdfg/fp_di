import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_key_flutter/fp_key_flutter.dart';

final class _Token extends UniqueIdentityKey {
  _Token([super.debugLabel]);
}

final class _Box {
  _Box(this.id);
  final int id;

  @override
  bool operator ==(Object other) => other is _Box && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

final class _CustomLocalKey extends LocalKey {
  const _CustomLocalKey(this.code);
  final int code;

  @override
  bool operator ==(Object other) =>
      other is _CustomLocalKey && other.code == code;

  @override
  int get hashCode => code.hashCode;
}

final class _CounterBox extends StatefulWidget {
  const _CounterBox({super.key});

  @override
  State<_CounterBox> createState() => _CounterBoxState();
}

class _CounterBoxState extends State<_CounterBox> {
  int count = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () => setState(() => count++),
    child: Text('$count'),
  );
}

void main() {
  test('all IdentityKey species unwrap cleanly via tryToIdentityKey()', () {
    final box = _Box(1);
    final token = _Token('auth');
    final uniqueId = UniqueIdentityKey('u');
    final flutterUnique = UniqueKey();
    const flutterValue = ValueKey<int>(7);

    final keys = <IdentityKey>[
      IdentityKey.root,
      const ValueIdentityKey<int>(42),
      const ValueIdentityKey<Object?>(42),
      const ValueIdentityKey<String?>(null),
      const ValueIdentityKey<IdentityKey>(IdentityKey.root),
      ValueIdentityKey<IdentityKey>(token),
      ValueIdentityKey<LocalKey>(flutterValue),
      ValueIdentityKey<LocalKey>(flutterUnique),
      ObjectIdentityKey(box),
      const ObjectIdentityKey(null),
      ObjectIdentityKey(flutterUnique),
      ObjectIdentityKey(flutterValue),
      ObjectIdentityKey(token),
      uniqueId,
      token,
      const ValueIdentityKey<String>('scope') /
          token /
          const TypedIdentityKey<int>.named('port'),
      const TypedIdentityKey<int>(),
      const TypedIdentityKey<int>.named('port'),
    ];

    for (final key in keys) {
      final localKey = key.toLocalKey();
      expect(localKey, isNot(isA<GlobalKey>()));
      final unwrapped = localKey.tryToIdentityKey();
      expect(unwrapped, key);
      expect(unwrapped.hashCode, key.hashCode);
    }
  });

  test(
    'toLocalKey preserves congruence across covariant ValueIdentityKey<V>',
    () {
      const intKey = ValueIdentityKey<int>(1);
      const objKey = ValueIdentityKey<Object?>(1);
      expect(intKey, objKey);
      expect(intKey.toLocalKey(), objKey.toLocalKey());
      expect(intKey.toLocalKey().hashCode, objKey.toLocalKey().hashCode);

      const nullStrKey = ValueIdentityKey<String?>(null);
      const nullObjKey = ValueIdentityKey<Object?>(null);
      expect(nullStrKey, nullObjKey);
      expect(nullStrKey.toLocalKey(), nullObjKey.toLocalKey());
      expect(
        nullStrKey.toLocalKey().hashCode,
        nullObjKey.toLocalKey().hashCode,
      );

      const namedPort = TypedIdentityKey<int>.named('port');
      const explicitPort = TypedIdentityKey<int>(
        ValueIdentityKey<String>('port'),
      );
      expect(namedPort.toLocalKey(), explicitPort.toLocalKey());
      expect(
        namedPort.toLocalKey().hashCode,
        explicitPort.toLocalKey().hashCode,
      );
    },
  );

  test(
    'external Flutter LocalKey instances return null from tryToIdentityKey()',
    () {
      const valueInt = ValueKey<int>(42);
      const valueObj = ValueKey<Object?>(42);
      const valueId = ValueKey<IdentityKey>(IdentityKey.root);
      final objBox = ObjectKey(_Box(1));
      const objNull = ObjectKey(null);
      final objToken = ObjectKey(_Token('tok'));
      final uniqueKey = UniqueKey();
      const custom = _CustomLocalKey(7);

      final externals = <LocalKey>[
        valueInt,
        valueObj,
        valueId,
        objBox,
        objNull,
        objToken,
        uniqueKey,
        custom,
      ];

      for (final lk in externals) {
        expect(lk.tryToIdentityKey(), isNull);
      }

      expect(const ValueIdentityKey<int>(42).toLocalKey() == valueInt, isFalse);
      expect(
        const ValueIdentityKey<LocalKey>(valueInt).toLocalKey() == valueInt,
        isFalse,
      );
      expect(
        const ValueIdentityKey<LocalKey>(
          valueInt,
        ).toLocalKey().tryToIdentityKey(),
        const ValueIdentityKey<LocalKey>(valueInt),
      );
    },
  );

  test('private carrier wrapped inside ValueIdentityKey<LocalKey> does not '
      'collide with original IdentityKey', () {
    const original = ValueIdentityKey<int>(42);
    final wrappedLocal = original.toLocalKey();
    final metaKey = ValueIdentityKey<LocalKey>(wrappedLocal);

    expect(metaKey == (original as IdentityKey), isFalse);
    expect(metaKey.toLocalKey() == wrappedLocal, isFalse);
    expect(metaKey.toLocalKey().tryToIdentityKey(), metaKey);
    expect(wrappedLocal.tryToIdentityKey(), original);
  });

  testWidgets(
    'IdentityKey.toLocalKey preserves State across covariant V and resets on '
    'distinct identities',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: _CounterBox(key: const ValueIdentityKey<int>(1).toLocalKey()),
        ),
      );
      await tester.tap(find.text('0'));
      await tester.pump();
      expect(find.text('1'), findsOneWidget);

      // Equal IdentityKey with wider static V preserves State.
      await tester.pumpWidget(
        MaterialApp(
          home: _CounterBox(
            key: const ValueIdentityKey<Object?>(1).toLocalKey(),
          ),
        ),
      );
      expect(find.text('1'), findsOneWidget);

      final tokenA = _Token('a');
      final tokenB = _Token('b');
      const typedKey = TypedIdentityKey<int>(ValueIdentityKey('item'));

      await tester.pumpWidget(
        MaterialApp(home: _CounterBox(key: (typedKey / tokenA).toLocalKey())),
      );
      await tester.tap(find.text('0'));
      await tester.pump();
      expect(find.text('1'), findsOneWidget);

      // Same IdentityKey preserves State across rebuilds.
      await tester.pumpWidget(
        MaterialApp(home: _CounterBox(key: (typedKey / tokenA).toLocalKey())),
      );
      expect(find.text('1'), findsOneWidget);

      // Changing nominal segment resets State cleanly.
      await tester.pumpWidget(
        MaterialApp(home: _CounterBox(key: (typedKey / tokenB).toLocalKey())),
      );
      expect(find.text('0'), findsOneWidget);
    },
  );
}
