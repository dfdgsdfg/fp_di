import 'dart:io';

import 'artifact_bundle.dart';

/// Collects Dart SDK and OS provenance for artifact manifests.
Map<String, Object?> collectDefaultTemporalProvenance() => <String, Object?>{
  'sdk': Platform.version.split(' ').first,
  'os': Platform.operatingSystem,
  'osVersion': Platform.operatingSystemVersion,
};

/// Reads the `TEMPORAL_HUNT_OUT_DIR` override set by `temporal_hunt`,
/// or `null` when unset or blank.
String? readTemporalArtifactDirEnv() {
  final raw = Platform.environment['TEMPORAL_HUNT_OUT_DIR']?.trim();
  return (raw == null || raw.isEmpty) ? null : raw;
}

/// Synchronously writes `manifest.json` for [manifest] into [directoryPath]
/// and returns the resolved path.
String writeTemporalArtifactManifestSync(
  TemporalArtifactManifest manifest, {
  required String directoryPath,
}) {
  final dir = Directory(directoryPath);
  if (!dir.existsSync()) {
    dir.createSync(recursive: true);
  }
  final rootPath = dir.path;
  File(
    '$rootPath/manifest.json',
  ).writeAsStringSync('${manifest.toJsonString()}\n');
  return rootPath;
}

/// Writes `manifest.json` for [manifest] into [directoryPath].
Future<String> writeTemporalArtifactManifest(
  TemporalArtifactManifest manifest, {
  required String directoryPath,
}) async =>
    writeTemporalArtifactManifestSync(manifest, directoryPath: directoryPath);

/// Synchronously writes every text and screenshot file of [bundle] into
/// [directoryPath] and returns the resolved path.
String writeTemporalArtifactBundleSync(
  TemporalArtifactBundle bundle, {
  required String directoryPath,
}) {
  final dir = Directory(directoryPath);
  if (!dir.existsSync()) {
    dir.createSync(recursive: true);
  }
  final rootPath = dir.path;

  for (final entry in bundle.textFiles().entries) {
    final file = File('$rootPath/${entry.key}');
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    file.writeAsStringSync(entry.value);
  }

  for (final entry in bundle.binaryFiles.entries) {
    final file = File('$rootPath/${entry.key}');
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    file.writeAsBytesSync(entry.value, flush: true);
  }

  return rootPath;
}

/// Writes every text and screenshot file of [bundle] into [directoryPath].
///
/// Uses synchronous filesystem calls so execution succeeds inside both standard
/// Dart VM isolates and Flutter `FakeAsync` `testWidgets` zones.
Future<String> writeTemporalArtifactBundle(
  TemporalArtifactBundle bundle, {
  required String directoryPath,
}) async =>
    writeTemporalArtifactBundleSync(bundle, directoryPath: directoryPath);
