/// Flutter widget lifecycle binding, Zone async resource tracker, and
/// `widget_test` matchers for `temporal_prop`.
///
/// Mirrors `fp_di_flutter`: keeps `temporal_prop` pure Dart while wiring
/// Flutter's render phase, `AppLifecycleState`, route visibility, and
/// `FakeAsync`-compatible timers into the unified temporal timeline inside
/// `assert(...)` blocks (zero cost in release builds).
library;

export 'src/temporal_async_zone.dart';
export 'src/temporal_test_matchers.dart';
export 'src/temporal_widget_observer.dart';
