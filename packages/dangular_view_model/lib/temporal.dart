/// Pure contract-only temporal specification surface for `dangular_view_model`.
///
/// Re-exports `package:dangular_state_machine/temporal.dart` and
/// `package:fp_listenable/temporal.dart` alongside Flutter [ViewModel]
/// temporal contracts with zero runtime monitors.
library;

export 'package:dangular_state_machine/temporal.dart';
export 'package:fp_listenable/temporal.dart';

export 'src/temporal/view_model_temporal.dart';
