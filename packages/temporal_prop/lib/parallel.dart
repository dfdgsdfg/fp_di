/// Pure-Dart multi-Isolate parallel execution for stateless `forAll`, stateful
/// `TemporalGenerator` PBT, and portfolio `ModelChecker` verification.
library;

export 'src/parallel/isolate_pool.dart' show defaultParallelWorkers;
export 'src/parallel/parallel_config.dart';
export 'src/parallel/parallel_for_all.dart';
export 'src/parallel/parallel_model_checker.dart';
export 'src/parallel/parallel_stateful.dart';
