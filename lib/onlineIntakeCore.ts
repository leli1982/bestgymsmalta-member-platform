import { normalizeOnlineOrderReference } from "./onlineOnboardingCore.ts";
import { validateRegistrationParticipant, withCouplesSharedAddress, couplesAgeEligibilityError, isUnder18On, normalizeIdentityDocument } from "./membershipRegistrationCore.ts";
import type { RegistrationParticipant } from "./membershipRegistrationTypes";

export const ONLINE_TYPES = ["single", "student", "couples"] as const;
export const ONLINE_DURATIONS = ["1_session", "1_week", "2_weeks", "1_month", "3_months", "6_months", "1_year"] as const;
export const ONLINE_SCOPES = ["network", "neptunes_only", "single_gym"] as const;
export const DECLARATION_KEYS = ["gym_rules", "privacy", "health", "guardian"] as const;
export type OnlineType = typeof ONLINE_TYPES[number];
export type OnlineDuration = typeof ONLINE_DURATIONS[number];
export type OnlineScope = typeof ONLINE_SCOPES[number];
export type DeclarationKey = typeof DECLARATION_KEYS[number];

export function onlineDurations(type: OnlineType) {
  return ONLINE_DURATIONS.filter(d => type === "couples" ? ["3_months","6_months","1_year"].includes(d) : type !== "student" || d !== "2_weeks");
}
function object(v: unknown): Record<string, unknown> {
  if (!v || typeof v !== "object" || Array.isArray(v)) throw new Error("Invalid application details.");
  return v as Record<string, unknown>;
}
function field(v: unknown, limit = 200): string {
  if (v === undefined || v === null) return "";
  if (typeof v !== "string" || v.length > limit || /[\u0000-\u001f\u007f]/.test(v)) throw new Error("Invalid application field.");
  return v.trim();
}
function member(raw: unknown): RegistrationParticipant {
  const v = object(raw);
  const a: RegistrationParticipant = {
    firstName: field(v.firstName, 100), lastName: field(v.lastName, 100), idNumber: field(v.idNumber, 60),
    dateOfBirth: field(v.dateOfBirth, 10), addressLine1: field(v.addressLine1), addressLine2: field(v.addressLine2),
    town: field(v.town,100), postcode: field(v.postcode,30), phone: field(v.phone,40),
    email: field(v.email,254), nextOfKin: field(v.nextOfKin),
  };
  if (v.guardian) {
    const g = object(v.guardian);
    a.guardian = { fullName:field(g.fullName),idNumber:field(g.idNumber,60),relationship:field(g.relationship,80),
      mobile:field(g.mobile,40),email:field(g.email,254),address:field(g.address) };
  }
  return a;
}
const isEmail = (s: string) => /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(s);
export function parseOnlineIntake(raw: unknown, today: string) {
  const v = object(raw);
  const orderReference = normalizeOnlineOrderReference(v.orderReference);
  const enrollmentGymId = field(v.enrollmentGymId,100);
  if (!/^[a-z0-9][a-z0-9-]{0,99}$/.test(enrollmentGymId)) throw new Error("Select an enrollment gym.");
  const membershipType = v.membershipType as OnlineType;
  const durationKey = v.durationKey as OnlineDuration;
  const accessScope = v.accessScope as OnlineScope;
  if (!ONLINE_TYPES.includes(membershipType) || !onlineDurations(membershipType).includes(durationKey) || !ONLINE_SCOPES.includes(accessScope)) throw new Error("Invalid purchased membership.");
  const count = membershipType === "couples" ? 2 : 1;
  if (!Array.isArray(v.participants) || v.participants.length !== count) throw new Error("Incorrect number of applicants.");
  if (v.documentReadinessAcknowledged !== true || v.newMembershipAcknowledged !== true) throw new Error("Confirm the new membership and document requirements.");
  const participants = withCouplesSharedAddress(membershipType,v.participants.map(member));
  const ids = new Set<string>();
  let minor = false;
  for (const a of participants) {
    const errors = validateRegistrationParticipant(a,today);
    if (errors.length) throw new Error(errors[0]);
    const ageError = couplesAgeEligibilityError(membershipType,a.dateOfBirth,today);
    if (ageError) throw new Error(ageError);
    const id = normalizeIdentityDocument(a.idNumber);
    if (ids.has(id)) throw new Error("Each applicant must have a different identity document.");
    ids.add(id);
    if (!isEmail(a.email)) throw new Error("Enter a valid email address.");
    if (isUnder18On(a.dateOfBirth,today)) {
      minor = true;
      if (!a.guardian || !isEmail(a.guardian.email) || !normalizeIdentityDocument(a.guardian.idNumber)) throw new Error("Complete the guardian details.");
    } else delete a.guardian;
  }
  if (!Array.isArray(v.acceptances) || v.acceptances.length !== count) throw new Error("Each applicant must accept the declarations.");
  for (const acceptance of v.acceptances) {
    const a=object(acceptance);
    if (a.gym_rules!==true || a.privacy!==true || a.health!==true) throw new Error("Each applicant must accept all required declarations.");
  }
  if (minor && v.guardianAcknowledged!==true) throw new Error("Guardian attendance and consent are required.");
  const versions=object(v.declarationVersions);
  const declarationVersions: Record<string,string> = {};
  for (const key of DECLARATION_KEYS) {
    if (key==="guardian" && !minor) continue;
    const id=field(versions[key],36);
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)) throw new Error("Reload the current membership declarations.");
    declarationVersions[key]=id;
  }
  // Whitelist only customer-supplied application fields. No financial or activation fields.
  return { orderReference,enrollmentGymId,membershipType,durationKey,accessScope,
    accessGymId:accessScope==="network"?null:enrollmentGymId,participants,declarationVersions,minor };
}
