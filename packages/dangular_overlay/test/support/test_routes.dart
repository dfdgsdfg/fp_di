import 'package:dangular_router/dangular_router.dart';
import 'package:flutter/widgets.dart';
import 'package:fp_path/fp_path.dart';

class TestAppRoute extends NavigationRoute {
  TestAppRoute(this.name, {CanonicalPath<Object?>? path})
    : path = path ?? (PatternPath.root / name).toCanonical();
  final String name;
  @override
  IdentityKey get key => ValueIdentityKey<String>(name);
  @override
  final CanonicalPath<Object?> path;
  @override
  PatternPath<Object?> get patternPath => path.toPattern();
  @override
  Page<dynamic> buildPage(LocalKey pageKey) => TestPage(key: pageKey);
}

class TestPage extends Page<void> {
  const TestPage({required super.key});
  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
    settings: this,
    pageBuilder: (_, _, _) => const SizedBox(),
  );
}

Widget content(BuildContext context) => const SizedBox(width: 50, height: 50);
