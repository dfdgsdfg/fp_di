# Performance

## 2026-12-04 — fp_signal & fp_listenable

Apple M3 Pro · 36 GiB RAM · macOS 26.6.2 · Dart 3.13.7 · Flutter 3.47.9 · JIT · 5 runs (fresh sequential VM per run).

Statistics describe the recorded environment and workloads; they do not establish a production latency target. Cost-bound assertions live in `packages/fp_signal/test/quality/cost_test.dart` and `packages/fp_listenable/test/quality/cost_test.dart`.

### Core Dart VM Cost Fixtures (`fp_signal`)

Command:

```sh
dart run agents/scripts/test_core.dart packages/fp_signal/test/quality/cost_test.dart --concurrency=1 --reporter=expanded
```

| Workload | Operation | Median (ms) | Min–max (ms) |
|---|---|---:|---:|
| `construct.chain_10000` | Build 10,000-node `.map` chain | 14.489 | 14.380–15.511 |
| `lifecycle.fanout_1000` | Attach + detach 1,000 children | 3.224 | 3.130–3.363 |
| `lifecycle.chain_1000` | Attach + read + detach 1,000-hop chain | 11.812 | 11.032–12.167 |
| `propagate.chain_1000` | 100 writes across 1,000-hop chain | 13.163 | 12.919–13.804 |
| `propagate.fanout_1000` | 100 writes across 1,000 children | 17.386 | 17.157–18.316 |
| `propagate.selector_fanout_1000_hit_1` | 100 writes across 1,000 equality selectors | 14.605 | 14.369–15.066 |
| `propagate.diamond_100_layers.detached` | 200 writes + detached reads (100-layer diamond) | 221.452 | 220.591–226.570 |
| `propagate.diamond_100_layers.attached` | 200 writes attached (100-layer diamond) | 11.660 | 11.337–12.110 |
| `propagate.dense_ranks_200` | 100 writes across 200 sequential ranks | 7.514 | 7.397–7.790 |
| `batch.multi_source_100` | 200 `SignalBatch.run` flushes (100 sources) | 5.681 | 5.469–5.795 |
| `batch.coalesce_noop_1000` | 1,000 coalesced no-op batches | 0.365 | 0.348–0.449 |
| `read.attached_1000000` | 1,000,000 cached attached `.value` reads | 3.150 | 2.559–3.203 |
| `read.detached_10hop_100000` | 100,000 cached detached 10-hop reads | 10.796 | 9.820–11.033 |
| `shape.diamond_100_layers` | 100 `SignalShapeGraph.of` inspections (301 nodes) | 20.553 | 20.318–21.093 |

### Flutter Adapter & Widget Cost Fixtures (`fp_listenable`)

Command:

```sh
flutter test packages/fp_listenable/test/quality/cost_test.dart --concurrency=1 --reporter=expanded
```

| Workload | Variant | Median (ms) | Min–max (ms) | Notes |
|---|---|---:|---:|---|
| `adapter.10hop_10000_writes` | `MutableSignal` | 31.335 | 30.681–31.780 | First in cold test isolate |
| `adapter.10hop_10000_writes` | `BatchValueNotifier` | 16.370 | 16.044–16.845 | Direct subclass adapter |
| `adapter.10hop_10000_writes` | `PlainValueNotifier` | 12.436 | 11.930–13.119 | External `ValueNotifier.asSignal` |
| `adapter.10hop_10000_writes` | `BridgedSignal` | 8.069 | 7.869–8.382 | `readOnly.asValueListenable` |
| `adapter.diamond_50_layers_200_writes` | `fp_signal` (`CombiningSignal2`) | 15.570 | 15.210–16.063 | 50-layer pure diamond |
| `adapter.diamond_50_layers_200_writes` | `fp_listenable` (`CombiningValueListenable2`) | 12.435 | 12.258–13.342 | 50-layer adapter diamond |
| `adapter.widget_selector_100_rows_50_updates` | `ValueListenableSelector` | 90.944 | 88.735–101.069 | 100 rows, 50 pumps, 50 extra rebuilds |
