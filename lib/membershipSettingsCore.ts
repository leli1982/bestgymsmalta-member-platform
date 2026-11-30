export type MembershipType = "single" | "student" | "couples";

export type MembershipDurationKey =
  | "1_session"
  | "1_week"
  | "2_weeks"
  | "1_month"
  | "3_months"
  | "6_months"
  | "1_year";

export type DeclarationKey =
  | "gym_rules"
  | "legacy_declaration"
  | "privacy"
  | "health"
  | "guardian";

export type PriceEntry = {
  membershipType: MembershipType;
  durationKey: MembershipDurationKey;
  amountCents: number;
  currency: "EUR";
  isActive?: boolean;
};

const MEMBERSHIP_TYPES: readonly MembershipType[] = ["single", "student", "couples"];
const DURATION_KEYS: readonly MembershipDurationKey[] = [
  "1_session",
  "1_week",
  "2_weeks",
  "1_month",
  "3_months",
  "6_months",
  "1_year",
];

export function normalizeDiscountCode(value: string): string {
  return value.trim().toUpperCase();
}

export function validatePriceMatrix(
  entries: PriceEntry[],
): { ok: true } | { ok: false; error: string } {
  const legacyDurationKeys = DURATION_KEYS.filter((key) => key !== "1_session");
  const isLegacyMatrix = entries.length === MEMBERSHIP_TYPES.length * legacyDurationKeys.length;
  const isCurrentMatrix = entries.length === MEMBERSHIP_TYPES.length * DURATION_KEYS.length;
  if (!isLegacyMatrix && !isCurrentMatrix) {
    return { ok: false, error: "Price matrix must contain exactly 18 legacy or 21 current combinations." };
  }

  const expectedDurations = isLegacyMatrix ? legacyDurationKeys : DURATION_KEYS;
  const expected = new Set(
    MEMBERSHIP_TYPES.flatMap((membershipType) =>
      expectedDurations.map((durationKey) => `${membershipType}:${durationKey}`),
    ),
  );
  const seen = new Set<string>();

  for (const entry of entries) {
    if (
      !MEMBERSHIP_TYPES.includes(entry.membershipType) ||
      !DURATION_KEYS.includes(entry.durationKey)
    ) {
      return { ok: false, error: "Price matrix contains an unsupported combination." };
    }
    if (!Number.isInteger(entry.amountCents) || entry.amountCents < 0) {
      return { ok: false, error: "Price amounts must be non-negative integer cents." };
    }
    if (entry.isActive !== undefined && typeof entry.isActive !== "boolean") {
      return { ok: false, error: "Price availability must be active or inactive." };
    }
    if (entry.isActive !== false && entry.amountCents === 0) {
      return { ok: false, error: "An active membership duration must have a positive price." };
    }
    if (entry.currency !== "EUR") {
      return { ok: false, error: "Price currency must be EUR." };
    }

    const key = `${entry.membershipType}:${entry.durationKey}`;
    if (seen.has(key)) {
      return { ok: false, error: `Duplicate price combination: ${key}.` };
    }
    seen.add(key);
    expected.delete(key);
  }

  if (expected.size > 0) {
    return { ok: false, error: "Price matrix is missing a required combination." };
  }

  for (const membershipType of MEMBERSHIP_TYPES) {
    if (!entries.some((entry) => entry.membershipType === membershipType && entry.isActive !== false)) {
      return { ok: false, error: "Each membership type must offer at least one active duration." };
    }
  }

  return { ok: true };
}

// A percentage is represented as integer hundredths of one percent for exact cent rounding.
export function isVoucherPercentage(value: number): boolean {
  return Number.isFinite(value) && value >= 0 && value <= 100 && Math.abs(value * 100 - Math.round(value * 100)) < 1e-8;
}

export function discountAmountCents(base: number, percentage: number): number {
  if (!Number.isInteger(base) || base < 0) {
    throw new Error("Invalid base price.");
  }
  if (!isVoucherPercentage(percentage) || percentage <= 0) {
    throw new Error("Invalid discount percentage.");
  }
  const hundredths = Math.round(percentage * 100);
  return Math.round((base * hundredths) / 10000);
}

export function requiredDeclarationKeys(): DeclarationKey[] {
  return ["gym_rules", "privacy", "health"];
}
