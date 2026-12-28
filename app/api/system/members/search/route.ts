import { NextRequest, NextResponse } from "next/server";
import { staffBanMatch, type MemberBanMatch } from "@/lib/memberBanTypes";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { requireSystemPermission } from "@/lib/systemAuth";
import { todayMaltaDate } from "@/lib/maltaDate";
import {
  normalizeMembershipNumber,
  parseMembershipNumber,
} from "@/lib/memberNumberCore";
import {
  classifyStaffMember,
  matchesStaffMemberFilter,
  type StaffMemberFilter,
} from "@/lib/staffDashboardCore";

export const dynamic = "force-dynamic";

const MEMBER_SEARCH_FIELDS =
  "id, member_number, first_name, last_name, full_name, status, membership_expiry, cancellation_effective_date, mobile, phone, email, id_number, address_line_1, address_line_2, town, postcode, date_of_birth, next_of_kin, enrollment_gym_id, access_scope, access_gym_id, pending_access_scope, pending_access_gym_id, pending_access_effective_date, legacy_pk_customer, legacy_gym, official_photo_path";
const VALID_FILTERS = new Set<StaffMemberFilter>(["all", "active", "expired"]);

function escapeLikePattern(value: string) {
  return value.replace(/\\/g, "\\\\").replace(/%/g, "\\%").replace(/_/g, "\\_");
}

function positiveInteger(value: string | null, fallback: number) {
  const parsed = Number.parseInt(String(value || ""), 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : fallback;
}

function effectiveAccess(member: any, today: string) {
  const pendingIsEffective = Boolean(
    member.pending_access_scope &&
      member.pending_access_effective_date &&
      member.pending_access_effective_date <= today,
  );
  const accessScope = pendingIsEffective ? member.pending_access_scope : member.access_scope;
  const accessGymId = pendingIsEffective ? member.pending_access_gym_id : member.access_gym_id;
  return {
    accessScope: accessScope === "single_gym" || accessScope === "neptunes_only" ? "single_gym" : "network",
    accessGymId: accessScope === "single_gym" || accessScope === "neptunes_only"
      ? accessGymId || (accessScope === "neptunes_only" ? "bgm-neptunes" : null)
      : null,
  };
}

async function loadCurrentPhysicalCards(supabase: any, members: any[]) {
  const memberIds = Array.from(
    new Set(members.map((member) => member.id).filter((id): id is string => Boolean(id)))
  );
  const cards = new Map<string, string>();
  if (!memberIds.length) return cards;

  const result = await supabase
    .from("bgm_member_card_credentials")
    .select("member_id,barcode_value,updated_at")
    .in("member_id", memberIds)
    .eq("status", "active")
    .order("updated_at", { ascending: false });

  if (result.error) {
    console.error(result.error);
    return cards;
  }

  for (const credential of result.data || []) {
    if (credential.member_id && credential.barcode_value && !cards.has(credential.member_id)) {
      cards.set(credential.member_id, credential.barcode_value);
    }
  }
  return cards;
}

async function toCandidates(
  supabase: any,
  members: any[],
  canViewOfficialPhoto: boolean,
  today: string,
  gymNames: Map<string, string>
) {
  const currentPhysicalCards = await loadCurrentPhysicalCards(supabase, members);
  return members.map((member) =>
    toCandidate(member, canViewOfficialPhoto, today, gymNames, currentPhysicalCards)
  );
}

function toCandidate(
  member: any,
  canViewOfficialPhoto: boolean,
  today: string,
  gymNames: Map<string, string>,
  currentPhysicalCards: Map<string, string>
) {
  const classification = classifyStaffMember({
    status: member.status,
    membershipExpiry: member.membership_expiry,
    cancellationEffectiveDate: member.cancellation_effective_date,
    today,
  });
  const hasOfficialPhoto = Boolean(member.official_photo_path);
  const effective = effectiveAccess(member, today);

  return {
    id: member.id,
    memberNumber: member.member_number || "",
    firstName: member.first_name || "",
    lastName: member.last_name || "",
    fullName: member.full_name || "",
    status: member.cancellation_effective_date && member.cancellation_effective_date <= today
      ? "inactive" : member.status || "inactive",
    classification,
    membershipExpiry: member.membership_expiry || "",
    cancellationEffectiveDate: member.cancellation_effective_date || null,
    mobile: member.mobile || member.phone || "",
    phone: member.phone || member.mobile || "",
    email: member.email || "",
    idNumber: member.id_number || "",
    addressLine1: member.address_line_1 || "",
    addressLine2: member.address_line_2 || "",
    town: member.town || "",
    postcode: member.postcode || "",
    dateOfBirth: member.date_of_birth || "",
    nextOfKin: member.next_of_kin || "",
    enrollmentGymId: member.enrollment_gym_id || null,
    enrollmentGymName: member.enrollment_gym_id
      ? gymNames.get(member.enrollment_gym_id) || ""
      : "",
    accessScope: effective.accessScope,
    accessGymId: effective.accessGymId,
    accessGymName: effective.accessGymId ? gymNames.get(effective.accessGymId) || "" : "",
    currentPhysicalCard: currentPhysicalCards.get(member.id) || "",
    legacyPkCustomer: member.legacy_pk_customer || "",
    legacyGym: member.legacy_gym || "",
    officialPhotoPath: canViewOfficialPhoto
      ? member.official_photo_path || null
      : null,
    photoUrl:
      canViewOfficialPhoto && hasOfficialPhoto
        ? `/api/system/members/photo/${encodeURIComponent(member.id)}`
        : null,
  };
}

function sortMembersByName(left: any, right: any) {
  return String(left.full_name || "").localeCompare(String(right.full_name || ""), "en", {
    sensitivity: "base",
  });
}

export async function GET(request: NextRequest) {
  const auth = await requireSystemPermission(request, "members.view");
  if (auth.error || !auth.context) return auth.error;

  const query = String(request.nextUrl.searchParams.get("q") || "").trim();
  const requestedStatus = String(
    request.nextUrl.searchParams.get("status") || "all"
  ).toLowerCase() as StaffMemberFilter;
  const page = positiveInteger(request.nextUrl.searchParams.get("page"), 1);
  const limit = Math.min(
    positiveInteger(request.nextUrl.searchParams.get("limit"), 30),
    50
  );

  if (!VALID_FILTERS.has(requestedStatus)) {
    return NextResponse.json(
      { error: "Status filter must be all, active or expired." },
      { status: 400 }
    );
  }

  const supabase = getSupabaseAdmin();
  const gymsResult = await supabase
    .from("bgm_gyms")
    .select("id, name");
  if (gymsResult.error) {
    console.error(gymsResult.error);
    return NextResponse.json(
      { error: "Could not load gym names." },
      { status: 500 }
    );
  }
  const gymNames = new Map(
    (gymsResult.data || []).map((gym) => [gym.id as string, gym.name as string])
  );
  const today = todayMaltaDate();
  const canViewOfficialPhoto =
    auth.context.isSuperAdmin ||
    auth.context.permissions.includes("members.photos.view");

  if (!query) {
    const offset = (page - 1) * limit;

    let browseQuery = supabase
      .from("bgm_members")
      .select(MEMBER_SEARCH_FIELDS, { count: "exact" })
      .neq("status", "archived")
      .order("full_name", { ascending: true });

    if (requestedStatus === "active") {
      browseQuery = browseQuery
        .eq("status", "active")
        .gte("membership_expiry", today)
        .or(
          `cancellation_effective_date.is.null,cancellation_effective_date.gt.${today}`
        );
    }

    if (requestedStatus === "expired") {
      browseQuery = browseQuery.or(
        `status.neq.active,membership_expiry.lt.${today},membership_expiry.is.null,cancellation_effective_date.lte.${today}`
      );
    }

    const browseResult = await browseQuery.range(offset, offset + limit - 1);
    if (browseResult.error) {
      console.error(browseResult.error);
      return NextResponse.json(
        { error: "Could not browse members." },
        { status: 500 }
      );
    }

    const candidates = await toCandidates(
      supabase,
      browseResult.data || [],
      canViewOfficialPhoto,
      today,
      gymNames
    );
    const total = browseResult.count || 0;

    return NextResponse.json({
      candidates,
      exactMembershipNumber: false,
      page,
      limit,
      total,
      filter: requestedStatus,
      hasMore: offset + candidates.length < total,
    });
  }

  const normalizedMemberNumber = normalizeMembershipNumber(query);
  const exactMemberNumber =
    parseMembershipNumber(normalizedMemberNumber) !== null
      ? normalizedMemberNumber
      : query;
  if(parseMembershipNumber(normalizedMemberNumber)!==null) {
    const match=await supabase.rpc("bgm_member_ban_lookup",{p_number:exactMemberNumber});
    if(match.error) return NextResponse.json({error:"Could not verify member eligibility. Please retry."},{status:503});
    if(match.data) return NextResponse.json({candidates:[],banMatch:staffBanMatch(match.data as MemberBanMatch,canViewOfficialPhoto),
      exactMembershipNumber:true,page:1,limit,total:0,filter:requestedStatus,hasMore:false},
      {headers:{"Cache-Control":"private, no-store, max-age=0"}});
  }
  const exactResult = await supabase
    .from("bgm_members")
    .select(MEMBER_SEARCH_FIELDS)
    .eq("member_number", exactMemberNumber)
    .neq("status", "archived")
    .limit(1);

  if (exactResult.error) {
    console.error(exactResult.error);
    return NextResponse.json(
      { error: "Could not search members." },
      { status: 500 }
    );
  }

  if ((exactResult.data || []).length > 0) {
    const candidates = (await toCandidates(
      supabase,
      exactResult.data || [],
      canViewOfficialPhoto,
      today,
      gymNames
    )).filter((candidate) =>
      matchesStaffMemberFilter(candidate.classification, requestedStatus)
    );

    return NextResponse.json({
      candidates,
      exactMembershipNumber: true,
      page: 1,
      limit,
      total: candidates.length,
      filter: requestedStatus,
      hasMore: false,
    });
  }

  const activeCardResult = await supabase
    .from("bgm_member_card_credentials")
    .select("member_id")
    .ilike("barcode_value", escapeLikePattern(query))
    .eq("status", "active");
  if (activeCardResult.error) {
    console.error(activeCardResult.error);
    return NextResponse.json({ error: "Could not search member cards." }, { status: 500 });
  }
  const cardMemberIds = Array.from(new Set(
    (activeCardResult.data || []).map((card) => card.member_id).filter((id): id is string => Boolean(id))
  ));
  if (cardMemberIds.length) {
    const cardMembersResult = await supabase
      .from("bgm_members")
      .select(MEMBER_SEARCH_FIELDS)
      .in("id", cardMemberIds)
      .neq("status", "archived");
    if (cardMembersResult.error) {
      console.error(cardMembersResult.error);
      return NextResponse.json({ error: "Could not find the member assigned to this card." }, { status: 500 });
    }
    const candidates = (await toCandidates(
      supabase,
      cardMembersResult.data || [],
      canViewOfficialPhoto,
      today,
      gymNames
    )).filter((candidate) => matchesStaffMemberFilter(candidate.classification, requestedStatus));
    return NextResponse.json({
      candidates,
      exactMembershipNumber: false,
      exactCardNumber: true,
      page: 1,
      limit,
      total: candidates.length,
      filter: requestedStatus,
      hasMore: false,
    });
  }

  const pattern = `%${escapeLikePattern(query)}%`;
  const searchPoolLimit = Math.min(200, Math.max(50, page * limit * 2));

  const nameTerms = Array.from(new Set(query.toLowerCase().split(/\s+/).filter(Boolean))).sort();
  let nameQuery = supabase.from("bgm_members").select(MEMBER_SEARCH_FIELDS).neq("status", "archived");
  for (const term of nameTerms) {
    nameQuery = nameQuery.ilike("full_name", `%${escapeLikePattern(term)}%`);
  }

  const [
    memberNumberResult,
    nameResult,
    idNumberResult,
    mobileResult,
    phoneResult,
    emailResult,
    legacyPkResult,
  ] = await Promise.all([
    supabase.from("bgm_members").select(MEMBER_SEARCH_FIELDS).neq("status", "archived").ilike("member_number", pattern).limit(searchPoolLimit),
    nameQuery.order("full_name", { ascending: true }).order("id", { ascending: true }).limit(searchPoolLimit),
    supabase.from("bgm_members").select(MEMBER_SEARCH_FIELDS).neq("status", "archived").ilike("id_number", pattern).limit(searchPoolLimit),
    supabase.from("bgm_members").select(MEMBER_SEARCH_FIELDS).neq("status", "archived").ilike("mobile", pattern).limit(searchPoolLimit),
    supabase.from("bgm_members").select(MEMBER_SEARCH_FIELDS).neq("status", "archived").ilike("phone", pattern).limit(searchPoolLimit),
    supabase.from("bgm_members").select(MEMBER_SEARCH_FIELDS).neq("status", "archived").ilike("email", pattern).limit(searchPoolLimit),
    supabase.from("bgm_members").select(MEMBER_SEARCH_FIELDS).ilike("legacy_pk_customer", pattern).neq("status", "archived").limit(searchPoolLimit),
  ]);

  const results = [
    memberNumberResult,
    nameResult,
    idNumberResult,
    mobileResult,
    phoneResult,
    emailResult,
    legacyPkResult,
  ];
  const failed = results.find((result) => result.error);

  if (failed?.error) {
    console.error(failed.error);
    return NextResponse.json(
      { error: "Could not search members." },
      { status: 500 }
    );
  }

  const uniqueCandidates = new Map<string, any>();
  for (const result of results) {
    for (const member of result.data || []) {
      if (!uniqueCandidates.has(member.id)) uniqueCandidates.set(member.id, member);
    }
  }

  const sortedMembers = Array.from(uniqueCandidates.values()).sort(sortMembersByName);
  const filteredCandidates = (await toCandidates(
    supabase,
    sortedMembers,
    canViewOfficialPhoto,
    today,
    gymNames
  )).filter((candidate) =>
    matchesStaffMemberFilter(candidate.classification, requestedStatus)
  );
  const offset = (page - 1) * limit;
  const candidates = filteredCandidates.slice(offset, offset + limit);

  return NextResponse.json({
    candidates,
    exactMembershipNumber: false,
    page,
    limit,
    total: filteredCandidates.length,
    filter: requestedStatus,
    hasMore: filteredCandidates.length > offset + limit,
  });
}
