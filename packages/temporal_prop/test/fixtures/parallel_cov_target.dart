import 'dart:convert';
import 'dart:io';

import 'package:temporal_prop/temporal_prop.dart';

/// Function executed strictly inside spawned worker isolates so multi-isolate
/// `--coverage` must collect hits from worker isolates to cover these lines.
int workerOnlyComputation(int n) {
  final doubled = n * 2;
  if (doubled > 50) {
    return doubled + 1;
  }
  return doubled - 1;
}

Gen<int> _fixtureGen() => Gen.integer(min: 0, max: 60);

void _workerOnlyProperty(int n) {
  final out = workerOnlyComputation(n);
  assert(out >= -1000, 'unreachable guard');
}

Future<void> main() async {
  final report = await forAllParallel<int>(
    buildGen: _fixtureGen,
    property: _workerOnlyProperty,
    runs: 30,
    seed: 2026,
    workers: 2,
  );

  stdout.writeln(
    jsonEncode(<String, Object?>{
      'generatorName': 'parallel_cov_target',
      'status': 'passed',
      'report': report.toJson(),
    }),
  );
}
