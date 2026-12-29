/// Verification, runtime monitoring, and testing barrel for `dangular`.
///
/// Exports `dangular_state_machine/verification.dart`,
/// `dangular_view_model/testing.dart`, `fp_di/testing.dart`, `FakeViewModel`,
/// `TemporalViewModelScope`, `TemporalViewModelObserver`,
/// `TemporalRouterVisibilityObserver`, `ViewModelPbtActions`,
/// `ViewModelWidgetPbtActions`, `RouterPbtActions`, `OverlayPbtActions`,
/// `SessionRouterPbtActions`, `RouterOverlayWidgetPbtActions`,
/// `temporal_prop`, and `temporal_prop_flutter` test helpers/matchers.
library;

export 'package:dangular_state_machine/verification.dart';
export 'package:dangular_view_model/dangular_view_model.dart'
    show FakeViewModel;
export 'package:dangular_view_model/testing.dart';
export 'package:fp_di/testing.dart';
export 'package:temporal_prop/temporal_prop.dart';
export 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

export 'src/temporal/overlay_pbt_actions.dart';
export 'src/temporal/router_overlay_widget_pbt_actions.dart';
export 'src/temporal/router_pbt_actions.dart';
export 'src/temporal/session_router_pbt_actions.dart';
export 'src/temporal/temporal_router_visibility_observer.dart';
export 'src/temporal/temporal_view_model_observer.dart';
export 'src/temporal/temporal_view_model_scope.dart';
export 'src/temporal/view_model_pbt_actions.dart';
export 'src/temporal/view_model_widget_pbt_actions.dart';
export 'temporal.dart';
