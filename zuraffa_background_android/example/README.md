# zuraffa_background_android example

Offline, deterministic example (no credentials, no network).

## Run

```bash
cd zuraffa_background_android/example
flutter pub get
flutter analyze
flutter test --concurrency=2
```

Output ends with `[PASS] REQ-XX` lines (`ALL CHECKS PASSED` for the plugin examples).

## Coverage

| Req | Feature | Public surface | Assertions |
| --- | --- | --- | --- |
| REQ-11 | Android channel parity | package registration, channel `zuraffa_background` | method names, payload keys, work-name prefix, outcome indices (Kotlin source parity) |

## Known Gaps & Workarounds

None.
