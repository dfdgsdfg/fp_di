/// Test-only temporal observation utilities for `dangular_view_model`.
///
/// Import this entrypoint inside tests or debug-only test harnesses; never
/// import it in production libraries.
library;

export 'package:dangular_state_machine/testing.dart';
export 'package:fp_listenable/testing.dart';

export 'src/testing/temporal_view_model_observer.dart';
export 'src/testing/view_model_temporal_observer.dart';
export 'temporal.dart';
