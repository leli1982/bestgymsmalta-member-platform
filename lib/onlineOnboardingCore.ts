// Online fulfillment is separate from reception payments.
// These pure helpers do not authorize any database mutation.
export const ONLINE_SOURCE = "online" as const;

export type OnlineSettings = {
  enabled: boolean;
  enabledGymIds: string[];
  revision: number;
};

export function parseOnlineSettings(value: unknown): OnlineSettings {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error("Complete online onboarding settings required.");
  }
  const v = value as Record<string, unknown>;
  if (typeof v.enabled !== "boolean" || !Array.isArray(v.enabledGymIds) ||
      typeof v.revision !== "number" || !Number.isSafeInteger(v.revision) || v.revision < 0 ||
      v.enabledGymIds.length > 100 ||
      v.enabledGymIds.some(id => typeof id !== "string" || !/^[a-z0-9][a-z0-9-]{0,99}$/.test(id))) {
    throw new Error("Invalid online onboarding settings.");
  }
  const enabledGymIds = Array.from(new Set<string>(v.enabledGymIds)).sort();
  if (v.enabled && enabledGymIds.length === 0) throw new Error("Select at least one pilot gym.");
  return { enabled: v.enabled, enabledGymIds, revision: v.revision };
}

// Provisional format: confirm the actual WooCommerce email before public use.
// Never infer that a syntactically valid reference is a paid order.
export function normalizeOnlineOrderReference(value: unknown): string {
  const ref = typeof value === "string" ? value.trim() : "";
  if (ref.length > 32 || !/^#?[0-9]+$/.test(ref)) throw new Error("Invalid online order reference.");
  const canonical = ref.replace(/^#?0*/, "");
  if (!canonical || canonical.length > 20) throw new Error("Invalid online order reference.");
  return canonical;
}

export type OnlineCompletion = {
  entitlementId: string;
  orderReference: string;
  slotNumber: number;
  gymId: string;
  membershipType: "single" | "student" | "couples";
  durationKey: "1_session" | "1_week" | "2_weeks" | "1_month" | "3_months" | "6_months" | "1_year";
  participantCount: number;
  historicalPaidCents: number;
  completedAt: string;
};

// Only completed, immutable ledger snapshots enter this function.
// Values are never mapped to EndOfDayPaymentRow or physical takings.
export function onlineCompletionSection(rows: readonly OnlineCompletion[]) {
  const seen = new Set<string>();
  let historicalPaidCents = 0;
  let participants = 0;
  const items = rows.map(row => {
    if (!row.entitlementId || seen.has(row.entitlementId)) throw new Error("Duplicate or missing online redemption ID.");
    if (!Number.isSafeInteger(row.historicalPaidCents) || row.historicalPaidCents < 0 ||
        !Number.isSafeInteger(row.slotNumber) || row.slotNumber < 1 || row.slotNumber > 100 ||
        !Number.isFinite(Date.parse(row.completedAt)) ||
        row.participantCount !== (row.membershipType === "couples" ? 2 : 1)) {
      throw new Error("Invalid online completion.");
    }
    const reference = normalizeOnlineOrderReference(row.orderReference);
    seen.add(row.entitlementId);
    historicalPaidCents += row.historicalPaidCents;
    participants += row.participantCount;
    if (!Number.isSafeInteger(historicalPaidCents)) throw new Error("Invalid historical online subtotal.");
    return { ...row, orderReference: reference, redemptionReference: "#" + reference + "-" + String(row.slotNumber).padStart(2, "0") };
  });
  return { items, completedCount: items.length, participantCount: participants, historicalPaidCents, physicalTakingsCents: 0 as const };
}
