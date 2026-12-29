/// Flutter widget temporal verification engine and `ScopeWidgetPbtActions`
/// for `fp_di_flutter`.
///
/// Kept isolated from `package:fp_di_flutter/fp_di_flutter.dart` so production
/// Flutter widgets incur zero `WidgetPbtAction` or `TemporalWidgetObserver`
/// overhead.
library;

export 'package:fp_di/verification.dart';
export 'package:temporal_prop_flutter/temporal_prop_flutter.dart'
    show
        ObservedStateGraph,
        TemporalAsyncZone,
        TemporalWidgetObserver,
        TemporalWidgetScope,
        WidgetPbtAction,
        WidgetPbtContext,
        WidgetPropertyRunResult,
        runWidgetPropertyTest,
        widgetPropertyTest;

export 'src/verification/scope_widget_pbt_actions.dart';
export 'temporal.dart';
export 'testing.dart';
