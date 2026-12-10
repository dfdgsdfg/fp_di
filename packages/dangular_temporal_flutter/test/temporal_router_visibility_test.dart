import 'package:dangular_router/dangular_router.dart';
import 'package:dangular_temporal_flutter/dangular_temporal_flutter.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fp_path/fp_path.dart';
import 'package:temporal_prop/temporal_prop.dart';
import 'package:temporal_prop_flutter/temporal_prop_flutter.dart';

class TestRoute extends AppRoute {
  const TestRoute(this.key);
  @override
  final String key;
  @override
  PatternPath<()> get patternPath => PatternPath.root / key;
  @override
  CanonicalPath<()> get path => patternPath.toCanonical();
  @override
  Page<dynamic> buildPage(LocalKey pageKey) => throw UnimplementedError();
}

void main() {
  setUp(() => TemporalRegistry.enabled = true);
  tearDown(() => TemporalRegistry.enabled = false);

  testWidgets(
    'push/pop visibility emits once and dispose removes the listener',
    (tester) async {
      final host = Object();
      TemporalRegistry.attachSpec<int, String, String, int, bool>(
        host,
        spec: () => const TemporalSpec.empty(),
      );
      final monitor =
          TemporalRegistry.monitorOf<int, String, String, int, bool>(host)!;
      final observer = TemporalWidgetObserver<int, String, String, int, bool>(
        host: host,
      )..attach();
      const home = TestRoute('home');
      final router = RouterStateMachine(initialRoutes: [home]);
      await router.init();
      final bridge = TemporalRouterVisibilityObserver.forPattern(
        router: router,
        widgetObserver: observer,
        patternPath: home.patternPath,
      );
      final start = monitor.trace.length;
      await router.pushRoute(const TestRoute('detail'));
      await router.pushRoute(const TestRoute('another'));
      await router.pop();
      expect(monitor.trace.length, start + 1);
      expect(
        monitor.trace.last.widget!.routePhase,
        RouteLifecyclePhase.covered,
      );
      await router.pop();
      expect(monitor.trace.length, start + 2);
      expect(monitor.trace.last.widget!.routePhase, RouteLifecyclePhase.top);
      await router.replaceTop(home);
      expect(monitor.trace.length, start + 2);
      bridge.dispose();
      bridge.dispose();
      await router.pushRoute(const TestRoute('detail'));
      expect(monitor.trace.length, start + 2);
      observer.detach();
      TemporalRegistry.detach(host);
      await router.dispose();
    },
  );

  testWidgets(
    'absent routes reset tracking and setStack transitions remain accurate',
    (tester) async {
      final host = Object();
      TemporalRegistry.attachSpec<int, String, String, int, bool>(
        host,
        spec: () => const TemporalSpec.empty(),
      );
      final monitor =
          TemporalRegistry.monitorOf<int, String, String, int, bool>(host)!;
      final observer = TemporalWidgetObserver<int, String, String, int, bool>(
        host: host,
      )..attach();
      const home = TestRoute('home');
      const detail = TestRoute('detail');
      final router = RouterStateMachine(initialRoutes: [home]);
      await router.init();
      final bridge = TemporalRouterVisibilityObserver(
        router: router,
        widgetObserver: observer,
        matchesRoute: (route) => route.key == 'home',
      );
      final start = monitor.trace.length;
      await router.setStack([detail]);
      expect(monitor.trace.length, start);
      await router.setStack([home]);
      expect(monitor.trace.length, start);
      await router.setStack([home, detail]);
      await router.setStack([home, const TestRoute('other')]);
      await router.setStack([home]);
      expect(monitor.trace.skip(start).map((s) => s.widget!.routePhase), [
        RouteLifecyclePhase.covered,
        RouteLifecyclePhase.top,
      ]);
      bridge.dispose();
      observer.detach();
      TemporalRegistry.detach(host);
      await router.dispose();
    },
  );
}
