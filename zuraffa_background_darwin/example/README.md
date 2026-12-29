# zuraffa_background_darwin example

Offline, deterministic example (no credentials, no network).

## Run

```bash
cd zuraffa_background_darwin/example
flutter pub get
flutter analyze
flutter test --concurrency=2
```

Output ends with `[PASS] REQ-XX` lines (`ALL CHECKS PASSED` for the plugin examples).

## Coverage

| Req | Feature | Public surface | Assertions |
| --- | --- | --- | --- |
| REQ-12 | Darwin channel parity | package registration, channel `zuraffa_background` | method names, payload keys, outcome indices (Swift source parity) |

## Known Gaps & Workarounds

- REQ-12: [arrrrny/zuraffa_flutter#144](https://github.com/arrrrny/zuraffa_flutter/issues/144) — Swift plugin fails macOS typecheck.
