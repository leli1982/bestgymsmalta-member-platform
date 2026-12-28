# Member Ban Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the approved Super Admin ban and staff identity warning without weakening existing membership controls.
**Architecture:** Private tables and security-definer functions with service-only execution; existing archive, rejection, and payment transactions remain authoritative. Staff-only lookup/review endpoints and popup consume canonical server results.
**Tech Stack:** PostgreSQL/Supabase, Next.js route handlers, React/TypeScript.
**Spec:** docs/superpowers/specs/2026-12-28-member-ban-design.md

## Global Constraints
- Feature branch only; test synthetic fixtures in TEST, never real members.
- All active bans block exact account restoration and activation; name+DOB needs a recorded different-person decision for each actual application participant.
- All protected data stays authenticated, private and no-store.
- Preserve payment/history; a paid decline must never silently refund or cancel.
- Empty ban table preserves existing workflows.

## Review Focus
- Missing photo/DOB, case/order variations, exact account versus suspected person.
- Multiple matches and Couples participants, stale reviews after identity changes.
- Ban imposed after application creation or between payment and activation.
- Offline sync when a fresh ban cannot be checked locally.
- Restore/unban, permission and cross-gym boundary.

### Task 1: Database enforcement
- [x] Create failing SQL fixtures for exact archive/restore and name+DOB verification before payment/activation.
- [x] Implement migration establishing private ban/review tables, normalized identity functions, admin mutation, match/review RPC, restoration/payment/activation triggers.
- [x] Run rollback-only SQL fixtures in TEST, check grants and RLS.
### Task 2: Staff and admin endpoints/UI
- [x] Create failing contract tests for authorized controls, exact number lookup, reason/photo warning, different-person decision and same-person rejection.
- [x] Implement admin ban route and editor section; staff search response, pending review endpoint and dialog; handle multiple matches and stale reviews.
- [x] Run focused tests.
- [ ] Check TypeScript with full repository dependencies.
### Task 3: Offline/preview integration and branch verification
- [ ] Test offline review routing and TEST-only preview guard.
- [x] Guard offline sync, allow no unauthorized overrides. Add branch to TEST-only preview allowlist.
- [x] Independently review changes and address findings.
- [ ] Run full existing CI and TEST end-to-end/concurrency checks; keep change on feature branch until verified.
