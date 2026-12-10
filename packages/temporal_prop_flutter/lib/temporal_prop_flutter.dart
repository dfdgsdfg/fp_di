/// Flutter widget lifecycle binding, Zone async resource tracker,
/// navigator/modal observer, ready-to-use specs, and `widgetPropertyTest`
/// runner for `temporal_prop`.
///
/// Mirrors `fp_di_flutter`: keeps `temporal_prop` pure Dart while wiring
/// Flutter's render phase, `AppLifecycleState`, route visibility/exit
/// transitions, modal stack, post-frame callbacks, and `FakeAsync`-compatible
/// timers into the unified temporal timeline inside `assert(...)` blocks
/// (zero cost in release builds).
library;

export 'src/flutter_temporal_specs.dart';
export 'src/observed_state_graph.dart';
export 'src/temporal_allocation_tracker.dart';
export 'src/temporal_async_zone.dart';
export 'src/temporal_navigator_observer.dart';
export 'src/temporal_preview_widgets.dart';
export 'src/temporal_test_matchers.dart';
export 'src/temporal_widget_observer.dart';
export 'src/widget_property_runner.dart';
