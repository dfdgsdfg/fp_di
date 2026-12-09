/// Zero-dependency lazy Rose-tree value generators, integrated shrinking, and
/// stateless `forAll` / `forAllAsync` property-based testing runners.
library;

export 'src/pbt/for_all.dart'
    hide
        ForAllShardFailure,
        ForAllShardOutcome,
        ForAllShardPass,
        replayForAllFailure,
        runForAllShard;
export 'src/pbt/gen.dart';
export 'src/pbt/shrink_tree.dart';
