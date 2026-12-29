# Crimpdeq core in Blood

A port of `lib/protocol/` and `lib/analysis/` to [Blood](https://blood-lang.org), with the best
benchmark and hold time functions of `lib/models/training_models.dart` that they use. It has no UI,
Bluetooth or storage, and **the app does not use it yet**: the Flutter app in `lib/` is unchanged.

The rest of the app waits for a UI framework. [Vorma](https://vorma.dev), the planned one, had not
published its Blood version as of 2026-12-29.

| File                | Port of                                                                                    |
| ------------------- | ------------------------------------------------------------------------------------------ |
| `protocol.blood`    | `progressor_protocol.dart`                                                                 |
| `force.blood`       | `timestamp_unwrapper`, `force_stats`, `force_trace`, `attempts`, `force_recording`, `steady_load` |
| `holds.blood`       | `hold_tracker`                                                                             |
| `calibration.blood` | `battery`, `calibration_check`, `calibration_curve`                                        |
| `training.blood`    | `opengrips_curve`, `warmup`                                                                |

Blood is pre-alpha and breaks compatibility between releases, so `package.blood` pins 0.0.25, the
latest version that blood-anything 0.3.0 accepts.

## Checks

```sh
blood check && blood lint && blood test
./verify.sh      # needs dart and blood-anything 0.3.0 on the PATH, and the pub cache filled
```

blood-anything cannot translate Dart, so the port is written by hand and blood-anything compares it
with the original. `reference/` compiles the app's own `lib/` into a command that prints results for
generated inputs, `replay.blood` prints the same from the port, and `verify.sh` requires the same
bytes. Numbers are compared bit by bit, except the results of `exp` and `log`, compared to 1e-9.

When `lib/protocol/` or `lib/analysis/` changes, change the port too, or `verify.sh` fails.

## Performance

Processing 10 minutes of notifications at 1000 SPS, best of 5 runs, on an Apple silicon Mac
(2026-12-29, Dart 3.13.5, Node 26.15):

| Build                 | Live recording | Steady load (calibration only) |
| --------------------- | -------------: | -----------------------------: |
| Dart, native          |         345 ms |                        9405 ms |
| Dart, JavaScript      |         168 ms |                        4549 ms |
| Blood, native         |          14 ms |                         710 ms |
| Blood, WebAssembly    |          21 ms |                         715 ms |

Both languages compute the same results. Even the slowest live recording takes under 0.1% of the
10 minutes, so this does not make the app feel faster by itself.

```sh
reference/build.sh dart bench.dart .ports/bench-dart && .ports/bench-dart
reference/build.sh dart bench.dart .ports/bench-dart.js js && node -r ./.ports/bench-dart.js -e 0
blood build crimpdeq.bench.main -o .ports/bench && .ports/bench
# Needs wasm-ld, or BLOOD_WASM_LD set to it.
blood build crimpdeq --emit cdylib --target wasm32-unknown-unknown -o .ports/crimpdeq.wasm
node bench.mjs .ports/crimpdeq.wasm
```
