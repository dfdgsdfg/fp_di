/// Test and debug-time runtime monitoring barrel for `dangular`.
///
/// Exports pure runtime observers and fakes backed only by
/// `temporal_prop_core/runtime.dart`, with zero `temporal_prop` or
/// `temporal_prop_flutter` verification engine dependencies.
library;

export 'package:dangular_overlay/testing.dart';
export 'package:dangular_router/testing.dart';
export 'package:dangular_state_machine/testing.dart';
export 'package:dangular_view_model/dangular_view_model.dart'
    show FakeViewModel;
export 'package:dangular_view_model/testing.dart';
export 'package:fp_di/testing.dart';
export 'package:fp_di_flutter/testing.dart';
export 'package:fp_listenable/testing.dart';
export 'package:fp_signal/testing.dart';

export 'temporal.dart';
