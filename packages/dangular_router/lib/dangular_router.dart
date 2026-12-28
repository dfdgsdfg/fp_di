/// Queued, typed Flutter navigation and session lifecycle primitives.
library;

export 'contract.dart';
export 'src/coordination/router_plan_steps.dart';
export 'src/delegate/popup_route_classifier.dart';
export 'src/delegate/route_exit_tracker.dart';
export 'src/delegate/route_transition.dart';
export 'src/delegate/router_delegate.dart';
export 'src/delegate/router_navigator_observer.dart';
export 'src/delegate/stray_modal_route_detector.dart';
export 'src/parser/pattern_route_parser.dart';
export 'src/route/router_modal_page.dart';
export 'src/route/router_pages.dart';
export 'src/router/route_scope_graph.dart';
export 'src/router/router_history_store.dart';
export 'src/router/router_proxy.dart' hide settleDroppedRouterEvent;
export 'src/router/router_state_machine.dart';
export 'src/router/router_supervisor.dart';
export 'src/router/session_router_proxy.dart';
