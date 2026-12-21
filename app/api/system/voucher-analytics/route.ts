import { NextRequest, NextResponse } from "next/server";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { requireSuperAdmin } from "@/lib/systemAuth";
import { isValidCalendarDate, maltaDayUtcRange, todayMaltaDate } from "@/lib/maltaDate";
import {
  summariseVoucherAttendance,
  voucherAttendanceStatus,
  type VoucherAttendanceCheckin,
  type VoucherEligibilityPeriod,
} from "@/lib/voucherAttendanceCore";

import {
  cancellationInPeriod,
  isCurrentVoucherMember,
  isCurrentVoucherMembership,
  legacyVoucherEligibility,
  LEGACY_ATTENDANCE_COVERAGE_START,
  voucherRowsForIds,
} from "@/lib/voucherReportCore";

export const dynamic = "force-dynamic";
export const runtime = "nodejs";
export const maxDuration = 60;

const PAGE = 1000;
const MAX_ROWS = 150000;


type VoucherRow = {
  id: string;
  code: string;
  percentage: number;
  active: boolean;
  valid_from: string | null;
  valid_until: string | null;
  max_uses: number | null;
  successful_uses: number;
  created_at: string;
  updated_at: string;
};

type ApplicationRow = {
  id: string;
  enrollment_gym_id: string | null;
  activated_at: string | null;
  discount_code_snapshot: string | null;
  discount_percentage_snapshot: number | null;
  status: string | null;
};

type MembershipRow = {
  id: string;
  application_id: string;
  start_date: string;
  expiry_date: string;
  enrollment_gym_id: string | null;
  status: string | null;
  cancellation_effective_date: string | null;
};

type MembershipMemberRow = {
  membership_id: string;
  member_id: string;
};

type MemberRow = {
  id: string;
  member_number: string | null;
  first_name: string | null;
  last_name: string | null;
  full_name: string | null;
  id_number: string | null;
  status: string | null;
  membership_expiry: string | null;
  cancellation_effective_date: string | null;
  cancellation_reason: string | null;
  archived_at: string | null;
  enrollment_date: string | null;
  enrollment_gym_id: string | null;
  postcode: string | null;
};

const MEMBER_COLUMNS = "id,member_number,first_name,last_name,full_name,id_number,status,membership_expiry,cancellation_effective_date,cancellation_reason,archived_at,enrollment_date,enrollment_gym_id,postcode";

type CheckinRow = {
  id: string;
  member_id: string;
  gym_id: string;
  checkin_at: string;
  source: string | null;
};

type LegacyCorrectionRow = {
  id: string;
  member_id: string;
  voucher_code: string;
  voucher_percentage: number;
  membership_expiry_snapshot: string | null;
  member_enrollment_date_snapshot: string | null;
  enrollment_gym_id_snapshot: string | null;
};

function normaliseCode(value: unknown) {
  return String(value || "").trim().toUpperCase();
}

function maltaDateFromInstant(value: string): string {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Europe/Malta",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(new Date(value));
  const map = new Map(parts.map((part) => [part.type, part.value]));
  return `${map.get("year")}-${map.get("month")}-${map.get("day")}`;
}

function previousCalendarDate(value: string) {
  const date = new Date(`${value}T12:00:00Z`);
  date.setUTCDate(date.getUTCDate() - 1);
  return date.toISOString().slice(0, 10);
}

function splitName(fullName: string | null) {
  const parts = String(fullName || "").trim().split(/\s+/).filter(Boolean);
  if (parts.length <= 1) return { firstName: parts[0] || "", lastName: "" };
  return { firstName: parts[0], lastName: parts.slice(1).join(" ") };
}

async function allRows<T>(
  builder: (from: number, to: number) => PromiseLike<{ data: unknown; error: any }>
): Promise<T[]> {
  const rows: T[] = [];
  for (let from = 0; ; from += PAGE) {
    const result = await builder(from, from + PAGE - 1);
    if (result.error) throw result.error;
    const batch = (result.data || []) as T[];
    rows.push(...batch);
    if (rows.length > MAX_ROWS) {
      throw new Error("Voucher report is too large. Choose a shorter date range.");
    }
    if (batch.length < PAGE) break;
  }
  return rows;
}

function effectiveStatus(voucher: VoucherRow, today: string) {
  if (!voucher.active) return { status: "inactive" as const, reason: "Disabled" };
  if (voucher.valid_from && voucher.valid_from > today) {
    return { status: "inactive" as const, reason: "Not started" };
  }
  if (voucher.valid_until && voucher.valid_until < today) {
    return { status: "inactive" as const, reason: "Expired" };
  }
  if (voucher.max_uses !== null && Number(voucher.successful_uses || 0) >= voucher.max_uses) {
    return { status: "inactive" as const, reason: "Usage limit reached" };
  }
  return { status: "active" as const, reason: "Available" };
}

function eligibilityForMembership(membership: MembershipRow): VoucherEligibilityPeriod | null {
  let endDate = membership.expiry_date;
  if (membership.cancellation_effective_date) {
    const lastActiveDate = previousCalendarDate(membership.cancellation_effective_date);
    if (lastActiveDate < endDate) endDate = lastActiveDate;
  }
  if (membership.start_date > endDate) return null;
  return { startDate: membership.start_date, endDate };
}

export async function GET(request: NextRequest) {
  try {
    const auth = await requireSuperAdmin(request);
    if (auth.error || !auth.context) return auth.error;

    const today = todayMaltaDate();
    const year = today.slice(0, 4);
    const from = request.nextUrl.searchParams.get("from") || `${year}-01-01`;
    const to = request.nextUrl.searchParams.get("to") || today;
    const requestedVoucher = normaliseCode(request.nextUrl.searchParams.get("voucher"));

    if (!isValidCalendarDate(from) || !isValidCalendarDate(to) || from > to) {
      return NextResponse.json(
        { error: "Choose a valid voucher report date range." },
        { status: 400 }
      );
    }

    const db = getSupabaseAdmin();
    const [voucherRows, gymRows] = await Promise.all([
      allRows<VoucherRow>((a, b) =>
        db.from("bgm_discount_codes")
          .select("id,code,percentage,active,valid_from,valid_until,max_uses,successful_uses,created_at,updated_at")
          .order("code").range(a, b)
      ),
      allRows<{ id: string; name: string }>((a, b) =>
        db.from("bgm_gyms").select("id,name").order("name").range(a, b)
      ),
    ]);

    const start = maltaDayUtcRange(from).start;
    const reportTo = to < today ? to : today;
    const end = maltaDayUtcRange(reportTo).end;
    const gymNames = Object.fromEntries(gymRows.map((gym) => [gym.id, gym.name || gym.id]));

    const applicationRows = await allRows<ApplicationRow>((a, b) => {
      let query = db.from("bgm_membership_applications")
        .select("id,enrollment_gym_id,activated_at,discount_code_snapshot,discount_percentage_snapshot,status")
        .or("status.eq.activated,activated_at.not.is.null")
        .not("discount_code_snapshot", "is", null)
        .order("activated_at", { ascending: false }).order("id")
        .range(a, b);
      if (requestedVoucher) query = query.eq("discount_code_snapshot", requestedVoucher);
      return query;
    });
    const applications = applicationRows.filter((row) => Boolean(normaliseCode(row.discount_code_snapshot)));
    const applicationById = new Map(applications.map((row) => [row.id, row]));

    // Current membership status is evaluated as of today (Malta time), not
    // the historical report end. Cancelled membership records are kept only
    // for the separate cancellation report, never a fallback attendee.
    const allMemberships = await allRows<MembershipRow>((a, b) =>
      db.from("bgm_memberships")
        .select("id,application_id,start_date,expiry_date,enrollment_gym_id,status,cancellation_effective_date")
        .order("id").range(a, b)
    );
    const voucherMemberships = allMemberships.filter((m) =>
      applicationById.has(m.application_id) &&
      (isCurrentVoucherMembership(m, today) || cancellationInPeriod(m.cancellation_effective_date, from, to, today))
    );

    const [membershipMembers, taggedLegacy, legacyRows, cancelledCurrentMembers] = await Promise.all([
      voucherRowsForIds<MembershipMemberRow>(voucherMemberships.map((row) => row.id), (ids, a, b) =>
        db.from("bgm_membership_members").select("membership_id,member_id")
          .in("membership_id", ids).order("membership_id").order("member_id").range(a, b)
      ),
      !requestedVoucher || requestedVoucher === "BET365"
        ? allRows<MemberRow>((a, b) => db.from("bgm_members").select(MEMBER_COLUMNS)
          .ilike("postcode", "BET365").order("id").range(a, b))
        : Promise.resolve([] as MemberRow[]),
      allRows<LegacyCorrectionRow>((a, b) => {
        let q = db.from("bgm_legacy_member_voucher_corrections")
          .select("id,member_id,voucher_code,voucher_percentage,membership_expiry_snapshot,member_enrollment_date_snapshot,enrollment_gym_id_snapshot")
          .order("id").range(a, b);
        if (requestedVoucher) q = q.eq("voucher_code", requestedVoucher);
        return q;
      }),
      allRows<MemberRow>((a, b) => db.from("bgm_members").select(MEMBER_COLUMNS)
        .gte("cancellation_effective_date", from).lte("cancellation_effective_date", reportTo)
        .order("id").range(a, b)),
    ]);
    const realMembers = await voucherRowsForIds<MemberRow>(
      [...membershipMembers.map((row) => row.member_id), ...legacyRows.map((row) => row.member_id)],
      (ids, a, b) => db.from("bgm_members").select(MEMBER_COLUMNS).in("id", ids).order("id").range(a,b)
    );
    const memberById = new Map([...taggedLegacy, ...realMembers, ...cancelledCurrentMembers].map((row) => [row.id, row]));

    // A legacy tag/correction is not authority for an already activated
    // normalized membership. Do not double count or revive an old voucher.
    const legacyCandidateIds = [...taggedLegacy.map((row) => row.id), ...legacyRows.map((row) => row.member_id)];
    const legacyLinks = await voucherRowsForIds<MembershipMemberRow>(legacyCandidateIds, (ids, a, b) =>
      db.from("bgm_membership_members").select("membership_id,member_id")
        .in("member_id", ids).order("membership_id").order("member_id").range(a,b)
    );
    const allMembershipById = new Map(allMemberships.map((row) => [row.id, row]));
    const supersededLegacyMembers = new Set(legacyLinks.filter((link) => {
      const membership = allMembershipById.get(link.membership_id);
      return membership && membership.start_date <= today;
    }).map((link) => link.member_id));

    const memberIds = Array.from(memberById.values()).filter((row) => isCurrentVoucherMember(row, today)).map((row) => row.id);
    // The old single request produced a ~30 KB URL rejected by the gateway.
    // Batch the IDs AND paginate every batch to retain every check-in.
    const checkins = from <= reportTo ? await voucherRowsForIds<CheckinRow>(memberIds, (ids, a, b) =>
      db.from("bgm_member_checkins").select("id,member_id,gym_id,checkin_at,source")
        .in("member_id", ids).in("source", ["qr", "nfc", "barcode"])
        .gte("checkin_at", start).lt("checkin_at", end)
        .order("checkin_at").order("id").range(a,b)
    ) : [];

    const linksByMembership = new Map<string, MembershipMemberRow[]>();
    for (const link of membershipMembers) {
      const list = linksByMembership.get(link.membership_id) || [];
      list.push(link);
      linksByMembership.set(link.membership_id, list);
    }
    const checkinsByMember = new Map<string, CheckinRow[]>();
    for (const checkin of checkins) {
      const list = checkinsByMember.get(checkin.member_id) || [];
      list.push(checkin);
      checkinsByMember.set(checkin.member_id, list);
    }

    type AttendanceAccumulator = {
      member: MemberRow;
      application: ApplicationRow;
      enrollmentGymId: string | null;
      enrollmentDate: string | null;
      legacy?: boolean;
      eligibility: VoucherEligibilityPeriod[];
    };
    const attendanceByVoucherMember = new Map<string, AttendanceAccumulator>();

    for (const membership of voucherMemberships) {
      const application = applicationById.get(membership.application_id);
      if (!application || application.status !== "activated" || !isCurrentVoucherMembership(membership, today)) continue;
      const voucherCode = normaliseCode(application.discount_code_snapshot);
      const eligibility = eligibilityForMembership(membership);
      if (!voucherCode || !eligibility) continue;

      for (const link of linksByMembership.get(membership.id) || []) {
        const member = memberById.get(link.member_id);
        if (!member || !isCurrentVoucherMember(member, today)) continue;
        const key = `${voucherCode}:${member.id}`;
        const existing = attendanceByVoucherMember.get(key);
        if (existing) {
          existing.eligibility.push(eligibility);
        } else {
          attendanceByVoucherMember.set(key, {
            member,
            application,
            enrollmentGymId: membership.enrollment_gym_id || application.enrollment_gym_id || null,
            enrollmentDate: application.activated_at ? maltaDateFromInstant(application.activated_at) : membership.start_date,
            eligibility: [eligibility],
          });
        }
      }
    }

    // Corporate BET365 legacy imports use an exact marker in postcode, not
    // the newer voucher application tables. Enrollment dates were not imported;
    // classify only from recorded group-wide attendance coverage.
    const addLegacy = (member: MemberRow, code: string, percentage: number | null, id: string, enrollmentDate: string | null, gymId: string | null) => {
      if (!isCurrentVoucherMember(member, today) || supersededLegacyMembers.has(member.id) || !member.membership_expiry) return;
      const eligibility = legacyVoucherEligibility(enrollmentDate, member.membership_expiry, from, reportTo);
      const key = code + ":" + member.id;
      if (!eligibility || attendanceByVoucherMember.has(key)) return;
      attendanceByVoucherMember.set(key, {
        member,
        application: { id, enrollment_gym_id: gymId, activated_at: null, discount_code_snapshot: code,
          discount_percentage_snapshot: percentage, status: "activated" },
        enrollmentGymId: gymId,
        enrollmentDate,
        legacy: true,
        eligibility: [eligibility],
      });
    };
    for (const row of legacyRows) {
      const member = memberById.get(row.member_id);
      if (member && row.membership_expiry_snapshot && row.membership_expiry_snapshot === member.membership_expiry) {
        addLegacy(member, normaliseCode(row.voucher_code), row.voucher_percentage, "legacy:" + row.id,
          row.member_enrollment_date_snapshot || member.enrollment_date, row.enrollment_gym_id_snapshot || member.enrollment_gym_id);
      }
    }
    const bet365Percentage = voucherRows.find((row) => normaliseCode(row.code) === "BET365")?.percentage ?? null;
    for (const member of taggedLegacy) {
      addLegacy(member, "BET365", bet365Percentage, "legacy-member:" + member.id, member.enrollment_date, member.enrollment_gym_id);
    }

    const normalizedMembers = (from <= reportTo ? Array.from(attendanceByVoucherMember.values()) : []).map((entry) => {
      const application = entry.application;
      const voucherCode = normaliseCode(application.discount_code_snapshot);
      const fallbackName = splitName(entry.member.full_name);
      const memberCheckins: VoucherAttendanceCheckin[] = (checkinsByMember.get(entry.member.id) || []).map((row) => ({
        id: row.id,
        memberId: row.member_id,
        gymId: row.gym_id,
        gymName: gymNames[row.gym_id] || row.gym_id,
        checkinAt: row.checkin_at,
      }));
      const attendance = summariseVoucherAttendance({
        reportFrom: from,
        reportTo,
        eligibility: entry.eligibility,
        checkins: memberCheckins,
      });
      const attendanceStatus = voucherAttendanceStatus(attendance);
      return {
        applicationId: application.id,
        memberId: entry.member.id,
        memberNumber: String(entry.member.member_number || "").trim(),
        voucherCode,
        voucherPercentage: application.discount_percentage_snapshot === null
          ? null
          : Number(application.discount_percentage_snapshot),
        firstName: String(entry.member.first_name || fallbackName.firstName).trim(),
        lastName: String(entry.member.last_name || fallbackName.lastName).trim(),
        idNumber: String(entry.member.id_number || "").trim(),
        enrollmentDate: entry.enrollmentDate,
        enrollmentGymId: entry.enrollmentGymId,
        enrollmentGymName: entry.enrollmentGymId
          ? (gymNames[entry.enrollmentGymId] || entry.enrollmentGymId)
          : "Unknown gym",
        membershipStart: entry.legacy ? entry.enrollmentDate : entry.eligibility.map((period) => period.startDate).sort()[0] || null,
        membershipExpiry: entry.eligibility.map((period) => period.endDate).sort().at(-1) || null,
        ...attendance,
        attendanceStatus,
        attendanceNote: entry.legacy ? "Legacy member: attendance based on recorded live check-ins from 23/11/2026; earlier coverage and exact enrollment date may be unavailable." : undefined,
      };
    }).filter((member) => member.eligibleDays > 0);

    const members = normalizedMembers;
    const cancellations = new Map<string, {
      memberId: string; memberNumber: string; firstName: string; lastName: string; voucherCode: string | null;
      enrollmentGymName: string; cancellationDate: string; reason: string | null; attribution: string;
    }>();
    const addCancellation = (member: MemberRow, date: string | null, code: string | null, attribution: string, gymId?: string | null) => {
      if (!date || !cancellationInPeriod(date, from, to, today)) return;
      if (requestedVoucher && code !== requestedVoucher) return;
      const fallbackName = splitName(member.full_name);
      const key = [member.id, date, code || ""].join(":");
      const gym = gymId || member.enrollment_gym_id;
      cancellations.set(key, {
        memberId: member.id, memberNumber: member.member_number || "",
        firstName: member.first_name || fallbackName.firstName, lastName: member.last_name || fallbackName.lastName,
        voucherCode: code, cancellationDate: date, reason: member.cancellation_reason,
        enrollmentGymName: gym ? gymNames[gym] || gym : "Unknown gym", attribution,
      });
    };
    for (const membership of voucherMemberships) {
      const application = applicationById.get(membership.application_id);
      if (!application) continue;
      for (const link of linksByMembership.get(membership.id) || []) {
        const member = memberById.get(link.member_id);
        if (!member) continue;
        const memberDate = member.cancellation_effective_date;
        const date = membership.cancellation_effective_date || (memberDate && memberDate >= membership.start_date && memberDate <= membership.expiry_date ? memberDate : null);
        addCancellation(member, date, normaliseCode(application.discount_code_snapshot), "Voucher application", membership.enrollment_gym_id);
      }
    }
    for (const member of cancelledCurrentMembers) {
      const date = member.cancellation_effective_date;
      if (!date) continue;
      if (Array.from(cancellations.values()).some((row) => row.memberId === member.id && row.cancellationDate === date)) continue;
      const correction = legacyRows.find((row) => row.member_id === member.id && row.membership_expiry_snapshot === member.membership_expiry);
      const explicitCode = normaliseCode(member.postcode) === "BET365" ? "BET365" : null;
      // The manager confirmed these two specific legacy cancellation records
      // belong to BET365 on 21/12/2026. Preserve their original member data.
      const ownerConfirmed = date === "2026-12-21" && ["BGM25890", "BGM27528"].includes(member.member_number || "");
      const code = correction ? normaliseCode(correction.voucher_code) : explicitCode || (ownerConfirmed ? "BET365" : null);
      addCancellation(member, date, code, correction ? "Legacy voucher correction" : explicitCode ? "Legacy BET365 marker" : ownerConfirmed ? "Manager-confirmed cancellation" : "Voucher not recorded");
    }
    const cancelledMembers = Array.from(cancellations.values()).sort((a,b) => b.cancellationDate.localeCompare(a.cancellationDate) || a.lastName.localeCompare(b.lastName));
    const memberCountByVoucher = new Map<string, number>();
    for (const member of members) {
      memberCountByVoucher.set(member.voucherCode, (memberCountByVoucher.get(member.voucherCode) || 0) + 1);
    }

    const configuredByCode = new Map(voucherRows.map((voucher) => [normaliseCode(voucher.code), voucher]));
    const historicalPercentageByCode = new Map<string, number | null>();
    for (const application of applications) {
      const code = normaliseCode(application.discount_code_snapshot);
      if (!code || historicalPercentageByCode.has(code)) continue;
      historicalPercentageByCode.set(
        code,
        application.discount_percentage_snapshot === null ? null : Number(application.discount_percentage_snapshot)
      );
    }
    for (const correction of legacyRows) {
      const code = normaliseCode(correction.voucher_code);
      if (!code || historicalPercentageByCode.has(code)) continue;
      historicalPercentageByCode.set(code, Number(correction.voucher_percentage));
    }

    const allCodes = new Set([
      ...Array.from(configuredByCode.keys()),
      ...Array.from(historicalPercentageByCode.keys()),
    ]);
    let vouchers = Array.from(allCodes).map((code) => {
      const configured = configuredByCode.get(code);
      if (!configured) {
        return {
          id: null,
          code,
          percentage: historicalPercentageByCode.get(code) ?? null,
          status: "inactive" as const,
          statusReason: "Removed from settings",
          configuredActive: false,
          validFrom: null,
          validUntil: null,
          maxUses: null,
          successfulUses: 0,
          membersInRange: memberCountByVoucher.get(code) || 0,
        };
      }
      const effective = effectiveStatus(configured, today);
      return {
        id: configured.id,
        code,
        percentage: configured.percentage,
        status: effective.status,
        statusReason: effective.reason,
        configuredActive: configured.active,
        validFrom: configured.valid_from,
        validUntil: configured.valid_until,
        maxUses: configured.max_uses,
        successfulUses: Number(configured.successful_uses || 0),
        membersInRange: memberCountByVoucher.get(code) || 0,
      };
    });
    if (requestedVoucher) vouchers = vouchers.filter((voucher) => voucher.code === requestedVoucher);

    vouchers.sort((a, b) => a.code.localeCompare(b.code));
    members.sort((a, b) =>
      a.voucherCode.localeCompare(b.voucherCode) ||
      String(b.enrollmentDate || "").localeCompare(String(a.enrollmentDate || "")) ||
      a.lastName.localeCompare(b.lastName) ||
      a.firstName.localeCompare(b.firstName)
    );

    const attendanceEligible = normalizedMembers.filter((member) => member.eligibleDays > 0);
    const noShows = attendanceEligible.filter((member) => member.attendanceStatus === "no-show");

    return NextResponse.json({
      from,
      to,
      generatedAt: new Date().toISOString(),
      vouchers,
      members,
      cancelledMembers,
      legacyCoverageStart: LEGACY_ATTENDANCE_COVERAGE_START,
      summary: {
        totalVouchers: vouchers.length,
        activeVouchers: vouchers.filter((voucher) => voucher.status === "active").length,
        inactiveVouchers: vouchers.filter((voucher) => voucher.status === "inactive").length,
        membersInRange: members.length,
        cancelledInPeriod: cancelledMembers.length,
        attendanceEligibleMembers: attendanceEligible.length,
        noShowMembers: noShows.length,
        noShowPercentage: attendanceEligible.length
          ? Math.round((noShows.length / attendanceEligible.length) * 1_000) / 10
          : 0,
      },
    });
  } catch (error) {
    console.error("Voucher analytics query failed", error);
    return NextResponse.json(
      { error: "Could not load voucher analytics." },
      { status: 500 }
    );
  }
}
