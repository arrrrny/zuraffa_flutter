# 🦒 zuraffa_flutter

[![Pub Version](https://img.shields.io/pub/v/zuraffa_flutter)](https://pub.dev/packages/zuraffa_flutter)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://opensource.org/licenses/MIT)
[![Documentation](https://img.shields.io/badge/docs-docusaurus-blue)](https://arrrrny.github.io/zuraffa/)
[![zread](https://img.shields.io/badge/Ask_Zread-_.svg?style=flat&color=00b0aa&labelColor=000000&logo=data%3Aimage%2Fsvg%2Bxml%3Bbase64%2CPHN2ZyB3aWR0aD0iMTYiIGhlaWdodD0iMTYiIHZpZXdCb3g9IjAgMCAxNiAxNiIgZmlsbD0ibm9uZSIgeG1sbnM9Imh0dHA6Ly93d3cudzMub3JnLzIwMDAvc3ZnIj4KPHBhdGggZD0iTTQuOTYxNTYgMS42MDAxSDIuMjQxNTZDMS44ODgxIDEuNjAwMSAxLjYwMTU2IDEuODg2NjQgMS42MDE1NiAyLjI0MDFWNC45NjAxQzEuNjAxNTYgNS4zMTM1NiAxLjg4ODEgNS42MDAxIDIuMjQxNTYgNS42MDAxSDQuOTYxNTZDNS4zMTUwMiA1LjYwMDEgNS42MDE1NiA1LjMxMzU2IDUuNjAxNTYgNC45NjAxVjIuMjQwMUM1LjYwMTU2IDEuODg2NjQgNS4zMTUwMiAxLjYwMDEgNC45NjE1NiAxLjYwMDFaIiBmaWxsPSIjZmZmIi8%2BCjxwYXRoIGQ9Ik00Ljk2MTU2IDEwLjM5OTlIMi4yNDE1NkMxLjg4ODEgMTAuMzk5OSAxLjYwMTU2IDEwLjY4NjQgMS42MDE1NiAxMS4wMzk5VjEzLjc1OTlDMS42MDE1NiAxNC4xMTM0IDEuODg4MSAxNC4zOTk5IDIuMjQxNTYgMTQuMzk5OUg0Ljk2MTU2QzUuMzE1MDIgMTQuMzk5OSA1LjYwMTU2IDE0LjExMzQgNS42MDE1NiAxMy43NTk5VjExLjAzOTlDNS42MDE1NiAxMC42ODY0IDUuMzE1MDIgMTAuMzk5OSA0Ljk2MTU2IDEwLjM5OTlaIiBmaWxsPSIjZmZmIi8%2BCjxwYXRoIGQ9Ik0xMy43NTg0IDEuNjAwMUgxMS4wMzg0QzEwLjY4NSAxLjYwMDEgMTAuMzk4NCAxLjg4NjY0IDEwLjM5ODQgMi4yNDAxVjQuOTYwMUMxMC4zOTg0IDUuMzEzNTYgMTAuNjg1IDUuNjAwMSAxMS4wMzg0IDUuNjAwMUgxMy43NTg0QzE0LjExMTkgNS42MDAxIDE0LjM5ODQgNS4zMTM1NiAxNC4zOTg0IDQuOTYwMVYyLjI0MDFDMTQuMzk4NCAxLjg4NjY0IDE0LjExMTkgMS42MDAxIDEzLjc1ODQgMS42MDAxWiIgZmlsbD0iI2ZmZiIvPgo8cGF0aCBkPSJNNCAxMkwxMiA0TDQgMTJaIiBmaWxsPSIjZmZmIi8%2BCjxwYXRoIGQ9Ik00IDEyTDEyIDQiIHN0cm9rZT0iI2ZmZiIgc3Ryb2tlLXdpZHRoPSIxLjUiIHN0cm9rZS1saW5lY2FwPSJyb3VuZCIvPgo8L3N2Zz4K&logoColor=ffffff)](https://zread.ai/arrrrny/zuraffa_flutter)

**The Flutter UI layer of the Zuraffa framework.**

`zuraffa_flutter` is the Flutter facade generated from `zuraffa_core` by
`zuraffa_codegen`. It re-exports the entire pure-Dart core
([`zuraffa`](https://pub.dev/packages/zuraffa)), so one import gives you the
framework plus the Flutter bridge widgets that connect it to a widget tree.

The package is on the **8.0.0-dev line** and is published in lockstep with the
core: every `zuraffa_flutter` release shares the core's version number.

`lib/` is emitter output, not source. The facade is exactly what
`zuraffa_codegen` produces from `zuraffa_core`, and CI verifies the committed
tree byte-for-byte against the generator.

---

## Installation

```yaml
dependencies:
  zuraffa_flutter: ^8.0.0-dev.72
```

```dart
import 'package:zuraffa_flutter/zuraffa_flutter.dart';
```

This package re-exports `zuraffa_core`. Applications that need umbrella-only
APIs must add `zuraffa` as a separate dependency and import it.

---

## What the facade provides

The v8 facade is the six Layer 3 bridges below, plus the `zuraffa_core`
re-export. They are real widgets, not pass-through placeholders: each one
scopes or observes something for the subtree it mounts.

| Widget | Purpose |
| --- | --- |
| `CleanView<T>` | Renders the `AsyncSlice<T>` slot (ready / loading / empty / error) and scopes a `ZfaContext` for the subtree |
| `ControlledWidget<C>` | Exposes a `ZfaController` through `of` / `dispatch` and rebuilds on its state changes; `.create` owns the controller, `.value` borrows one |
| `ZfaScope<T>` | A minimal typed `InheritedWidget` (`of` / `maybeOf`) with no `provider` or `get_it` dependency |
| `ZfaSignalBuilder<T>` | Subscribes to a `ZfaSignal` or `ZfaComputed` and rebuilds only the subtree its builder returns |
| `ZuraffaAppRunner` | Boots the app: awaits `bootstrap`, mounts the `ZfaContainer` scope, then the router seam or builder |
| `FlutterUncaughtErrorBridge` | Funnels `FlutterError.onError` and `PlatformDispatcher.onError` into `AppFailure` while mounted, restoring both on teardown |

```dart
import 'package:flutter/widgets.dart';
import 'package:zuraffa_flutter/zuraffa_flutter.dart';

void main() {
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: FlutterUncaughtErrorBridge(
        onFailure: (failure) => debugPrint(failure.message),
        child: ZuraffaAppRunner(
          bootstrap: () => ZuraffaBootstrap.run(
            descriptors: const <ZorphyEntityDescriptor>[],
            persistence: ZfaPersistenceDescriptor.inMemory(),
          ),
          loading: (_) => const Text('loading'),
          builder: (context, bootstrap) => CleanView<String>(
            slice: const AsyncSliceReady<String>(data: 'hello'),
            ready: (context, data) => Text(data),
          ),
        ),
      ),
    ),
  );
}
```

A bridge composes with the others and rebuilds when its inputs change; see
`verification/test/` for the behavioural proof of each one, including a real
`GoRouter` composition.

---

## Code generation

The `zfa` CLI lives in
[`zuraffa_codegen`](https://pub.dev/packages/zuraffa_codegen):

```bash
dart pub global activate zuraffa_codegen
```

Common commands in a Zuraffa project:

```bash
zfa init                 # initialize a project
zfa make plugin[:Target] # run one generator plugin
zfa verify               # run pub get, analyze and test in the project
zfa catalog              # list the available plugins and symbols
zfa doctor               # inspect local tooling and project health
```

`zfa make` is the generation surface: it runs one plugin atomically and can be
chained with `--then`. See `zfa make --help` for the plugin list.

---

## Development

This repository is the facade, so most changes are a re-emit rather than a
hand edit. The gates:

```bash
flutter pub get
dart format --output=none --set-exit-if-changed lib verification
flutter analyze --fatal-infos
(cd verification && flutter pub get --enforce-lockfile && flutter test --concurrency=2)
dart pub global activate zuraffa_ci '^1.2.0'   # provides zci; add ~/.pub-cache/bin to PATH
(cd verification && zci api-golden check --package-path ..)
./tools/flutter_smoke_gate.sh --verify-guard   # zero-override consumer gate
./scripts/local_ci.sh                         # the whole CI workflow, locally
```

`api.txt` is the committed public-API golden. Regenerate it in the same PR
whenever an exported declaration changes:

```bash
(cd verification && zci api-golden write --package-path ..)
```

`zci` is the `zuraffa_ci` binary activated in the gate block above; when
`~/.pub-cache/bin` is not on `PATH`, reach it as
`dart pub global run zuraffa_ci:zci`.

See `AGENTS.md` for the emitter and verification workflow.

---

## Sponsor

[![https://zuzu.dev](./assets/zikzak-ai.png)](https://zuzu.dev) [![Sponsored by ZikZak AI](https://img.shields.io/badge/Sponsored%20by-ZikZak%20AI-8A2BE2?style=flat-square&logo=heart)](https://zuzu.dev)

Thanks to ZikZak AI for sponsoring this project!

---

## Learn more

- [`zuraffa_flutter` on pub.dev](https://pub.dev/packages/zuraffa_flutter)
- [Core `zuraffa` README](https://pub.dev/packages/zuraffa)
- [zuraffa docs](https://arrrrny.github.io/zuraffa/)
- `AGENTS.md` and `PUBLISH.md` in this repository

Made with 🦒 and ⚡ by the Zuraffa project.
