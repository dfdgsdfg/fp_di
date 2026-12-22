// Selective combinators switch branches based on an active value without
// touching unchosen branches, and release the old branch on switch.
import 'package:fp_di/fp_di.dart';

extension type const FeatureFlag(bool enabled) {
  static const key = TypedIdentityKey<FeatureFlag>.named('FeatureFlag');
}

extension type const Endpoint(String url) implements String {
  static const legacyKey = TypedIdentityKey<Endpoint>.named('LegacyEndpoint');
  static const modernKey = TypedIdentityKey<Endpoint>.named('ModernEndpoint');
  static const activeKey = TypedIdentityKey<Endpoint>.named('ActiveEndpoint');
}

final class Backend {
  Backend(this.label, this.url) {
    print('  + open $label ($url)');
  }

  final String label;
  final String url;

  void close() => print('  - close $label');
}

final class Telemetry {
  Telemetry(this.name) {
    print('  + telemetry $name');
  }

  final String name;

  void close() => print('  - close telemetry');
}

final backend = Component<Backend>(
  dependency: Dependency.require<FeatureFlag>(key: FeatureFlag.key)
      .map<bool>((flag) => flag.enabled)
      .choose<Backend>(
        onTrue: Dependency.require<Endpoint>(
          key: Endpoint.modernKey,
        ).map((url) => Backend('modern', url), dispose: (b) => b.close()),
        onFalse: Dependency.require<Endpoint>(
          key: Endpoint.legacyKey,
        ).map((url) => Backend('legacy', url), dispose: (b) => b.close()),
      ),
);

final optionalTelemetry = Component<Telemetry?>(
  dependency: Dependency.require<FeatureFlag>(key: FeatureFlag.key)
      .map<bool>((flag) => flag.enabled)
      .when<Telemetry>(
        Dependency<Telemetry>(
          create: () => Telemetry('v2'),
          dispose: (t) => t.close(),
        ),
      ),
);

final fallbackUrl = Component<Endpoint>(
  key: Endpoint.activeKey,
  dependency: Dependency.maybe<Endpoint>(
    key: Endpoint.modernKey,
  ).orElse(Dependency.require<Endpoint>(key: Endpoint.legacyKey)),
);

Future<void> main() async {
  final app = Scope(
    module: Module(
      components: [
        Component<FeatureFlag>.value(
          key: FeatureFlag.key,
          value: const FeatureFlag(false),
        ),
        Component<Endpoint>.value(
          key: Endpoint.legacyKey,
          value: Endpoint('https://legacy.example'),
        ),
      ],
    ),
  );

  // Child overrides FeatureFlag to true and provides Endpoint.modernKey.
  final rollout = app.child(
    module: Module(
      components: [
        Component<FeatureFlag>.value(
          key: FeatureFlag.key,
          value: const FeatureFlag(true),
        ),
        Component<Endpoint>.value(
          key: Endpoint.modernKey,
          value: Endpoint('https://modern.example'),
        ),
        backend,
        optionalTelemetry,
        fallbackUrl,
      ],
    ),
  );

  try {
    print('initialize with rollout=true');
    await app.initialize();
    await rollout.initialize();
    print('  backend=${rollout.get<Backend>().label}');
    print('  telemetry=${rollout.get<Telemetry?>()?.name}');
    print('  activeEndpoint=${rollout.get<Endpoint>(key: fallbackUrl.key)}');

    print('withdraw rollout FeatureFlag override -> falls back to false');
    await rollout.node<FeatureFlag>(key: FeatureFlag.key).dispose();
    print('  backend=${rollout.get<Backend>().label}');
    print('  telemetry=${rollout.get<Telemetry?>()?.name}');

    print(
      'withdraw unused modernKey -> backend stays active (dead-branch safe)',
    );
    await rollout.node<Endpoint>(key: Endpoint.modernKey).dispose();
    print('  backend=${rollout.get<Backend>().label}');
    print('  activeEndpoint=${rollout.get<Endpoint>(key: fallbackUrl.key)}');
  } finally {
    print('dispose');
    await app.dispose();
  }
}
