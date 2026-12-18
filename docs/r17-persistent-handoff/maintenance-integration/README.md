# R17 maintenance lifecycle integration — disposable Windows worker

Builds on the isolated immutable release store. This tests the installer-side
sequence with a real, disposable Scheduled Task under Local Service (session 0).
It does not load candidate application code, contact a backend, launch a kiosk,
access credentials or install a reader. Generated package files are harmless text.

The maintenance transaction writes a durable recovery journal before quiescing,
verifies the owned task, switches the checked selector, starts the worker and
requires fresh challenge/PID/process-start/Local Service readiness before
committing. A failed startup or interrupted journal triggers restoration only
when the selector and previous verified release agree. An unknown selector or
unconfirmed rollback leaves the journal for review rather than retrying.

This is not a power-loss guarantee: the tests inject interrupted transaction
states and a failed process startup, not arbitrary disk failure. The fixture
root guard remains in effect; it will not maintain the installed R17 or V11.1
root. Actual migration of the installed flat code layout, trust in publisher
signatures, stable runtime dispatch, ACL review and hardware/attendance
release gates are separate milestones.
