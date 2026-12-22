import 'package:flutter_test/flutter_test.dart';

import '../example/main.dart' as key_example;

void main() {
  testWidgets('example/main.dart preserves StatefulWidget state under '
      'TabItemKey.toLocalKey()', (WidgetTester tester) async {
    await tester.pumpWidget(const key_example.KeyedTabsApp());
    await tester.pumpAndSettle();

    expect(find.text('taps: 0'), findsNWidgets(2));

    await tester.tap(find.text('taps: 0').first);
    await tester.pump();

    expect(find.text('taps: 1'), findsOneWidget);
    expect(find.text('taps: 0'), findsOneWidget);

    await tester.pumpWidget(const key_example.KeyedTabsApp());
    expect(find.text('taps: 1'), findsOneWidget);
  });
}
