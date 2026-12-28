import assert from "node:assert/strict";
import test from "node:test";
import { evaluateBarcodeAccess } from "../lib/barcodeAccessCore.ts";
import { evaluateNfcAccess } from "../lib/nfcAccessCore.ts";
import { nfcReceptionPresentation } from "../lib/nfcReceptionCore.ts";

const member = { status: "archived", membershipExpiry: "2025-01-01", activeBan: true };
const today = "2026-12-29";

test("a permanent ban is distinct from ordinary expiration or archival", () => {
  assert.deepEqual(evaluateBarcodeAccess({ member, today }), { result: "banned", granted: false });
  assert.deepEqual(evaluateBarcodeAccess({ member: { ...member, activeBan: false }, today }), { result: "inactive", granted: false });
  assert.deepEqual(evaluateBarcodeAccess({ member: { status: "active", membershipExpiry: "2027-01-01", activeBan: true }, today }), { result: "banned", granted: false });
});

test("NFC bans override expiration and previous disabled credentials, without overriding unknown cards", () => {
  for (const status of ["active", "disabled"]) {
    assert.deepEqual(evaluateNfcAccess({ card: { status }, member, today }), { result: "banned", granted: false });
  }
  assert.deepEqual(evaluateNfcAccess({ card: null, member, today }), { result: "unknown_card", granted: false });
});

test("NFC ban display is a persistent explicit warning", () => {
  assert.deepEqual(nfcReceptionPresentation("banned"), { title: "PERMANENTLY BANNED", tone: "warning", severity: "danger", autoResetMs: null });
});
