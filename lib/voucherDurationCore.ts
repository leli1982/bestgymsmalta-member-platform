import { isValidCalendarDate } from "./maltaDate.ts";
export const FIXED_PRICE_DURATION_KEYS = ["1_week", "2_weeks", "1_month", "3_months", "6_months", "1_year"] as const;
export type FixedVoucherPrices = Record<string, number>;
export function parseFixedVoucherPrices(value: unknown): FixedVoucherPrices | null {
  if (value === null || value === undefined) return null;
  if (typeof value !== "object" || Array.isArray(value)) throw new Error("Enter fixed prices by membership duration.");
  const entries = Object.entries(value as Record<string, unknown>);
  if (!entries.length || entries.some(([key, amount]) =>
    !(FIXED_PRICE_DURATION_KEYS as readonly string[]).includes(key) ||
    typeof amount !== "number" || !Number.isSafeInteger(amount) || amount <= 0 || amount > 99999999
  )) throw new Error("Fixed prices must be positive integer cents for eligible membership durations. Single sessions are excluded.");
  return Object.fromEntries(entries.sort(([a], [b]) => a.localeCompare(b))) as FixedVoucherPrices;
}
export function fixedVoucherPrice(voucher: { fixed_prices_cents?: FixedVoucherPrices | null }, duration: string, base: number): number | null {
  if (voucher.fixed_prices_cents == null) return null;
  const amount = voucher.fixed_prices_cents[duration];
  if (!Number.isSafeInteger(amount) || amount <= 0 || !Number.isSafeInteger(base) || amount > base) {
    throw new Error("Fixed voucher price is unavailable or above the membership base price.");
  }
  return amount;
}

/** Voucher promotion terms are separate from purchased duration and price. */
export const PROMOTION_FIELDS = "extension_months, extension_days, eligible_duration_keys, eligible_membership_types, eligible_application_kinds, eligible_gym_ids";

export type TimedVoucherBonus = {
  bonus_months?: number;
  bonus_days?: number;
  extension_days?: number;
  bonus_valid_from?: string | null;
  bonus_valid_until?: string | null;
};

export function effectiveVoucherExtension(voucher: TimedVoucherBonus & { extension_months?: number }, today: string): number {
  const bonus = voucher.bonus_months && voucher.bonus_valid_from && voucher.bonus_valid_until &&
    today >= voucher.bonus_valid_from && today <= voucher.bonus_valid_until
    ? voucher.bonus_months : 0;
  return (voucher.extension_months || 0) + bonus;
}

export function effectiveVoucherDays(voucher: TimedVoucherBonus, today: string): number {
  const active = voucher.bonus_valid_from && voucher.bonus_valid_until && today >= voucher.bonus_valid_from && today <= voucher.bonus_valid_until;
  return (voucher.extension_days || 0) + (active ? (voucher.bonus_days || 0) : 0);
}

export function voucherExtensionLabel(months = 0, days = 0): string {
  const parts = [months ? `${months} ${months === 1 ? "month" : "months"}` : "", days ? `${days} ${days === 1 ? "day" : "days"}` : ""].filter(Boolean);
  return parts.length ? `+${parts.join(" ")} free` : "";
}

export function parseTimedVoucherBonus(body: Record<string, unknown>, percentage: number, permanentMonths: number, permanentDays = 0) {
  const months = Number(body.bonusMonths ?? 0);
  if (!Number.isInteger(months) || months < 0 || months > 120) throw new Error("Bonus months must be a whole number from 0 to 120.");
  const days = Number(body.bonusDays ?? 0);
  if (!Number.isInteger(days) || days < 0 || days > 365) throw new Error("Bonus days must be a whole number from 0 to 365.");
  if (!months && !days) return { bonus_months: 0, bonus_days: 0, bonus_valid_from: null, bonus_valid_until: null };
  if (percentage <= 0 && permanentMonths <= 0 && permanentDays <= 0) throw new Error("The original voucher must have a discount or permanent free months.");
  if (permanentMonths + months > 120) throw new Error("Permanent and bonus free months together cannot exceed 120.");
  if (permanentDays + days > 365) throw new Error("Permanent and bonus free days together cannot exceed 365.");
  const from = String(body.bonusValidFrom || ""), until = String(body.bonusValidUntil || "");
  if (!isValidCalendarDate(from) || !isValidCalendarDate(until) || from > until) throw new Error("Choose valid bonus start and end dates (inclusive).");
  return { bonus_months: months, bonus_days: days, bonus_valid_from: from, bonus_valid_until: until };
}

export type VoucherPromotion = TimedVoucherBonus & {
  fixed_prices_cents?: FixedVoucherPrices | null;
  extension_months: number;
  eligible_duration_keys: string[] | null;
  eligible_membership_types: string[] | null;
  eligible_application_kinds: string[] | null;
  eligible_gym_ids: string[] | null;
};

export type VoucherApplication = {
  id: string;
  membership_type: string;
  duration_key: string;
  application_kind: string;
  enrollment_gym_id: string;
  start_date: string | null;
  expiry_date: string | null;
  base_price_cents: number | null;
  price_catalog_version_id: string | null;
  access_scope: string;
  access_gym_id: string | null;
};

export type VoucherTerms = VoucherPromotion & {
  code: string;
  percentage: number;
  active: boolean;
  valid_from: string | null;
  valid_until: string | null;
  max_uses: number | null;
  reimbursement_value_cents: number | null;
  requires_verification: boolean;
};

export function hasAdvancedVoucherTerms(voucher: VoucherPromotion): boolean {
  return voucher.fixed_prices_cents != null || voucher.extension_months > 0 || (voucher.extension_days || 0) > 0 || voucher.eligible_duration_keys !== null ||
    voucher.eligible_membership_types !== null || voucher.eligible_application_kinds !== null ||
    voucher.eligible_gym_ids !== null;
}

export function isVoucherEligible(voucher: VoucherPromotion, application: Pick<VoucherApplication, "membership_type" | "duration_key" | "application_kind" | "enrollment_gym_id">): boolean {
  return ((voucher.extension_months === 0 && !voucher.extension_days) || application.duration_key !== "1_session") &&
    (!voucher.fixed_prices_cents || Object.prototype.hasOwnProperty.call(voucher.fixed_prices_cents, application.duration_key)) &&
    (!voucher.eligible_duration_keys || voucher.eligible_duration_keys.includes(application.duration_key)) &&
    (!voucher.eligible_membership_types || voucher.eligible_membership_types.includes(application.membership_type)) &&
    (!voucher.eligible_application_kinds || voucher.eligible_application_kinds.includes(application.application_kind)) &&
    (!voucher.eligible_gym_ids || voucher.eligible_gym_ids.includes(application.enrollment_gym_id));
}

// Same UTC month rollover as calculateMembershipExpiry. SQL uses month-start
// plus day offset, deliberately matching JS rather than PostgreSQL month clamp.
export function extendVoucherExpiry(baseExpiryDate: string, extensionMonths: number, extensionDays = 0): string {
  const date = new Date(baseExpiryDate + "T00:00:00.000Z");
  if (!/^\d{4}-\d{2}-\d{2}$/.test(baseExpiryDate) || !Number.isFinite(date.getTime()) ||
      date.toISOString().slice(0, 10) !== baseExpiryDate ||
      !Number.isInteger(extensionMonths) || extensionMonths < 0 || extensionMonths > 120 || !Number.isInteger(extensionDays) || extensionDays < 0 || extensionDays > 365) {
    throw new Error("Invalid voucher expiry or extension.");
  }
  date.setUTCMonth(date.getUTCMonth() + extensionMonths);
  date.setUTCDate(date.getUTCDate() + extensionDays);
  return date.toISOString().slice(0, 10);
}

export function buildVoucherQuote(voucher: VoucherTerms, application: VoucherApplication, today: string) {
  const effectiveMonths = effectiveVoucherExtension(voucher, today);
  const effectiveDays = effectiveVoucherDays(voucher, today);
  return {
    voucherTerms: {
      code: voucher.code,
      percentage: voucher.percentage,
      active: voucher.active,
      validFrom: voucher.valid_from,
      validUntil: voucher.valid_until,
      maxUses: voucher.max_uses,
      reimbursementCents: voucher.reimbursement_value_cents,
      requiresVerification: voucher.requires_verification,
      ...((hasAdvancedVoucherTerms(voucher) || effectiveMonths > 0 || effectiveDays > 0) ? {
        extensionMonths: effectiveMonths,
        eligibleDurationKeys: voucher.eligible_duration_keys,
        eligibleMembershipTypes: voucher.eligible_membership_types,
        eligibleApplicationKinds: voucher.eligible_application_kinds,
        eligibleGymIds: voucher.eligible_gym_ids,
      } : {}),
      ...(effectiveDays > 0 ? { extensionDays: effectiveDays } : {}),
      ...(voucher.fixed_prices_cents != null ? { fixedPricesCents: voucher.fixed_prices_cents } : {}),
    },
    applicationId: application.id,
    membershipType: application.membership_type,
    durationKey: application.duration_key,
    applicationKind: application.application_kind,
    gymId: application.enrollment_gym_id,
    startDate: application.start_date,
    baseExpiryDate: application.expiry_date,
    basePriceCents: application.base_price_cents,
    priceCatalogVersionId: application.price_catalog_version_id,
    accessScope: application.access_scope,
    accessGymId: application.access_gym_id,
  };
}

function filterList(value: unknown, label: string, allowed?: readonly string[]): string[] | null {
  if (value === null || value === undefined) return null;
  if (!Array.isArray(value) || value.some((item) => typeof item !== "string" || !item.trim() || (allowed && !allowed.includes(item)))) {
    throw new Error("Invalid eligible " + label + ".");
  }
  return value.length ? Array.from(new Set(value as string[])).sort() : null;
}

export function parseVoucherPromotion(body: Record<string, unknown>): VoucherPromotion {
  const months = body.extensionMonths === undefined ? 0 : Number(body.extensionMonths);
  if (!Number.isInteger(months) || months < 0 || months > 120) {
    throw new Error("Free months must be a whole number from 0 to 120.");
  }
  const days = Number(body.extensionDays ?? 0);
  if (!Number.isInteger(days) || days < 0 || days > 365) throw new Error("Free days must be a whole number from 0 to 365.");
  const durationKeys = filterList(body.eligibleDurationKeys, "durations", ["1_session", "1_week", "2_weeks", "1_month", "3_months", "6_months", "1_year"]);
  if ((months > 0 || days > 0) && durationKeys?.includes("1_session")) throw new Error("Duration vouchers cannot extend a single gym session.");
  return {
    extension_months: months,
    extension_days: days,
    eligible_duration_keys: durationKeys,
    eligible_membership_types: filterList(body.eligibleMembershipTypes, "membership categories", ["single", "student", "couples"]),
    eligible_application_kinds: filterList(body.eligibleApplicationKinds, "application kinds", ["new", "renewal"]),
    eligible_gym_ids: filterList(body.eligibleGymIds, "gyms"),
  };
}
