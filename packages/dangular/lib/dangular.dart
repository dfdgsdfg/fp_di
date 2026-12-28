/// Full-stack Flutter umbrella for the `dangular` suite, `fp_*` core
/// libraries, and `fp_di_flutter`.
///
/// Import `package:dangular/temporal.dart` for pure contract-only temporal
/// specifications, and import `package:dangular/testing.dart` in tests for
/// observers, `TemporalViewModelScope`, `StateMachineVerifier`, `ModelChecker`,
/// `TemporalGenerator`, `TemporalTestZone`, and Flutter temporal matchers.
library;

export 'package:dangular_fp_di/dangular_fp_di.dart';
export 'package:dangular_overlay/dangular_overlay.dart';
export 'package:dangular_router/dangular_router.dart';
export 'package:dangular_view_model/dangular_view_model.dart';
export 'package:fp_cancel/fp_cancel.dart';
export 'package:fp_di/fp_di.dart';
export 'package:fp_di_flutter/fp_di_flutter.dart';
export 'package:fp_key/fp_key.dart';
export 'package:fp_key_flutter/fp_key_flutter.dart';
export 'package:fp_path/fp_path.dart';

export 'contract.dart';
export 'src/scope/di_view_model_scope.dart';
export 'src/session/fp_di_session_router_controller.dart';
export 'src/session/session_router_proxy.dart';
