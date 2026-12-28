# zuraffa_background_platform_interface example

Offline, deterministic example (no credentials, no network).

## Run

```bash
cd zuraffa_background_platform_interface/example
dart pub get
dart analyze --fatal-infos
dart run
```

Output ends with `[PASS] REQ-XX` lines (`ALL CHECKS PASSED` for the plugin examples).

## Coverage

| Req | Feature | Public surface | Assertions |
| --- | --- | --- | --- |
| REQ-09 | Contract and wire codec | BackgroundSchedulerAdapter, BackgroundStorage, InMemoryBackgroundStorage, ZfaBackgroundPlatform, BackgroundScheduleDesc, BackgroundRunOutcomeWire, wireFromOutcome, outcomeFromWire | round-trip, ledger semantics, typed failures |

## Known Gaps & Workarounds

None.
