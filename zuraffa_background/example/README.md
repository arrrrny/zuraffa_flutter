# zuraffa_background example

Offline, deterministic example (no credentials, no network).

## Run

```bash
cd zuraffa_background/example
flutter pub get
flutter analyze
flutter test --concurrency=2
```

Output ends with `[PASS] REQ-XX` lines (`ALL CHECKS PASSED` for the plugin examples).

## Coverage

| Req | Feature | Public surface | Assertions |
| --- | --- | --- | --- |
| REQ-10 | Plugin, storage, module | ZfaBackground, JsonFileBackgroundStorage, MethodChannelZfaBackgroundPlatform, ZfaBackgroundModule | channel payloads, persistence across reopen, module stop |

## Known Gaps & Workarounds

None.
