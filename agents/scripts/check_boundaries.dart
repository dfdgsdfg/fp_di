// Enforces package dependency and import boundaries for the dangular workspace.
//
// Usage: dart run agents/scripts/check_boundaries.dart
//
// Checks:
// 1. Pure Dart packages (`fp_cancel`, `fp_path`, `dangular_state_machine`,
//    `dangular_fp_di`) have no Flutter, `dart:ui`, or
//    `provider` dependencies or imports.
// 2. Zero-dependency base packages (`fp_cancel`, `fp_key`) declare no runtime
//    `dependencies:` in pubspec.yaml; `fp_path` depends only on `fp_key`;
//    `dangular_state_machine` depends only on `fp_cancel`, `fp_key`,
//    `fp_signal`, and `temporal_prop_core`, and its runtime barrels do not
//    export `temporal.dart`, `testing.dart`, or verification drivers.
// 3. Core suite packages MUST NOT depend on or import `fp_di`,
//    `fp_di_flutter`, `temporal_prop`, or `temporal_prop_flutter` in runtime
//    libraries (`lib/`).
// 4. Binding packages MUST stay mutually isolated (`fp_di` bindings MUST NOT
//    depend on `temporal_prop`, and vice versa) and `provider`-free.
// 5. No package imports another workspace or sibling package's `src/`
//    internals.
// 6. `dangular_router` MUST NOT depend on or import `dangular_overlay`.
// 7. `dangular_view_model` MUST NOT depend on `provider`,
//    `dangular_router`, or `dangular_overlay`.
// 8. Every `contract.dart` under `packages/dangular/lib/` or
//    `packages/dangular_*/lib/` imports/exports only SDK, allowed
//    kernel/Flutter/signal/temporal contracts, or other contract files, and
//    forms a cycle-free DAG.
// 9. `packages/dangular/lib/dangular.dart` and `contract.dart` do not leak
//    verification/testing APIs (`testing.dart`, `verification.dart`,
//    `ModelChecker`, `TemporalGenerator`, or `widgetPropertyTest`).
import 'dart:io';

const _workspacePackages = <String>[
  'fp_cancel',
  'fp_key',
  'fp_key_flutter',
  'fp_path',
  'dangular_state_machine',
  'dangular_view_model',
  'dangular_router',
  'dangular_overlay',
  'dangular_fp_di',
  'dangular',
];

const _siblingPublicPackages = <String>[
  'fp_di',
  'fp_di_flutter',
  'fp_signal',
  'fp_listenable',
  'temporal_prop_core',
  'temporal_prop',
  'temporal_prop_flutter',
];

const _coreSuitePackages = <String>{
  'fp_cancel',
  'fp_key',
  'fp_key_flutter',
  'fp_path',
  'dangular_state_machine',
  'dangular_view_model',
  'dangular_router',
  'dangular_overlay',
};

const _pureDartPackages = <String>{
  'fp_cancel',
  'fp_key',
  'fp_path',
  'dangular_state_machine',
  'dangular_fp_di',
};

const _zeroDepPackages = <String>{'fp_cancel', 'fp_key'};

const _fpDiBindingPackages = <String>{'dangular_fp_di'};

final _importOrExportPattern = RegExp(
  r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

void main() {
  final root = _findRepositoryRoot();
  final errors = <String>[];

  for (final pkg in _workspacePackages) {
    final pkgDir = Directory('${root.path}/packages/$pkg');
    if (!pkgDir.existsSync()) {
      errors.add('packages/$pkg: directory missing');
      continue;
    }

    final pubspec = File('${pkgDir.path}/pubspec.yaml');
    if (!pubspec.existsSync()) {
      errors.add('packages/$pkg/pubspec.yaml: file missing');
      continue;
    }

    final runtimeDeps = _parseRuntimeDependencies(pubspec.readAsStringSync());

    if (_zeroDepPackages.contains(pkg) && runtimeDeps.isNotEmpty) {
      errors.add(
        'packages/$pkg/pubspec.yaml: expected zero runtime dependencies, '
        'found ${runtimeDeps.join(', ')}',
      );
    }

    if (runtimeDeps.contains('provider')) {
      errors.add('packages/$pkg/pubspec.yaml: MUST NOT depend on provider');
    }

    if (_pureDartPackages.contains(pkg)) {
      if (runtimeDeps.contains('flutter')) {
        errors.add(
          'packages/$pkg/pubspec.yaml: pure Dart package MUST NOT depend on '
          'flutter',
        );
      }
    }

    if (_coreSuitePackages.contains(pkg)) {
      for (final forbidden in const [
        'fp_di',
        'fp_di_flutter',
        'temporal_prop',
        'temporal_prop_flutter',
        'dangular_fp_di',
        'dangular',
      ]) {
        if (runtimeDeps.contains(forbidden)) {
          errors.add(
            'packages/$pkg/pubspec.yaml: core suite package MUST NOT depend '
            'on $forbidden',
          );
        }
      }
    }

    if (_fpDiBindingPackages.contains(pkg)) {
      for (final forbidden in const [
        'temporal_prop',
        'temporal_prop_flutter',
        'dangular',
      ]) {
        if (runtimeDeps.contains(forbidden)) {
          errors.add(
            'packages/$pkg/pubspec.yaml: fp_di binding MUST NOT depend on '
            '$forbidden',
          );
        }
      }
    }

    if (pkg == 'fp_key_flutter') {
      final unexpected = runtimeDeps.difference({'flutter', 'fp_key'});
      if (unexpected.isNotEmpty || !runtimeDeps.contains('fp_key')) {
        errors.add(
          'packages/$pkg/pubspec.yaml: expected runtime dependencies '
          'flutter and fp_key only, found ${runtimeDeps.join(', ')}',
        );
      }
    }

    if (pkg == 'fp_path') {
      final unexpected = runtimeDeps.difference({'fp_key'});
      if (unexpected.isNotEmpty || !runtimeDeps.contains('fp_key')) {
        errors.add(
          'packages/$pkg/pubspec.yaml: expected runtime dependency '
          'fp_key only, found ${runtimeDeps.join(', ')}',
        );
      }
    }

    if (pkg == 'dangular_state_machine') {
      const allowed = {
        'fp_cancel',
        'fp_key',
        'fp_signal',
        'temporal_prop_core',
      };
      final unexpected = runtimeDeps.difference(allowed);
      final missing = allowed.difference(runtimeDeps);
      if (unexpected.isNotEmpty || missing.isNotEmpty) {
        errors.add(
          'packages/$pkg/pubspec.yaml: expected runtime dependencies '
          'fp_cancel, fp_key, fp_signal, temporal_prop_core only, '
          'found ${runtimeDeps.join(', ')}',
        );
      }
    }

    if (pkg == 'dangular') {
      for (final forbidden in const [
        'temporal_prop',
        'temporal_prop_flutter',
      ]) {
        if (runtimeDeps.contains(forbidden)) {
          errors.add(
            'packages/$pkg/pubspec.yaml: runtime dependencies MUST NOT '
            'include $forbidden (keep in dev_dependencies)',
          );
        }
      }
    }

    if (pkg == 'dangular_view_model') {
      final unexpected = runtimeDeps.difference({
        'dangular_state_machine',
        'flutter',
        'fp_key_flutter',
        'fp_listenable',
        'temporal_prop_core',
      });
      if (unexpected.isNotEmpty) {
        errors.add(
          'packages/$pkg/pubspec.yaml: unexpected runtime dependencies '
          '${unexpected.join(', ')}',
        );
      }
      for (final forbidden in const [
        'provider',
        'dangular_router',
        'dangular_overlay',
      ]) {
        if (runtimeDeps.contains(forbidden)) {
          errors.add(
            'packages/$pkg/pubspec.yaml: MUST NOT depend on $forbidden',
          );
        }
      }
    }

    if (pkg == 'dangular_router' && runtimeDeps.contains('dangular_overlay')) {
      errors.add(
        'packages/dangular_router/pubspec.yaml: MUST NOT depend on '
        'dangular_overlay',
      );
    }

    for (final sub in const ['lib', 'test']) {
      final dir = Directory('${pkgDir.path}/$sub');
      if (!dir.existsSync()) continue;
      for (final entity in dir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final rel = entity.path.substring(root.path.length + 1);
        final text = entity.readAsStringSync();
        for (final match in _importOrExportPattern.allMatches(text)) {
          final uri = match.group(1)!;
          if (_pureDartPackages.contains(pkg) &&
              (uri.startsWith('package:flutter/') ||
                  uri == 'dart:ui' ||
                  uri.startsWith('package:provider/'))) {
            errors.add('$rel: pure Dart package imports forbidden URI $uri');
          }
          if (uri.startsWith('package:provider/')) {
            errors.add('$rel: workspace package MUST NOT import $uri');
          }
          if (pkg == 'dangular_router' &&
              uri.startsWith('package:dangular_overlay/')) {
            errors.add('$rel: dangular_router MUST NOT import $uri');
          }
          if (_coreSuitePackages.contains(pkg)) {
            for (final forbidden in [
              'fp_di',
              'fp_di_flutter',
              if (sub != 'test') 'temporal_prop',
              if (sub != 'test') 'temporal_prop_flutter',
              'dangular_fp_di',
              'dangular',
            ]) {
              if (uri.startsWith('package:$forbidden/')) {
                errors.add('$rel: core suite package MUST NOT import $uri');
              }
            }
          }
          for (final other in <String>[
            ..._workspacePackages,
            ..._siblingPublicPackages,
          ]) {
            if (other == pkg) continue;
            if (uri.startsWith('package:$other/src/')) {
              errors.add('$rel: cross-package src/ import forbidden: $uri');
            }
          }
        }
      }
    }
  }

  _checkStateMachineBarrelIsolation(root, errors);
  _checkViewModelTemporalBoundaries(root, errors);
  _checkRouterTemporalBoundaries(root, errors);
  _checkOverlayTemporalBoundaries(root, errors);
  _checkDangularBarrelIsolation(root, errors);
  _checkFpDiTemporalBoundaries(root, errors);
  _checkSignalTemporalBoundaries(root, errors);
  _checkAcyclicImports(root, 'packages/dangular_fp_di/lib', errors);
  _checkAcyclicImports(root, 'packages/fp_signal/lib', errors);
  _checkAcyclicImports(root, 'packages/fp_listenable/lib', errors);
  _checkAcyclicImports(root, 'packages/fp_di_flutter/lib', errors);
  _checkTestDirectoryBoundaries(root, errors);
  final contracts = _checkContractDag(root, errors);

  if (errors.isNotEmpty) {
    for (final error in errors) {
      stderr.writeln('ERROR: $error');
    }
    exitCode = 1;
    return;
  }

  stdout.writeln(
    'OK boundaries verified for ${_workspacePackages.length} packages '
    '($contracts contract files, acyclic DAG)',
  );
}

void _checkStateMachineBarrelIsolation(Directory root, List<String> errors) {
  final rootPrefix = '${root.path}/';
  final smLib = Directory('${root.path}/packages/dangular_state_machine/lib');
  if (!smLib.existsSync()) return;

  for (final entity in smLib.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final rel = entity.path.substring(rootPrefix.length);
    final text = entity.readAsStringSync();
    final isCore =
        rel ==
            'packages/dangular_state_machine/lib/dangular_state_machine.dart' ||
        rel == 'packages/dangular_state_machine/lib/contract.dart' ||
        rel.startsWith('packages/dangular_state_machine/lib/src/cancel/') ||
        rel.startsWith('packages/dangular_state_machine/lib/src/command/') ||
        rel.startsWith(
          'packages/dangular_state_machine/lib/src/coordination/',
        ) ||
        rel.startsWith('packages/dangular_state_machine/lib/src/machine/') ||
        rel.startsWith('packages/dangular_state_machine/lib/src/mixins/') ||
        rel.startsWith('packages/dangular_state_machine/lib/src/state/') ||
        rel.startsWith('packages/dangular_state_machine/lib/src/supervisor/');
    final isTemporal =
        rel == 'packages/dangular_state_machine/lib/temporal.dart' ||
        rel.startsWith('packages/dangular_state_machine/lib/src/temporal/');
    final isTesting =
        rel == 'packages/dangular_state_machine/lib/testing.dart' ||
        rel.startsWith('packages/dangular_state_machine/lib/src/testing/');

    for (final match in _importOrExportPattern.allMatches(text)) {
      final uri = match.group(1)!;
      if (uri.startsWith('package:temporal_prop/') ||
          uri.startsWith('package:temporal_prop_flutter/') ||
          uri.contains('verification.dart') ||
          uri.contains('src/verification/')) {
        errors.add(
          '$rel: dangular_state_machine lib MUST NOT import/export $uri',
        );
      }
      if (isCore &&
          (uri.startsWith('package:temporal_prop') ||
              uri.contains('temporal.dart') ||
              uri.contains('testing.dart') ||
              uri.contains('verification') ||
              uri.contains('src/temporal/') ||
              uri.contains('src/testing/') ||
              uri.contains('src/verification/'))) {
        errors.add(
          '$rel: core dangular_state_machine barrel MUST NOT import/export $uri',
        );
      }
      if (isTemporal &&
          (uri == 'package:temporal_prop_core/runtime.dart' ||
              uri == 'package:temporal_prop_core/temporal_prop_core.dart' ||
              uri.startsWith('package:temporal_prop/') ||
              uri == 'package:fp_signal/testing.dart' ||
              uri.contains('runtime/') ||
              uri.contains('testing.dart') ||
              uri.contains('verification') ||
              uri.contains('src/testing/'))) {
        errors.add(
          '$rel: dangular_state_machine temporal contract MUST NOT '
          'import/export $uri',
        );
      }
      if (isTesting &&
          (uri.startsWith('package:temporal_prop/') ||
              uri.contains('verification'))) {
        errors.add(
          '$rel: dangular_state_machine testing barrel MUST NOT '
          'import/export $uri',
        );
      }
    }
    if (rel == 'packages/dangular_state_machine/lib/temporal.dart') {
      final contractExport = RegExp(
        r'''export\s+['"]package:temporal_prop_core/contract\.dart['"]([^;]*);''',
        multiLine: true,
      ).firstMatch(text);
      if (contractExport == null ||
          !contractExport.group(1)!.contains('show')) {
        errors.add(
          '$rel: temporal_prop_core/contract.dart re-export MUST use '
          'explicit show restrictions',
        );
      }
    }
  }

  _checkSrcLayerDependencies(
    root,
    'packages/dangular_state_machine/lib/src',
    const <String, Set<String>>{
      'cancel': <String>{},
      'state': <String>{},
      'coordination': <String>{'cancel'},
      'command': <String>{'cancel', 'state'},
      'machine': <String>{'cancel', 'command', 'coordination', 'state'},
      'mixins': <String>{'cancel', 'machine'},
      'supervisor': <String>{'cancel', 'command', 'machine', 'state'},
      'temporal': <String>{'cancel', 'coordination', 'machine'},
      'testing': <String>{
        'cancel',
        'command',
        'coordination',
        'machine',
        'mixins',
        'state',
        'supervisor',
        'temporal',
      },
    },
    errors,
    contractOnlyTargets: const <String, Set<String>>{
      'temporal': <String>{'cancel', 'coordination', 'machine'},
    },
  );
  _checkAcyclicImports(root, 'packages/dangular_state_machine/lib', errors);
  _checkAcyclicImports(
    root,
    'packages/dangular_state_machine/test/support/verification',
    errors,
  );
}

void _checkViewModelTemporalBoundaries(Directory root, List<String> errors) {
  final rootPrefix = '${root.path}/';
  final vmLib = Directory('${root.path}/packages/dangular_view_model/lib');
  if (!vmLib.existsSync()) return;

  for (final entity in vmLib.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final rel = entity.path.substring(rootPrefix.length);
    final text = entity.readAsStringSync();
    final isCore =
        rel == 'packages/dangular_view_model/lib/dangular_view_model.dart' ||
        rel == 'packages/dangular_view_model/lib/contract.dart' ||
        (rel.startsWith('packages/dangular_view_model/lib/src/') &&
            !rel.startsWith('packages/dangular_view_model/lib/src/temporal/') &&
            !rel.startsWith('packages/dangular_view_model/lib/src/testing/'));
    final isTemporal =
        rel == 'packages/dangular_view_model/lib/temporal.dart' ||
        rel.startsWith('packages/dangular_view_model/lib/src/temporal/');
    final isTesting =
        rel == 'packages/dangular_view_model/lib/testing.dart' ||
        rel.startsWith('packages/dangular_view_model/lib/src/testing/');

    for (final match in _importOrExportPattern.allMatches(text)) {
      final uri = match.group(1)!;
      if (uri.startsWith('package:temporal_prop/') ||
          uri.startsWith('package:temporal_prop_flutter/')) {
        errors.add('$rel: dangular_view_model MUST NOT import/export $uri');
      }
      if (isCore &&
          (uri.startsWith('package:temporal_prop_core/') ||
              uri == 'package:dangular_state_machine/temporal.dart' ||
              uri == 'package:dangular_state_machine/testing.dart' ||
              uri == 'package:fp_listenable/temporal.dart' ||
              uri == 'package:fp_listenable/testing.dart' ||
              uri.contains('temporal.dart') ||
              uri.contains('testing.dart') ||
              uri.contains('src/temporal/') ||
              uri.contains('src/testing/'))) {
        errors.add(
          '$rel: core dangular_view_model barrel MUST NOT import/export $uri',
        );
      }
      if (isTemporal &&
          (uri == 'package:temporal_prop_core/runtime.dart' ||
              uri == 'package:temporal_prop_core/temporal_prop_core.dart' ||
              uri == 'package:dangular_state_machine/testing.dart' ||
              uri == 'package:fp_listenable/testing.dart' ||
              uri.contains('testing.dart') ||
              uri.contains('runtime.dart') ||
              uri.contains('src/testing/'))) {
        errors.add(
          '$rel: dangular_view_model temporal contract MUST NOT '
          'import/export $uri',
        );
      }
      if (isTesting && uri.startsWith('package:temporal_prop/')) {
        errors.add(
          '$rel: dangular_view_model testing barrel MUST NOT import/export $uri',
        );
      }
      if ((rel.startsWith('packages/dangular_view_model/lib/src/view_model/') ||
              isTesting) &&
          uri.startsWith('package:flutter/widgets')) {
        errors.add('$rel: dangular_view_model layer MUST NOT import $uri');
      }
    }
  }

  _checkSrcLayerDependencies(
    root,
    'packages/dangular_view_model/lib/src',
    const <String, Set<String>>{
      'view_model': <String>{},
      'widget': <String>{'view_model'},
      'temporal': <String>{'view_model'},
      'testing': <String>{'temporal', 'view_model'},
    },
    errors,
    disallowRootFiles: true,
    contractOnlyTargets: const <String, Set<String>>{
      'temporal': <String>{'view_model'},
    },
  );
  _checkAcyclicImports(root, 'packages/dangular_view_model/lib', errors);
}

void _checkRouterTemporalBoundaries(Directory root, List<String> errors) {
  final rootPrefix = '${root.path}/';
  final routerLib = Directory('${root.path}/packages/dangular_router/lib');
  if (!routerLib.existsSync()) return;

  for (final entity in routerLib.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final rel = entity.path.substring(rootPrefix.length);
    final text = entity.readAsStringSync();
    final isTemporal = rel == 'packages/dangular_router/lib/temporal.dart';
    final isTesting = rel == 'packages/dangular_router/lib/testing.dart';
    final isCore = !isTemporal && !isTesting;

    for (final match in _importOrExportPattern.allMatches(text)) {
      final uri = match.group(1)!;
      if (uri.startsWith('package:temporal_prop/') ||
          uri.startsWith('package:temporal_prop_flutter/') ||
          uri.startsWith('package:temporal_prop_core/') ||
          uri.contains('verification')) {
        errors.add('$rel: dangular_router lib MUST NOT import/export $uri');
      }
      if (isCore &&
          (uri == 'package:dangular_state_machine/temporal.dart' ||
              uri == 'package:dangular_state_machine/testing.dart' ||
              uri.contains('temporal.dart') ||
              uri.contains('testing.dart'))) {
        errors.add(
          '$rel: core dangular_router barrel MUST NOT import/export $uri',
        );
      }
      if (isTemporal &&
          (uri == 'package:dangular_state_machine/testing.dart' ||
              uri.contains('testing.dart') ||
              uri.contains('runtime.dart'))) {
        errors.add(
          '$rel: dangular_router temporal contract MUST NOT import/export $uri',
        );
      }
    }
  }

  _checkSrcLayerDependencies(
    root,
    'packages/dangular_router/lib/src',
    const <String, Set<String>>{
      'route': <String>{},
      'parser': <String>{'route'},
      'resolver': <String>{'parser', 'route'},
      'router': <String>{'parser', 'resolver', 'route'},
      'coordination': <String>{'route', 'router'},
      'delegate': <String>{'resolver', 'route', 'router'},
    },
    errors,
    disallowRootFiles: true,
    contractOnlyTargets: const <String, Set<String>>{
      'parser': <String>{'route'},
      'resolver': <String>{'parser', 'route'},
      'router': <String>{'parser', 'resolver', 'route'},
      'coordination': <String>{'route', 'router'},
      'delegate': <String>{'resolver', 'route', 'router'},
    },
  );
  _checkAcyclicImports(root, 'packages/dangular_router/lib', errors);
}

void _checkOverlayTemporalBoundaries(Directory root, List<String> errors) {
  final rootPrefix = '${root.path}/';
  final overlayLib = Directory('${root.path}/packages/dangular_overlay/lib');
  if (!overlayLib.existsSync()) return;

  for (final entity in overlayLib.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final rel = entity.path.substring(rootPrefix.length);
    final text = entity.readAsStringSync();
    final isTemporal = rel == 'packages/dangular_overlay/lib/temporal.dart';
    final isTesting = rel == 'packages/dangular_overlay/lib/testing.dart';
    final isCore = !isTemporal && !isTesting;

    for (final match in _importOrExportPattern.allMatches(text)) {
      final uri = match.group(1)!;
      if (uri.startsWith('package:temporal_prop/') ||
          uri.startsWith('package:temporal_prop_flutter/') ||
          uri.startsWith('package:temporal_prop_core/') ||
          uri.contains('verification')) {
        errors.add('$rel: dangular_overlay lib MUST NOT import/export $uri');
      }
      if (isCore &&
          (uri == 'package:dangular_router/temporal.dart' ||
              uri == 'package:dangular_router/testing.dart' ||
              uri == 'package:dangular_state_machine/temporal.dart' ||
              uri == 'package:dangular_state_machine/testing.dart' ||
              uri.contains('temporal.dart') ||
              uri.contains('testing.dart'))) {
        errors.add(
          '$rel: core dangular_overlay barrel MUST NOT import/export $uri',
        );
      }
      if (isTemporal &&
          (uri == 'package:dangular_router/testing.dart' ||
              uri == 'package:dangular_state_machine/testing.dart' ||
              uri.contains('testing.dart') ||
              uri.contains('runtime.dart'))) {
        errors.add(
          '$rel: dangular_overlay temporal contract MUST NOT '
          'import/export $uri',
        );
      }
    }
  }

  _checkSrcLayerDependencies(
    root,
    'packages/dangular_overlay/lib/src',
    const <String, Set<String>>{
      'route': <String>{},
      'navigator': <String>{'route'},
      'page': <String>{'route'},
      'scheduler': <String>{'page', 'route'},
      'mediator': <String>{'navigator', 'page', 'route', 'scheduler'},
      'coordination': <String>{'navigator', 'page', 'route', 'scheduler'},
      'widget': <String>{'navigator', 'page', 'route'},
    },
    errors,
    disallowRootFiles: true,
    contractOnlyTargets: const <String, Set<String>>{
      'navigator': <String>{'route'},
      'page': <String>{'route'},
      'scheduler': <String>{'page', 'route'},
      'mediator': <String>{'navigator', 'page', 'route', 'scheduler'},
      'coordination': <String>{'navigator', 'page', 'route', 'scheduler'},
      'widget': <String>{'navigator', 'route'},
    },
  );
  _checkAcyclicImports(root, 'packages/dangular_overlay/lib', errors);
}

void _checkDangularBarrelIsolation(Directory root, List<String> errors) {
  const runtimeBarrels = <String>[
    'packages/dangular/lib/dangular.dart',
    'packages/dangular/lib/contract.dart',
  ];
  for (final rel in runtimeBarrels) {
    final file = File('${root.path}/$rel');
    if (!file.existsSync()) continue;
    final text = file.readAsStringSync();
    for (final match in _importOrExportPattern.allMatches(text)) {
      final uri = match.group(1)!;
      if (uri == 'testing.dart' ||
          uri.endsWith('/testing.dart') ||
          uri == 'temporal.dart' ||
          uri.endsWith('/temporal.dart') ||
          uri.contains('src/temporal/') ||
          uri.contains('verification') ||
          uri.startsWith('package:temporal_prop')) {
        errors.add(
          '$rel: runtime barrel MUST NOT export temporal/verification URI $uri',
        );
      }
    }
    if (text.contains('isTemporalViolation') ||
        text.contains('containsTemporalViolation') ||
        text.contains('widgetPropertyTest')) {
      errors.add(
        '$rel: runtime barrel MUST NOT export temporal_prop_flutter test '
        'matchers or runners',
      );
    }
  }

  final dangularLib = Directory('${root.path}/packages/dangular/lib');
  if (dangularLib.existsSync()) {
    for (final entity in dangularLib.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final rel = entity.path.substring(root.path.length + 1);
      final text = entity.readAsStringSync();
      for (final match in _importOrExportPattern.allMatches(text)) {
        final uri = match.group(1)!;
        if (uri.startsWith('package:temporal_prop/') ||
            uri.startsWith('package:temporal_prop_flutter/') ||
            uri.contains('verification.dart') ||
            uri.contains('src/verification/')) {
          errors.add('$rel: dangular lib MUST NOT import/export $uri');
        }
        if ((rel.startsWith('packages/dangular/lib/src/scope/') ||
                rel.startsWith('packages/dangular/lib/src/session/')) &&
            (uri.startsWith('package:temporal_prop') ||
                uri.contains('testing.dart') ||
                uri.contains('src/testing/') ||
                uri.contains('verification'))) {
          errors.add('$rel: dangular runtime src/ MUST NOT import/export $uri');
        }
      }
    }
  }

  _checkSrcLayerDependencies(
    root,
    'packages/dangular/lib/src',
    const <String, Set<String>>{'scope': <String>{}, 'session': <String>{}},
    errors,
    disallowRootFiles: true,
  );
  _checkAcyclicImports(root, 'packages/dangular/lib', errors);

  final dangularTemporal = File(
    '${root.path}/packages/dangular/lib/temporal.dart',
  );
  if (dangularTemporal.existsSync()) {
    final text = dangularTemporal.readAsStringSync();
    for (final match in _importOrExportPattern.allMatches(text)) {
      final uri = match.group(1)!;
      if (uri.contains('runtime.dart') ||
          uri.contains('testing.dart') ||
          uri.startsWith('package:temporal_prop/') ||
          uri.startsWith('package:temporal_prop_flutter/')) {
        errors.add(
          'packages/dangular/lib/temporal.dart: contract barrel MUST NOT '
          'export $uri',
        );
      }
    }
  }
}

void _checkFpDiTemporalBoundaries(Directory root, List<String> errors) {
  final rootPrefix = '${root.path}/';

  final diPubspec = File('${root.path}/packages/fp_di/pubspec.yaml');
  if (diPubspec.existsSync()) {
    final deps = _parseRuntimeDependencies(diPubspec.readAsStringSync());
    final unexpected = deps.difference(const {
      'fp_cancel',
      'fp_key',
      'temporal_prop_core',
    });
    if (unexpected.isNotEmpty) {
      errors.add(
        'packages/fp_di/pubspec.yaml: unexpected runtime dependencies '
        '${unexpected.join(', ')}',
      );
    }
  }

  final diLib = Directory('${root.path}/packages/fp_di/lib');
  if (diLib.existsSync()) {
    for (final entity in diLib.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final rel = entity.path.substring(rootPrefix.length);
      final text = entity.readAsStringSync();
      final isCore =
          rel == 'packages/fp_di/lib/fp_di.dart' ||
          rel == 'packages/fp_di/lib/contract.dart' ||
          rel == 'packages/fp_di/lib/tooling.dart' ||
          rel.startsWith('packages/fp_di/lib/src/model/') ||
          rel.startsWith('packages/fp_di/lib/src/core/') ||
          rel.startsWith('packages/fp_di/lib/src/runtime/');
      final isModel = rel.startsWith('packages/fp_di/lib/src/model/');
      final isPureCore = rel.startsWith('packages/fp_di/lib/src/core/');
      final isContract = rel == 'packages/fp_di/lib/contract.dart';
      final isTemporal =
          rel == 'packages/fp_di/lib/temporal.dart' ||
          rel.startsWith('packages/fp_di/lib/src/temporal/');
      final isTesting =
          rel == 'packages/fp_di/lib/testing.dart' ||
          rel.startsWith('packages/fp_di/lib/src/testing/');
      // Note: src/runtime/scope.dart imports ../model/shape_graph.dart for its
      // assert-guarded runtime_inspector.dart part.
      for (final match in _importOrExportPattern.allMatches(text)) {
        final uri = match.group(1)!;
        if (uri.startsWith('package:flutter/') ||
            uri == 'dart:ui' ||
            uri.startsWith('package:temporal_prop_flutter/')) {
          errors.add('$rel: fp_di MUST NOT import/export $uri');
        }
        if (isModel &&
            (uri.contains('core/') ||
                uri.contains('runtime/') ||
                uri.contains('src/core/') ||
                uri.contains('src/runtime/'))) {
          errors.add('$rel: fp_di model MUST NOT import $uri');
        }
        if (isPureCore &&
            (uri.contains('runtime/') || uri.contains('src/runtime/'))) {
          errors.add('$rel: fp_di core MUST NOT import $uri');
        }
        if (isContract &&
            (uri.startsWith('src/runtime/model/') ||
                uri.startsWith('src/runtime/runtime') ||
                uri.startsWith('src/core/'))) {
          errors.add('$rel: fp_di contract MUST NOT expose runtime/core $uri');
        }
        if (uri.startsWith('package:temporal_prop/') ||
            uri.contains('verification.dart') ||
            uri.contains('src/verification/')) {
          errors.add('$rel: fp_di lib MUST NOT import/export $uri');
        }
        if (isCore &&
            (uri.startsWith('package:temporal_prop_core/') ||
                uri.contains('temporal.dart') ||
                uri.contains('testing.dart') ||
                uri.contains('verification.dart') ||
                uri.contains('src/temporal/') ||
                uri.contains('src/testing/') ||
                uri.contains('src/verification/'))) {
          errors.add('$rel: core fp_di barrel MUST NOT import/export $uri');
        }
        if (isTemporal &&
            (uri == 'package:temporal_prop_core/runtime.dart' ||
                uri == 'package:temporal_prop_core/temporal_prop_core.dart' ||
                uri.contains('runtime/') ||
                uri.contains('testing.dart') ||
                uri.contains('verification.dart') ||
                uri.contains('src/testing/') ||
                uri.contains('src/verification/'))) {
          errors.add(
            '$rel: fp_di temporal contract MUST NOT import/export $uri',
          );
        }
        if (isTesting &&
            (uri.contains('src/runtime/') || uri.contains('verification'))) {
          errors.add('$rel: fp_di testing MUST NOT import/export $uri');
        }
      }
      if (isContract) {
        final scopeExport = RegExp(
          r'''export\s+['"]src/runtime/scope\.dart['"]([^;]*);''',
          multiLine: true,
        ).firstMatch(text);
        if (scopeExport == null || !scopeExport.group(1)!.contains('show')) {
          errors.add(
            '$rel: src/runtime/scope.dart re-export MUST use explicit '
            'show Scope restrictions',
          );
        }
      }
      if (rel == 'packages/fp_di/lib/temporal.dart') {
        final contractExport = RegExp(
          r'''export\s+['"]package:temporal_prop_core/contract\.dart['"]([^;]*);''',
          multiLine: true,
        ).firstMatch(text);
        if (contractExport == null ||
            !contractExport.group(1)!.contains('show')) {
          errors.add(
            '$rel: temporal_prop_core/contract.dart re-export MUST use '
            'explicit show restrictions',
          );
        }
      }
    }
  }

  final diFlutterPubspec = File(
    '${root.path}/packages/fp_di_flutter/pubspec.yaml',
  );
  if (diFlutterPubspec.existsSync()) {
    final deps = _parseRuntimeDependencies(diFlutterPubspec.readAsStringSync());
    final unexpected = deps.difference(const {
      'flutter',
      'fp_di',
      'fp_key_flutter',
    });
    if (unexpected.isNotEmpty) {
      errors.add(
        'packages/fp_di_flutter/pubspec.yaml: unexpected runtime '
        'dependencies ${unexpected.join(', ')}',
      );
    }
  }

  final diFlutterLib = Directory('${root.path}/packages/fp_di_flutter/lib');
  if (diFlutterLib.existsSync()) {
    for (final entity in diFlutterLib.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final rel = entity.path.substring(rootPrefix.length);
      final text = entity.readAsStringSync();
      final isCore =
          rel == 'packages/fp_di_flutter/lib/fp_di_flutter.dart' ||
          rel.startsWith('packages/fp_di_flutter/lib/src/runtime/') ||
          rel.startsWith('packages/fp_di_flutter/lib/src/widget/');
      final isRuntime = rel.startsWith(
        'packages/fp_di_flutter/lib/src/runtime/',
      );
      final isTemporal = rel == 'packages/fp_di_flutter/lib/temporal.dart';
      final isTesting =
          rel == 'packages/fp_di_flutter/lib/testing.dart' ||
          rel.startsWith('packages/fp_di_flutter/lib/src/testing/');
      for (final match in _importOrExportPattern.allMatches(text)) {
        final uri = match.group(1)!;
        if (uri.startsWith('package:fp_di/src/')) {
          errors.add('$rel: cross-package src/ import forbidden: $uri');
        }
        if (isRuntime &&
            (uri.startsWith('package:flutter/widgets') ||
                uri.contains('widget/') ||
                uri.contains('src/widget/') ||
                uri == 'package:fp_di/fp_di.dart')) {
          errors.add('$rel: fp_di_flutter runtime MUST NOT import $uri');
        }
        if (uri.startsWith('package:temporal_prop_flutter/') ||
            uri.startsWith('package:temporal_prop/') ||
            uri.startsWith('package:temporal_prop_core/') ||
            uri == 'package:fp_di/verification.dart' ||
            uri.contains('verification.dart') ||
            uri.contains('src/verification/')) {
          errors.add('$rel: fp_di_flutter lib MUST NOT import/export $uri');
        }
        if (isCore &&
            (uri == 'package:fp_di/temporal.dart' ||
                uri == 'package:fp_di/testing.dart' ||
                uri.contains('temporal.dart') ||
                uri.contains('testing.dart') ||
                uri.contains('src/testing/'))) {
          errors.add(
            '$rel: core fp_di_flutter barrel MUST NOT import/export $uri',
          );
        }
        if (isTemporal &&
            (uri == 'package:fp_di/testing.dart' ||
                uri == 'package:fp_di/verification.dart' ||
                uri.contains('testing.dart') ||
                uri.contains('verification.dart') ||
                uri.contains('runtime.dart') ||
                uri.contains('src/testing/') ||
                uri.contains('src/verification/'))) {
          errors.add(
            '$rel: fp_di_flutter temporal contract MUST NOT import/export $uri',
          );
        }
        if (isTesting &&
            (uri.startsWith('package:flutter/widgets') ||
                uri.contains('src/widget/') ||
                uri.contains('fp_di_flutter.dart') ||
                uri.contains('verification'))) {
          errors.add('$rel: fp_di_flutter testing MUST NOT import/export $uri');
        }
      }
    }
  }
}

void _checkSignalTemporalBoundaries(Directory root, List<String> errors) {
  final rootPrefix = '${root.path}/';

  final signalPubspec = File('${root.path}/packages/fp_signal/pubspec.yaml');
  if (signalPubspec.existsSync()) {
    final deps = _parseRuntimeDependencies(signalPubspec.readAsStringSync());
    final unexpected = deps.difference(const {'fp_key', 'temporal_prop_core'});
    if (unexpected.isNotEmpty) {
      errors.add(
        'packages/fp_signal/pubspec.yaml: unexpected runtime dependencies '
        '${unexpected.join(', ')}',
      );
    }
  }

  final listenablePubspec = File(
    '${root.path}/packages/fp_listenable/pubspec.yaml',
  );
  if (listenablePubspec.existsSync()) {
    final deps = _parseRuntimeDependencies(
      listenablePubspec.readAsStringSync(),
    );
    final unexpected = deps.difference(const {
      'flutter',
      'fp_key',
      'fp_key_flutter',
      'fp_signal',
    });
    if (unexpected.isNotEmpty) {
      errors.add(
        'packages/fp_listenable/pubspec.yaml: unexpected runtime dependencies '
        '${unexpected.join(', ')}',
      );
    }
  }

  final signalLib = Directory('${root.path}/packages/fp_signal/lib');
  if (signalLib.existsSync()) {
    for (final entity in signalLib.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final rel = entity.path.substring(rootPrefix.length);
      final text = entity.readAsStringSync();
      final isCore =
          rel == 'packages/fp_signal/lib/fp_signal.dart' ||
          rel == 'packages/fp_signal/lib/contract.dart' ||
          rel == 'packages/fp_signal/lib/tooling.dart' ||
          rel.startsWith('packages/fp_signal/lib/src/model/') ||
          rel.startsWith('packages/fp_signal/lib/src/runtime/');
      final isModel = rel.startsWith('packages/fp_signal/lib/src/model/');
      final isRuntime = rel.startsWith('packages/fp_signal/lib/src/runtime/');
      final isTemporal =
          rel == 'packages/fp_signal/lib/temporal.dart' ||
          rel.startsWith('packages/fp_signal/lib/src/temporal/');
      final isTesting =
          rel == 'packages/fp_signal/lib/testing.dart' ||
          rel.startsWith('packages/fp_signal/lib/src/testing/');
      for (final match in _importOrExportPattern.allMatches(text)) {
        final uri = match.group(1)!;
        if (uri.startsWith('package:flutter/') ||
            uri == 'dart:ui' ||
            uri.startsWith('package:temporal_prop_flutter/')) {
          errors.add('$rel: fp_signal MUST NOT import/export $uri');
        }
        if (uri.startsWith('package:temporal_prop/') ||
            uri.contains('verification.dart') ||
            uri.contains('src/verification/')) {
          errors.add('$rel: fp_signal lib MUST NOT import/export $uri');
        }
        if (isCore &&
            (uri.startsWith('package:temporal_prop_core/') ||
                uri.contains('temporal.dart') ||
                uri.contains('testing.dart') ||
                uri.contains('verification.dart') ||
                uri.contains('src/temporal/') ||
                uri.contains('src/testing/') ||
                uri.contains('src/verification/'))) {
          errors.add('$rel: core fp_signal barrel MUST NOT import/export $uri');
        }
        if (isModel && uri.contains('src/runtime/')) {
          errors.add('$rel: fp_signal model MUST NOT import $uri');
        }
        if (isRuntime &&
            (uri.contains('signal_shape_graph.dart') ||
                uri.contains('tooling.dart'))) {
          errors.add('$rel: fp_signal runtime MUST NOT import tooling $uri');
        }
        if (isTemporal &&
            (uri == 'package:temporal_prop_core/runtime.dart' ||
                uri == 'package:temporal_prop_core/temporal_prop_core.dart' ||
                uri.contains('runtime/') ||
                uri.contains('testing.dart') ||
                uri.contains('verification.dart') ||
                uri.contains('src/testing/') ||
                uri.contains('src/verification/'))) {
          errors.add(
            '$rel: fp_signal temporal contract MUST NOT import/export $uri',
          );
        }
        if (isTesting &&
            (uri.contains('src/runtime/') || uri.contains('verification'))) {
          errors.add('$rel: fp_signal testing MUST NOT import/export $uri');
        }
      }
      if (rel == 'packages/fp_signal/lib/temporal.dart') {
        final contractExport = RegExp(
          r'''export\s+['"]package:temporal_prop_core/contract\.dart['"]([^;]*);''',
          multiLine: true,
        ).firstMatch(text);
        if (contractExport == null ||
            !contractExport.group(1)!.contains('show')) {
          errors.add(
            '$rel: temporal_prop_core/contract.dart re-export MUST use '
            'explicit show restrictions',
          );
        }
      }
    }
  }

  final listenableLib = Directory('${root.path}/packages/fp_listenable/lib');
  if (listenableLib.existsSync()) {
    for (final entity in listenableLib.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final rel = entity.path.substring(rootPrefix.length);
      final text = entity.readAsStringSync();
      final isCore =
          rel == 'packages/fp_listenable/lib/fp_listenable.dart' ||
          rel == 'packages/fp_listenable/lib/contract.dart' ||
          rel == 'packages/fp_listenable/lib/tooling.dart' ||
          rel.startsWith('packages/fp_listenable/lib/src/contract/') ||
          rel.startsWith('packages/fp_listenable/lib/src/runtime/') ||
          rel.startsWith('packages/fp_listenable/lib/src/widget/') ||
          rel.startsWith('packages/fp_listenable/lib/src/tooling/');
      final isContract =
          rel == 'packages/fp_listenable/lib/contract.dart' ||
          rel.startsWith('packages/fp_listenable/lib/src/contract/');
      final isRuntimeOrMain =
          rel == 'packages/fp_listenable/lib/fp_listenable.dart' ||
          rel.startsWith('packages/fp_listenable/lib/src/runtime/');
      final isTemporal = rel == 'packages/fp_listenable/lib/temporal.dart';
      final isTesting =
          rel == 'packages/fp_listenable/lib/testing.dart' ||
          rel.startsWith('packages/fp_listenable/lib/src/testing/');
      for (final match in _importOrExportPattern.allMatches(text)) {
        final uri = match.group(1)!;
        if (uri.startsWith('package:fp_signal/src/')) {
          errors.add('$rel: cross-package src/ import forbidden: $uri');
        }
        if (uri.startsWith('package:temporal_prop/') ||
            uri.startsWith('package:temporal_prop_flutter/') ||
            uri.startsWith('package:temporal_prop_core/') ||
            uri == 'package:fp_signal/verification.dart' ||
            uri.contains('verification.dart') ||
            uri.contains('src/verification/')) {
          errors.add('$rel: fp_listenable lib MUST NOT import/export $uri');
        }
        if (isContract &&
            (uri.contains('src/runtime/') ||
                uri.contains('src/widget/') ||
                uri.contains('src/tooling/') ||
                uri.startsWith('package:flutter/widgets'))) {
          errors.add('$rel: fp_listenable contract MUST NOT import $uri');
        }
        if (isRuntimeOrMain &&
            (uri == 'package:fp_signal/tooling.dart' ||
                uri.contains('tooling.dart') ||
                uri.contains('src/tooling/'))) {
          errors.add(
            '$rel: fp_listenable runtime MUST NOT import/export tooling $uri',
          );
        }
        if (isCore &&
            (uri == 'package:fp_signal/temporal.dart' ||
                uri == 'package:fp_signal/testing.dart' ||
                uri.contains('temporal.dart') ||
                uri.contains('testing.dart') ||
                uri.contains('verification.dart') ||
                uri.contains('src/testing/') ||
                uri.contains('src/verification/'))) {
          errors.add(
            '$rel: core fp_listenable barrel MUST NOT import/export $uri',
          );
        }
        if (isTemporal &&
            (uri == 'package:fp_signal/testing.dart' ||
                uri.contains('testing.dart') ||
                uri.contains('verification.dart') ||
                uri.contains('runtime.dart') ||
                uri.contains('src/testing/') ||
                uri.contains('src/verification/'))) {
          errors.add(
            '$rel: fp_listenable temporal contract MUST NOT import/export $uri',
          );
        }
        if (isTesting &&
            (uri.startsWith('package:flutter/widgets') ||
                uri.contains('src/widget/') ||
                uri.contains('fp_listenable.dart') ||
                uri.contains('verification'))) {
          errors.add('$rel: fp_listenable testing MUST NOT import/export $uri');
        }
      }
    }
  }
}

int _checkContractDag(Directory root, List<String> errors) {
  final rootPrefix = '${root.path}/';
  final graph = <String, Set<String>>{};
  for (final pkg in _workspacePackages) {
    if (pkg != 'dangular' && !pkg.startsWith('dangular_')) continue;
    final libDir = Directory('${root.path}/packages/$pkg/lib');
    if (!libDir.existsSync()) continue;
    for (final entity in libDir.listSync(recursive: true)) {
      if (entity is! File) continue;
      if (!entity.path.endsWith('/contract.dart')) {
        continue;
      }
      final rel = entity.path.substring(rootPrefix.length);
      final deps = graph.putIfAbsent(rel, () => <String>{});
      final text = entity.readAsStringSync();
      for (final match in _importOrExportPattern.allMatches(text)) {
        final uri = match.group(1)!;
        if (uri.startsWith('dart:')) continue;
        if (uri.startsWith('package:flutter/')) continue;
        if (uri == 'package:fp_cancel/fp_cancel.dart' ||
            uri == 'package:fp_cancel/contract.dart' ||
            uri == 'package:fp_key/fp_key.dart' ||
            uri == 'package:fp_key/contract.dart' ||
            uri == 'package:fp_key_flutter/fp_key_flutter.dart' ||
            uri == 'package:fp_path/fp_path.dart' ||
            uri == 'package:fp_di/fp_di.dart' ||
            uri == 'package:fp_di/contract.dart' ||
            uri == 'package:fp_signal/fp_signal.dart' ||
            uri == 'package:fp_signal/contract.dart' ||
            uri == 'package:fp_listenable/fp_listenable.dart' ||
            uri == 'package:fp_listenable/contract.dart' ||
            uri == 'package:temporal_prop_core/contract.dart') {
          continue;
        }
        if (uri.startsWith('package:')) {
          final parts = uri.substring('package:'.length).split('/');
          final targetPkg = parts.first;
          final targetPath = parts.skip(1).join('/');
          if ((targetPkg == 'dangular' || targetPkg.startsWith('dangular_')) &&
              targetPath == 'contract.dart') {
            deps.add('packages/$targetPkg/lib/$targetPath');
            continue;
          }
          errors.add(
            '$rel: contract.dart MUST NOT depend on non-contract $uri',
          );
          continue;
        }
        if (uri == 'contract.dart' || uri.endsWith('/contract.dart')) {
          final resolved = entity.parent.uri.resolve(uri).toFilePath();
          if (!resolved.startsWith(rootPrefix)) {
            errors.add('$rel: contract URI escapes workspace: $uri');
            continue;
          }
          deps.add(resolved.substring(rootPrefix.length));
          continue;
        }
        errors.add(
          '$rel: contract.dart MUST NOT reference implementation URI $uri',
        );
      }
    }
  }

  final color = <String, int>{};
  final stack = <String>[];
  void visit(String node) {
    final state = color[node] ?? 0;
    if (state == 2) return;
    if (state == 1) {
      final start = stack.indexOf(node);
      final cycle = [...stack.sublist(start), node].join(' -> ');
      errors.add('contract dependency cycle detected: $cycle');
      return;
    }
    color[node] = 1;
    stack.add(node);
    for (final dep in graph[node] ?? const <String>{}) {
      visit(dep);
    }
    stack.removeLast();
    color[node] = 2;
  }

  for (final node in graph.keys.toList()..sort()) {
    visit(node);
  }
  return graph.length;
}

void _checkSrcLayerDependencies(
  Directory root,
  String srcRelativeDir,
  Map<String, Set<String>> allowedDeps,
  List<String> errors, {
  bool disallowRootFiles = false,
  Map<String, Set<String>> contractOnlyTargets = const {},
}) {
  final rootPrefix = '${root.path}/';
  final srcPrefix = '$srcRelativeDir/';
  final srcDir = Directory('${root.path}/$srcRelativeDir');
  if (!srcDir.existsSync()) return;

  for (final entity in srcDir.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final rel = entity.path.substring(rootPrefix.length);
    final inner = rel.substring(srcPrefix.length);
    final slash = inner.indexOf('/');
    if (slash == -1) {
      if (disallowRootFiles) {
        errors.add(
          '$rel: loose file directly under $srcRelativeDir/ forbidden',
        );
      }
      continue;
    }
    final srcLayer = inner.substring(0, slash);
    final allowed = allowedDeps[srcLayer];
    if (allowed == null) {
      errors.add('$rel: undeclared layer "$srcLayer" under $srcRelativeDir/');
      continue;
    }
    final text = entity.readAsStringSync();
    for (final match in _importOrExportPattern.allMatches(text)) {
      final uri = match.group(1)!;
      if (uri.startsWith('dart:') || uri.startsWith('package:')) continue;
      final resolved = entity.parent.uri.resolve(uri).toFilePath();
      if (!resolved.startsWith('$rootPrefix$srcPrefix')) continue;
      final targetInner = resolved.substring('$rootPrefix$srcPrefix'.length);
      final targetSlash = targetInner.indexOf('/');
      if (targetSlash == -1) continue;
      final dstLayer = targetInner.substring(0, targetSlash);
      if (dstLayer == srcLayer) continue;
      if (!allowed.contains(dstLayer)) {
        errors.add(
          '$rel: layer "$srcLayer" MUST NOT depend on "$dstLayer" ($uri)',
        );
      } else if ((contractOnlyTargets[srcLayer]?.contains(dstLayer) ?? false) &&
          !targetInner.endsWith('/contract.dart')) {
        errors.add(
          '$rel: layer "$srcLayer" MUST depend only on contract.dart in '
          '"$dstLayer" ($uri)',
        );
      }
    }
  }
}

void _checkAcyclicImports(
  Directory root,
  String relativeDir,
  List<String> errors,
) {
  final rootPrefix = '${root.path}/';
  final dirPrefix = '$relativeDir/';
  final dir = Directory('${root.path}/$relativeDir');
  if (!dir.existsSync()) return;

  final graph = <String, Set<String>>{};
  for (final entity in dir.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final rel = entity.path.substring(rootPrefix.length);
    final deps = graph.putIfAbsent(rel, () => <String>{});
    final text = entity.readAsStringSync();
    for (final match in _importOrExportPattern.allMatches(text)) {
      final uri = match.group(1)!;
      if (uri.startsWith('dart:') || uri.startsWith('package:')) continue;
      final resolved = entity.parent.uri.resolve(uri).toFilePath();
      if (!resolved.startsWith('$rootPrefix$dirPrefix')) continue;
      deps.add(resolved.substring(rootPrefix.length));
    }
  }

  final color = <String, int>{};
  final stack = <String>[];
  void visit(String node) {
    final state = color[node] ?? 0;
    if (state == 2) return;
    if (state == 1) {
      final start = stack.indexOf(node);
      final cycle = [...stack.sublist(start), node].join(' -> ');
      errors.add('$relativeDir import cycle detected: $cycle');
      return;
    }
    color[node] = 1;
    stack.add(node);
    for (final dep in (graph[node] ?? const <String>{}).toList()..sort()) {
      visit(dep);
    }
    stack.removeLast();
    color[node] = 2;
  }

  for (final node in graph.keys.toList()..sort()) {
    visit(node);
  }
}

/// Enforces cohesive, domain-aligned, unidirectional `test/` boundaries across
/// all packages:
/// - `test/support/**` is an acyclic leaf layer that MUST NOT import test
///   suites or `{unit,temporal,pbt,quality,integration}/`.
/// - No `*_test.dart` file may import another `*_test.dart` file or cross into
///   a peer test category directory.
/// - Medium/large packages (`>= 10` Dart files under `test/`) organize suites
///   into `{unit,temporal,pbt,quality,integration}/` (only `example_test.dart`
///   at `test/` root) and keep helpers under `test/support/`.
void _checkTestDirectoryBoundaries(Directory root, List<String> errors) {
  const categoryDirs = <String>{
    'unit',
    'temporal',
    'pbt',
    'quality',
    'integration',
  };
  final packagesDir = Directory('${root.path}/packages');
  if (!packagesDir.existsSync()) return;

  final rootPrefix = '${root.path}/';
  final packageDirs = packagesDir.listSync().whereType<Directory>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  for (final pkgDir in packageDirs) {
    final testDir = Directory('${pkgDir.path}/test');
    if (!testDir.existsSync()) continue;
    final pkgName = pkgDir.path.split('/').last;
    final testPrefix = '${testDir.path}/';

    final dartFiles =
        testDir
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    if (dartFiles.isEmpty) continue;

    final supportDir = Directory('${testDir.path}/support');
    if (supportDir.existsSync()) {
      _checkAcyclicImports(root, 'packages/$pkgName/test/support', errors);
    }

    final isStructured = dartFiles.length >= 10;

    for (final file in dartFiles) {
      final rel = file.path.substring(rootPrefix.length);
      final relInTest = file.path.substring(testPrefix.length);
      final parts = relInTest.split('/');
      final topBucket = parts.length > 1 ? parts.first : '';
      final isSupport = topBucket == 'support';
      final isTestSuite = relInTest.endsWith('_test.dart');

      if (isStructured) {
        if (topBucket.isEmpty && relInTest != 'example_test.dart') {
          errors.add(
            '$rel: structured package test/ root may contain only '
            'example_test.dart; place suites under '
            '{unit,temporal,pbt,quality,integration}/ and helpers under '
            'support/',
          );
        } else if (topBucket.isNotEmpty &&
            topBucket != 'support' &&
            !categoryDirs.contains(topBucket)) {
          errors.add(
            '$rel: unexpected test/ top-level folder "$topBucket" '
            '(expected unit, temporal, pbt, quality, integration, or support)',
          );
        }
      }

      if (isSupport && isTestSuite) {
        errors.add('$rel: test/support/ MUST NOT contain *_test.dart suites');
      }

      final text = file.readAsStringSync();
      for (final match in _importOrExportPattern.allMatches(text)) {
        final uri = match.group(1)!;
        if (uri.startsWith('dart:') || uri.startsWith('package:')) continue;
        final resolved = file.parent.uri.resolve(uri).toFilePath();
        if (!resolved.startsWith(testPrefix)) continue;

        final targetInTest = resolved.substring(testPrefix.length);
        final targetBucket = targetInTest.contains('/')
            ? targetInTest.split('/').first
            : '';

        if (isSupport &&
            (targetInTest.endsWith('_test.dart') ||
                categoryDirs.contains(targetBucket))) {
          errors.add(
            '$rel: test/support/ MUST NOT depend on test suite or category '
            'directory ($uri)',
          );
        }

        if (isTestSuite && targetInTest.endsWith('_test.dart')) {
          errors.add(
            '$rel: test suite MUST NOT import another test suite ($uri); '
            'extract shared helpers into test/support/',
          );
        }

        if (categoryDirs.contains(topBucket) &&
            categoryDirs.contains(targetBucket) &&
            targetBucket != topBucket) {
          errors.add(
            '$rel: test category "$topBucket" MUST NOT import peer category '
            '"$targetBucket" ($uri); depend only on support/',
          );
        }
      }
    }
  }
}

Set<String> _parseRuntimeDependencies(String yaml) {
  final deps = <String>{};
  var inDeps = false;
  for (final rawLine in yaml.split('\n')) {
    final line = rawLine.replaceFirst(RegExp(r'#.*$'), '');
    if (line.trim().isEmpty) continue;
    if (!line.startsWith(' ') && !line.startsWith('\t')) {
      inDeps = line.trim() == 'dependencies:';
      continue;
    }
    if (!inDeps) continue;
    final match = RegExp(r'^\s{2}([A-Za-z0-9_]+)\s*:').firstMatch(line);
    if (match != null) {
      deps.add(match.group(1)!);
    }
  }
  return deps;
}

Directory _findRepositoryRoot() {
  var directory = File.fromUri(Platform.script).parent;
  while (directory.parent.path != directory.path) {
    if (Directory('${directory.path}/specs').existsSync() &&
        Directory('${directory.path}/agents').existsSync()) {
      return directory;
    }
    directory = directory.parent;
  }
  throw StateError('Could not find repository root from ${Platform.script}');
}
