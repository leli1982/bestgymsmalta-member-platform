import { normalizeOnlineOrderReference } from "./onlineOnboardingCore.ts";
import { ONLINE_TYPES, ONLINE_SCOPES, onlineDurations, type OnlineType, type OnlineDuration, type OnlineScope } from "./onlineIntakeCore.ts";

export type VerifiedOrderItem = {
  membership_type: OnlineType;
  duration_key: OnlineDuration;
  access_scope: OnlineScope;
  access_gym_id: string | null;
  paid_cents: number;
};

function record(value: unknown): Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("Invalid order verification.");
  return value as Record<string, unknown>;
}

export function euroInputToCents(value: unknown): number {
  if (typeof value !== "string" || !/^\d{1,7}(?:\.\d{1,2})?$/.test(value.trim())) throw new Error("Enter a valid euro amount with up to two decimals.");
  const [whole, fraction = ""] = value.trim().split(".");
  const cents = Number(whole) * 100 + Number(fraction.padEnd(2, "0"));
  if (!Number.isSafeInteger(cents) || cents > 100000000) throw new Error("Invalid historical paid amount.");
  return cents;
}

// The original confirmation is checked by staff, not by the public applicant.
// Never convert this historical amount into a new reception payment.
export function parseOnlineVerification(raw: unknown) {
  const v = record(raw);
  if (v.originalPaidConfirmationChecked !== true) throw new Error("Confirm that the original paid order was checked.");
  if (typeof v.applicationId !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v.applicationId)) throw new Error("Invalid application.");
  if (typeof v.revision !== "number" || !Number.isSafeInteger(v.revision) || v.revision < 0) throw new Error("Reload the application.");
  const orderReference = normalizeOnlineOrderReference(v.orderReference);
  if (!Array.isArray(v.items) || v.items.length < 1 || v.items.length > 100) throw new Error("Enter all membership items in the original order.");
  const items: VerifiedOrderItem[] = v.items.map(rawItem => {
    const item = record(rawItem);
    const type = item.membership_type as OnlineType;
    const duration = item.duration_key as OnlineDuration;
    const scope = item.access_scope as OnlineScope;
    const gym = item.access_gym_id;
    const cents = item.paid_cents;
    if (!ONLINE_TYPES.includes(type) || !onlineDurations(type).includes(duration) || !ONLINE_SCOPES.includes(scope)) throw new Error("Invalid purchased membership.");
    if (scope === "network" ? gym !== null : typeof gym !== "string" || !/^[a-z0-9][a-z0-9-]{0,99}$/.test(gym)) throw new Error("Select the purchased access gym.");
    if (scope === "neptunes_only" && gym !== "bgm-neptunes") throw new Error("Neptunes-only access requires Neptunes.");
    if (typeof cents !== "number" || !Number.isSafeInteger(cents) || cents < 0 || cents > 100000000) throw new Error("Invalid historical paid amount.");
    return {membership_type:type,duration_key:duration,access_scope:scope,access_gym_id:gym as string|null,paid_cents:cents};
  });
  const total = v.membershipTotalCents;
  if (typeof total !== "number" || !Number.isSafeInteger(total) || total < 0 || total !== items.reduce((sum,item)=>sum+item.paid_cents,0)) throw new Error("Membership subtotal must match all purchased items.");
  return {applicationId:v.applicationId,revision:v.revision,orderReference,items,membershipTotalCents:total};
}
