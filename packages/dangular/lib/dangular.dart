/// Full-stack Flutter umbrella for the `dangular` suite, `fp_*` core
/// libraries, `fp_di_flutter`, and `assert`-only temporal scopes/observers.
///
/// Import `package:dangular/testing.dart` in tests for
/// `StateMachineVerifier`, `ModelChecker`, `TemporalGenerator`,
/// `TemporalTestZone`, and Flutter temporal matchers.
library;

export 'package:dangular_fp_di/dangular_fp_di.dart';
export 'package:dangular_overlay/dangular_overlay.dart';
export 'package:dangular_router/dangular_router.dart';
export 'package:dangular_view_model/dangular_view_model.dart';
export 'package:fp_cancel/fp_cancel.dart';
export 'package:fp_di/fp_di.dart';
export 'package:fp_di_flutter/fp_di_flutter.dart';
export 'package:fp_path/fp_path.dart';
export 'package:temporal_prop/formula.dart';
export 'package:temporal_prop/runtime.dart'
    show TemporalMonitor, TemporalRegistry, TemporalSink;
export 'package:temporal_prop/trace.dart';
export 'package:temporal_prop_flutter/temporal_prop_flutter.dart'
    show TemporalNavigatorObserver, TemporalWidgetObserver, TemporalWidgetScope;

export 'contract.dart';
export 'src/scope/di_view_model_scope.dart';
export 'src/session/fp_di_session_router_controller.dart';
export 'src/temporal/temporal_router_visibility_observer.dart';
export 'src/temporal/temporal_view_model_observer.dart';
export 'src/temporal/temporal_view_model_scope.dart';
