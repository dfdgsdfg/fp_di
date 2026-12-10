import 'artifact_bundle.dart';

/// Collects lightweight runtime provenance for environments without `dart:io`.
Map<String, Object?> collectDefaultTemporalProvenance() =>
    const <String, Object?>{'platform': 'web'};

/// Reads `TEMPORAL_HUNT_OUT_DIR` when supported by the platform.
String? readTemporalArtifactDirEnv() => null;

/// Synchronously writes `manifest.json` into [directoryPath] when `dart:io` is
/// available.
String writeTemporalArtifactManifestSync(
  TemporalArtifactManifest manifest, {
  required String directoryPath,
}) => throw UnsupportedError(
  'writeTemporalArtifactManifestSync requires dart:io support.',
);

/// Writes `manifest.json` into [directoryPath] when `dart:io` is available.
Future<String> writeTemporalArtifactManifest(
  TemporalArtifactManifest manifest, {
  required String directoryPath,
}) => throw UnsupportedError(
  'writeTemporalArtifactManifest requires dart:io support.',
);

/// Synchronously writes [bundle] into [directoryPath] when `dart:io` is
/// available.
String writeTemporalArtifactBundleSync(
  TemporalArtifactBundle bundle, {
  required String directoryPath,
}) => throw UnsupportedError(
  'writeTemporalArtifactBundleSync requires dart:io support.',
);

/// Writes [bundle] into [directoryPath] when `dart:io` is available.
Future<String> writeTemporalArtifactBundle(
  TemporalArtifactBundle bundle, {
  required String directoryPath,
}) => throw UnsupportedError(
  'writeTemporalArtifactBundle requires dart:io support.',
);
