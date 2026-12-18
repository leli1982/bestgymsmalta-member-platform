# Tal-Qroqq parallel-run reconciliation — offline pilot tool

User confirmed Tal-Qroqq as the first pilot. Do **not** begin the pilot, collect real biometric data, enable actual attendance or change LIVE until the outstanding independent technical verification, installed acceptance and explicit rollout approval are obtained. The old clock remains authoritative for payroll throughout the pilot. This tool is a comparison aid, never a substitute for the independent encrypted attendance transaction verification.

## Inputs and run

The actual export formats for the legacy and proposed clock are still unknown. An authorized administrator must first map each export to a common, pseudonymous staff reference (same reference for the same person in both files; no names, biometrics, credentials or employee information needed by the tool). Filter to the Tal-Qroqq gym, preserve every event including duplicates, and use matching Malta calendar date coverage. Do not silently drop events or assume an empty export proves no attendance.

Required exact UTF-8 CSV header and illustrative fictional events:

```csv
staff_ref,gym_id,event_type,event_time
DEMO01,bgm-talqroqq,IN,2026-12-18T08:00:00+01:00
DEMO01,bgm-talqroqq,OUT,2026-12-18T12:00:00+01:00
```

- Staff ref: pseudonymous ID containing 1–64 letters, digits, underscore or hyphen (starts with a letter/digit).
- Gym ID must be `bgm-talqroqq`; type must be `IN` or `OUT`.
- Time must include seconds and an explicit numeric offset or `Z`. The instant is displayed in Europe/Malta; it is not guessed from a local ambiguous timestamp.
- The input period is 1–31 inclusive Malta dates. Include complete sessions and manually review boundary issues; if a session starts before or ends after the export window, the report flags incomplete IN/OUT rather than guessing hours.
- Two distinct regular files, each at most 5 MB / 10,000 rows. No network, package install, database access or writes to either export. Use Node.js 20+ (tested with Node 24.24.0).

Example command in the tool directory (illustrative dates, **not authorization to run a real pilot**):

```bash
node reconcile.mjs --old old.csv --new new.csv --from 2026-12-18 --to 2026-12-31 --out review.html --tolerance-seconds 120
```

Open the new HTML output locally in a browser. Each output filename must be new; the tool refuses overwrites. Keep exports and reports restricted to authorized staff on their own system; do not upload actual employee exports to this repository or chat. The tool does not contact any BGM endpoint.

## Interpretation

The report compares old/new counts by day, every matched pair, signed timing differences, unmatched events, exact duplicates, ambiguous matches and IN/OUT sequencing. Matching is order-preserving by staff reference and event type; it maximizes count and minimizes absolute offset. Default tolerance is **120 seconds** (proposed, adjustable 0–300 seconds), not a release requirement or an acceptable payroll variance. Match windows may span midnight; cross-date matches are visibly flagged. Even a match within tolerance can reflect a genuine discrepancy; inspect all differences.

Observed duration uses elapsed seconds and assigns a cross-midnight session to the IN date for review only. Incomplete/invalid sequences are flagged and suppress totals for the affected staff reference. Missing totals are unresolved, not zero. Neither report nor matching can detect events missing from both systems, wrong identity mapping, incomplete exports or backend correctness/security. No automatic PASS or payroll approval. The old clock stays official until explicit pilot acceptance.

## Verification

Run the new synthetic-only tests:

```bash
node --test reconcile.test.mjs
```

Local Node 24.24.0 run: 18/18 tests passed. Tests include matching logic, duplicate and missing events, two shifts, midnight, DST, malformed input, coverage warnings, no external scripts/URLs, CLI report generation and refusal to overwrite. No actual user/employee records, fingerprints or attendance database used. No previous installer tests repeated. No runtime or deployment changes.
