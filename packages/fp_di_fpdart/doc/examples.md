# Side-by-Side Examples: `fp_di` vs. `fp_di_fpdart`

Each pair below implements the same scenario in `fp_di` and `fp_di_fpdart`.
See [comparison.md](comparison.md) for the design analysis and [`example/`](../example/) for full runnable `fp_di_fpdart` scripts.

---

## 1. Applicative composition and explicit keys

Both packages keep dependency reads static by exposing `Applicative` combinators (`zip`, `mapN`) and no `flatMap`.

### `fp_di`

```dart
import 'package:fp_di/fp_di.dart';

const apiUrlKey = DiKey<String>(name: 'apiUrl');

final apiClient = (
  Dependency.require<String>(key: apiUrlKey),
  Dependency.maybe<Logger>(),
).zip.mapN<ApiClient>(
  (url, logger) => ApiClient(url, logger),
  dispose: (client) => client.close(),
);

final module = Module(
  components: <ComponentBase>[
    Component<String>.value(key: apiUrlKey, value: 'https://example.test'),
    Component<ApiClient>(dependency: apiClient),
  ],
);
```

### `fp_di_fpdart`

```dart
import 'package:fp_di_fpdart/fp_di_fpdart.dart';
import 'package:fpdart/fpdart.dart';

const apiUrlKey = DiKey<String>(name: 'apiUrl');

final apiClient = (
  Dependency.require<String>(key: apiUrlKey),
  Dependency.option<Logger>(),
).zip.mapN<ApiClient>(
  (url, logger) => ApiClient(url, logger.toNullable()),
  dispose: (client) => client.close(),
);

final components = <Component<Object?>>[
  Component<String>.value(key: apiUrlKey, value: 'https://example.test'),
  Component<ApiClient>(dependency: apiClient),
];
```

---

## 2. Failure handling and transactional rollback

`fp_di` throws typed exceptions at `initialize` and rolls back prior owned steps in reverse order.
`fp_di_fpdart` returns `Exit<DiFailure, Scope>` (`Either<Cause<DiFailure>, Scope>`) without throwing.

### `fp_di`

```dart
final scope = Scope(module: module);
try {
  await scope.initialize();
  final client = scope.get<ApiClient>();
  client.ping();
} on ActivationException catch (error) {
  // Prior owned steps in the failed component and scope already rolled back.
  print('activation failed: ${error.cause}');
} on UnavailableKeyException catch (error) {
  print('missing key: ${error.key}');
} finally {
  await scope.dispose();
}
```

### `fp_di_fpdart`

```dart
final scope = Scope(components: components);
final started = await scope.run();
started.match(
  (cause) => print('activation failed:\n${cause.prettyPrint()}'),
  (_) {
    final res = scope.get<ApiClient>();
    res.match(
      (failure) => print('missing key: ${failure.message}'),
      (client) => client.ping(),
    );
  },
);
final stopped = await scope.dispose();
stopped.match(
  (cause) => print('dispose defects:\n${cause.prettyPrint()}'),
  (_) {},
);
```

---

## 3. Child scopes, shadowing, and reactive reconciliation

Both packages resolve keys from the nearest active scope and re-activate readers automatically when a shadowing binding is disposed.

### `fp_di`

```dart
final root = Scope(
  module: Module(
    components: <ComponentBase>[
      Component<String>.value(key: greetingKey, value: 'hello from root'),
    ],
  ),
);
await root.initialize();

final child = root.child(
  module: Module(
    components: <ComponentBase>[
      Component<String>.value(key: greetingKey, value: 'hello from child'),
      Component<Banner>(
        dependency: Dependency.require<String>(key: greetingKey)
            .map<Banner>((text) => Banner(text)),
      ),
    ],
  ),
);
await child.initialize();
print(child.get<Banner>().text); // hello from child

await child.node<String>(key: greetingKey).dispose();
print(child.get<Banner>().text); // hello from root

await root.dispose();
```

### `fp_di_fpdart`

```dart
final root = Scope(
  components: <Component<Object?>>[
    Component<String>.value(key: greetingKey, value: 'hello from root'),
  ],
);
await root.run();

final child = root
    .child(
      components: <Component<Object?>>[
        Component<String>.value(key: greetingKey, value: 'hello from child'),
        Component<Banner>(
          dependency: Dependency.require<String>(key: greetingKey)
              .map<Banner>((text) => Banner(text)),
        ),
      ],
    )
    .getOrElse((f) => throw StateError('$f'));
await child.run();
print(child.get<Banner>().map((b) => b.text)); // Right(hello from child)

await child.node<String>(key: greetingKey).toNullable()!.dispose();
print(child.get<Banner>().map((b) => b.text)); // Right(hello from root)

await root.dispose();
```

---

## 4. Scoped resource bracketing, `Lazy`, and cancellation

`fp_di_fpdart` provides `Scope.use` (`ZIO.scoped` style bracketing) and `TaskEither` results for `Lazy.force`.

### `fp_di`

```dart
final reportDep = Dependency.require<Database>()
    .map<Report>((db) => Report.build(db), dispose: (r) => r.close())
    .lazy();

final scope = Scope(
  module: Module(
    components: <ComponentBase>[
      Component<Database>(
        dependency: Dependency<Database>(
          create: () => Database.open(),
          dispose: (db) => db.close(),
        ),
      ),
      Component<Lazy<Report>>(dependency: reportDep),
    ],
  ),
);

try {
  await scope.initialize();
  final report = await scope.get<Lazy<Report>>().force();
  report.render();
} finally {
  await scope.dispose();
}
```

### `fp_di_fpdart`

```dart
final reportDep = Dependency.require<Database>()
    .map<Report>((db) => Report.build(db), dispose: (r) => r.close())
    .lazy();

final scope = Scope(
  components: <Component<Object?>>[
    Component<Database>(
      dependency: Dependency<Database>(
        create: () => Database.open(),
        dispose: (db) => db.close(),
      ),
    ),
    Component<Lazy<Report>>(dependency: reportDep),
  ],
);

final program = ReaderTaskEither<Scope, DiFailure, Unit>.Do(($) async {
  final lazy = await $(ReaderTaskEither.fromEither(scope.get<Lazy<Report>>()));
  final report = await $(
    ReaderTaskEither.fromTaskEither(
      lazy.force().mapLeft((cause) => cause.failures.first),
    ),
  );
  report.render();
  return unit;
});

final exit = await scope.use(program).run();
```
