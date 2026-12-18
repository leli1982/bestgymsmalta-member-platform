# CP laptop — actual supervised no-capture reader readiness PASS, 18 December 2026

User explicitly approved connecting reader for one isolated no-capture startup check. The built single EXE (unsigned internal TEST only, no vendor binaries embedded) was run on CP laptop and the following actual output was reported:

```
Waiting for protected Local Service. This check calls only reader startup and close; do not place a finger.
RESULT: OPEN_CLOSE_CONFIRMED
PHYSICAL_CAPTURE: false
ATTENDANCE_RECORDED: false
CLEANUP: PASS
Diagnostic exit code: 0. Press Enter to close.
```

Actual hardware startup and close through the contained Local Service child passed, including diagnostic temporary task and directory cleanup as reported by the program. Prior driver store identity/version and exact hashes of four unsigned SDK DLLs matched. This is not capture, matching, enrollment or attendance acceptance. No repeat required. User instructed to unplug reader after this check.

Source commit b43885df52bac317f5f9184b09697a76459f3d49, CI run 50265839439 job 155035516277: eight generated classification/containment tests passed. Actual artifact SHA-256 0ebd3650f31e35c6f25e9e4695cb74aff344b814afd6ee6b0cf09eff44f42921; Library libfile_972819bf399881919aa127fb6bfe8735. Existing V11.1 and R2 untouched.

Read-only TEST backend independently checked immediately before and following reported result: R17 gate false, zero legacy unrevoked continuous authorizations, zero legacy unexpired kiosk windows, isolated scope false. No database or LIVE mutation. Do not retry the separately blocked encrypted transaction proof. Physical recognition / enrollment, secure actual attendance API, device trust and release installer acceptance still not proved.
