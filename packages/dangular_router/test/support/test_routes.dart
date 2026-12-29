import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/widgets.dart';
import 'package:fp_path/fp_path.dart';

class TestRoute extends NavigationRoute {
  TestRoute(this.name, {CanonicalPath<Object?>? path, this.child})
    : path = path ?? (PatternPath.root / name).toCanonical();
  final String name;
  @override
  IdentityKey get key => ValueIdentityKey<String>(name);
  @override
  final CanonicalPath<Object?> path;
  final Widget? child;
  @override
  PatternPath<Object?> get patternPath => path.toPattern();
  @override
  Page<dynamic> buildPage(LocalKey pageKey) => PageRouteBuilderPage(
    key: pageKey,
    name: name,
    child: child ?? Text(name, textDirection: TextDirection.ltr),
  );
}

class PageRouteBuilderPage extends Page<void> {
  const PageRouteBuilderPage({
    required super.key,
    required super.name,
    required this.child,
  });
  final Widget child;
  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
    settings: this,
    transitionDuration: const Duration(milliseconds: 100),
    reverseTransitionDuration: const Duration(milliseconds: 100),
    pageBuilder: (_, _, _) => child,
  );
}

final class ObservedRouter extends RouterStateMachine {
  ObservedRouter({
    required super.initialRoutes,
    super.extraCommands,
    super.parser,
    super.resolver,
  });
  final errors = <Object>[];
  @override
  void onError(Object error, StackTrace stackTrace) => errors.add(error);
}
