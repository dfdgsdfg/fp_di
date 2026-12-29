/// Flutter temporal verification engine, [ListenablePbtActions], and
/// [ListenableWidgetPbtActions] for `fp_listenable`.
///
/// Kept isolated from `package:fp_listenable/fp_listenable.dart` so production
/// Flutter widgets incur zero `WidgetPbtAction` or `TemporalWidgetObserver`
/// overhead.
library;

export 'package:fp_signal/verification.dart';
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

export 'src/verification/atomic_pbt_actions.dart';
export 'src/verification/listenable_widget_pbt_actions.dart';
export 'temporal.dart';
export 'testing.dart';
