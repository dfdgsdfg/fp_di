import 'dart:async';

import 'package:fp_cancel/fp_cancel.dart';

Future<void> main() async {
  final pair = await CancelScope.run<(int, String)>((scope) async {
    final fetchLength = CancelTask((token) async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      token.throwIfCancelled();
      return 'fp_cancel'.length;
    }).withTimeout(const Duration(milliseconds: 50)).onCancel((_, _) => -1);

    final combined = fetchLength.flatMap(
      (len) => CancelTask.zip2(
        CancelTask.of(() => len * 2),
        CancelTask.value('len=$len'),
      ),
    );
    return scope.runTask(combined);
  });

  final timed = CancelScope.withTimeout<int>(const Duration(milliseconds: 50), (
    token,
  ) {
    token.throwIfCancelled();
    return pair.$1;
  });
  assert(timed == 18);
  print('result=$pair');
}
