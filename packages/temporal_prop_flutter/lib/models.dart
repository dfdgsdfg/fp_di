/// Pure-Dart Flutter lifecycle models (`FlutterWidgetModel`,
/// `ElementTreeLifecycleModel`, `FlutterFrameSchedulerModel`, and
/// `GesturePointerFocusModel`) for `ComposedSystem` and `ModelChecker` without
/// initializing Flutter widget bindings.
library;

export 'package:temporal_prop/stdlib.dart'
    show FlutterWidgetModel, FlutterWidgetState, WidgetProfile;

export 'src/models/element_tree_lifecycle_model.dart';
export 'src/models/flutter_frame_scheduler_model.dart';
export 'src/models/flutter_pack_descriptor.dart';
export 'src/models/gesture_pointer_focus_model.dart';
