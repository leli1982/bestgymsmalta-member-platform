# Member ban design — approved 28 December 2026

Add a separate, permanent Super Admin ban; do not delete the member or rewrite
past contracts/payments. Store a required staff-visible reason, identity snapshot,
actor/time, and explicit lift. The ban archives the member using the existing
audited archive workflow, so gym/app entry and all renewals of the exact account
are stopped. Lifting does not restore access or renew. Existing shared active
Couples archive safety remains: resolve the joint contract before banning one
partner, rather than silently harming the other partner.

Use the permanent member UUID and BGM number for exact matches, and normalized
complete first/last-name tokens plus exact birth date for suspected matches. Name
order and case do not change the match. Missing DOB means exact-only. Staff see
the recorded photo when authorized, name, number, DOB, and reason. On suspected
matches, they confirm a different person (one application/participant/ban,
identity-bound, auditable) or decline. They cannot override an exact match.
Declining a paid application must leave the recorded payment untouched, hold
activation even after identity edits or ban lifting, and direct staff to management for payment resolution and cancellation. Staff must start a fresh application after correcting an erroneous decline; a stale confirmation must never approve updated identity details. No public applicant receives the
reason, picture, or ban record. Offline sales cannot reliably check fresh bans
until reconnect; stage the record for manual review instead of auto-activation.

Approaches: application-only flags are easy to bypass; hard blocking by name-DOB
risks innocent applicants. A database-backed ban and per-application review with
a server-authoritative payment/activation guard gives both prevention and human
identity judgment. Use the existing Next/Supabase/BGM design and staff session
permissions. No targeted member or other real PII is hardcoded; the authorized
Super Admin will use the new action. Build separately, test on synthetic TEST
fixtures, and keep main/LIVE unchanged until verification is complete.
