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
  test('ValueKey, ObjectKey, UniqueKey, and IdentityKey round-trips', () {
    const valKey = ValueKey<int>(42);
    expect(valKey.toIdentityKey(), const ValueIdentityKey<int>(42));
    expect(valKey.toIdentityKey().toLocalKey(), valKey);

    final box = _Box(1);
    final objKey = ObjectKey(box);
    expect(objKey.toIdentityKey(), ObjectIdentityKey(box));
    expect(objKey.toIdentityKey().toLocalKey(), objKey);

    final uniqueKey = UniqueKey();
    final uniqueId = (uniqueKey as LocalKey).toIdentityKey();
    expect(uniqueId, ObjectIdentityKey(uniqueKey));
    expect(uniqueId.toLocalKey(), same(uniqueKey));

    final token = _Token('auth');
    final tokenLocal = token.toLocalKey();
    expect(tokenLocal, isA<ObjectKey>());
    expect(tokenLocal.toIdentityKey(), same(token));

    final scoped =
        const ValueIdentityKey('scope') /
        token /
        const TypedIdentityKey<int>(ValueIdentityKey('port'));
    final scopedLocal = scoped.toLocalKey();
    expect(scopedLocal.toIdentityKey(), scoped);
    expect(IdentityKey.root.toLocalKey().toIdentityKey(), IdentityKey.root);

    const custom = _CustomLocalKey(7);
    expect(
      custom.toIdentityKey(),
      const ValueIdentityKey<_CustomLocalKey>(custom),
    );
    expect(
      custom.toIdentityKey().toLocalKey().toIdentityKey(),
      custom.toIdentityKey(),
    );
  });

  testWidgets(
    'IdentityKey.toLocalKey preserves and resets StatefulWidget state',
    (tester) async {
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
