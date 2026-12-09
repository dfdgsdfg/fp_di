# Changelog

## 0.1.0

- Initial public release of `temporal_prop`.
- Added zero-dependency `TemporalSpec` algebra (`invariant`, `never`, `transition`, `always`, `leadsTo`, `eventually`) and past-time LTL runtime monitor (`TemporalMonitor`, `TemporalTestZone`, `assert` zero-cost in release builds).
- Added Rose-tree `Gen<T>` generators, `forAll` / `forAllAsync` stateless property testing, and `TemporalGenerator` + `temporalPropertyTest` with DDMin shrinking and JSON counterexample replay.
- Added explicit-state BFS and Tarjan-SCC `ModelChecker` (`WF`/`SF`, `CONSTRAINT`, `VIEW`, `SYMMETRY`, `DEADLOCK`), `ModelScenario` suites, and `verifySuiteParallel` / `forAllParallel` multi-isolate execution.
- Added `TemporalSpecBridge` (`withSpec`, `verifyWithSpec`) and `TemporalRefinement` (`runRefinementCheck`, `toGenerator`), plus Tier 1/Tier 2 pure-Dart reference models and `temporal_hunt` CLI.
