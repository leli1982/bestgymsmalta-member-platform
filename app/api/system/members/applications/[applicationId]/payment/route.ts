import { NextRequest, NextResponse } from "next/server";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { requireSystemPermission } from "@/lib/systemAuth";
import { pendingGuardianConsentGap } from "@/lib/guardianConsentSafety";
import { requireStaffName } from "@/lib/membershipEnrollmentCore";
import { broadcastStaffMembershipRefresh } from "@/lib/staffRealtime";
import { bestEffortSyncGoogleWalletMembers } from "@/lib/googleWalletSync";

export const dynamic = "force-dynamic";
const clean = (value: unknown) => String(value ?? "").trim();
const uuid = (value: unknown) => typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
const fail = (error: string, status = 400) => NextResponse.json({ error }, { status, headers: { "Cache-Control": "no-store" } });

export async function POST(request: NextRequest, { params }: { params: Promise<{ applicationId: string }> }) {
  try {
    const auth = await requireSystemPermission(request, "membership.activate");
    if (auth.error || !auth.context) return auth.error;
    const { applicationId } = await params;
    if (!uuid(applicationId)) return fail("Membership application ID is invalid.");
    const body = await request.json().catch(() => null);
    if (!body || typeof body !== "object") return fail("Payment request is invalid.");
    const action = clean(body.action);
    if (!["record_payment","confirm_paid_print","activate_signed"].includes(action)) return fail("Invalid payment workflow action.");
    const db = getSupabaseAdmin();
    const appResult = await db.from("bgm_membership_applications")
      .select("id,status,enrollment_gym_id,application_source,reviewed_by_system_user_id,submitted_at,declaration_snapshot")
      .eq("id", applicationId).maybeSingle();
    if (appResult.error) throw appResult.error;
    const app = appResult.data;
    if (!app) return fail("Membership application not found.", 404);
    if (!auth.context.isSuperAdmin && app.enrollment_gym_id !== auth.context.gymId) return fail("This application belongs to another gym.", 403);
    if (app.application_source === "offline_staff") return fail("This offline application uses the existing offline review process.", 409);

    const actor = auth.context.systemUserId;
    let result;
    if (action === "confirm_paid_print") {
      if (!uuid(body.receiptId)) return fail("Paid receipt ID is required.");
      result = await db.rpc("bgm_confirm_paid_membership_print", {
        p_application_id: applicationId, p_receipt_id: body.receiptId, p_system_user_id: actor,
      });
    } else {
      let staffName: string;
      try { staffName = requireStaffName(body.staffName, action === "record_payment" ? "Payment Staff Name" : "Activation Staff Name"); }
      catch (error) { return fail(error instanceof Error ? error.message : "Staff Name is required."); }

      if (app.application_source === "tablet" && !app.reviewed_by_system_user_id) return fail("Confirm online application review first.", 409);
      // Keep the existing immutable consent and verified DOB safety check.
      // At payment, guardian presence is required, not the as-yet-unprinted
      // co-signature. The signed activation RPC records actual co-sign evidence.
      const participantsResult = await db.from("bgm_membership_application_members")
        .select("id,participant_order,date_of_birth,under_18_at_submission,existing_member_id,guardian_name,guardian_id_number,guardian_relationship,guardian_phone,guardian_email,guardian_address,guardian_present_verified_at,guardian_cosign_verified_at")
        .eq("application_id", applicationId);
      if (participantsResult.error) throw participantsResult.error;
      const participants = participantsResult.data || [];
      const memberIds = Array.from(new Set(participants.map(p=>p.existing_member_id).filter((id): id is string=>Boolean(id))));
      if (memberIds.length) {
        const members = await db.from("bgm_members").select("id,date_of_birth").in("id",memberIds);
        if (members.error) throw members.error;
        if ((members.data || []).length !== memberIds.length) return fail("Existing member date of birth could not be verified.",409);
        const dates = new Map((members.data || []).map(m=>[m.id,m.date_of_birth]));
        for (const p of participants) {
          if (!p.existing_member_id) continue;
          const dob = dates.get(p.existing_member_id);
          if (!dob && !p.date_of_birth) return fail("Verify the existing member date of birth before continuing.",409);
          if (dob && p.date_of_birth && p.date_of_birth !== dob) return fail("Renewal date of birth differs from the existing member record.",409);
          p.date_of_birth = dob || p.date_of_birth;
        }
      }
      const gap = pendingGuardianConsentGap(app.submitted_at,app.declaration_snapshot,participants);
      if (gap) return fail(gap,409);
      if (participants.some(p=>p.under_18_at_submission && !p.guardian_present_verified_at)) return fail("Confirm guardian attendance before taking payment.",409);

      if (action === "record_payment") {
        const method = clean(body.paymentMethod).toLowerCase();
        const other = clean(body.paymentOtherText);
        const discountCode = clean(body.discountCode).toUpperCase();
        if (!["cash","card","other"].includes(method) || (method === "other" && !other)) return fail("Select a valid payment method and description.");
        if (!Number.isSafeInteger(body.expectedFinalAmountCents) || body.expectedFinalAmountCents<0 ||
            typeof body.expectedUpdatedAt !== "string" || !Number.isFinite(Date.parse(body.expectedUpdatedAt))) return fail("Review the current membership and price before payment.",409);
        if (!Array.isArray(body.expectedParticipants) || body.expectedParticipants.length<1 || body.expectedParticipants.length>2 ||
            !body.expectedParticipants.every((p:any)=>p && uuid(p.id) && typeof p.updatedAt === "string" && Number.isFinite(Date.parse(p.updatedAt)))) return fail("Review participant and card details before taking payment.",409);
        const quote = body.voucherQuote ?? null;
        if ((discountCode && (!quote || typeof quote !== "object" || Array.isArray(quote))) || (!discountCode && quote !== null)) return fail("Apply the current voucher quote again before payment.",409);
        result = await db.rpc("bgm_record_membership_payment", {
          p_application_id: applicationId,
          p_payment_method: method,
          p_payment_other_text: method === "other" ? other : null,
          p_payment_staff_name: staffName,
          p_discount_code: discountCode || null,
          p_system_user_id: actor,
          p_expected_application_updated_at: body.expectedUpdatedAt,
          p_expected_final_amount_cents: body.expectedFinalAmountCents,
          p_voucher_quote: quote,
          p_expected_participant_revisions: body.expectedParticipants,
        });
      } else {
        if (!uuid(body.receiptId) || body.signedFormConfirmed !== true ||
            !Array.isArray(body.guardianSignedParticipantIds) || !body.guardianSignedParticipantIds.every(uuid)) return fail("Confirm the signed paid form and required guardian signatures.");
        result = await db.rpc("bgm_activate_paid_membership", {
          p_application_id: applicationId, p_receipt_id: body.receiptId, p_activation_staff_name: staffName,
          p_system_user_id: actor, p_signed_form_confirmed: true,
          p_guardian_signed_participant_ids: body.guardianSignedParticipantIds,
        });
      }
    }
    if (result.error) {
      const message = String(result.error.message || "");
      if (/required|invalid|not found|not awaiting|changed|another gym|cannot|already|reserved|signature|approval|unavailable|not eligible|remaining uses|no longer|pending|active|contact super admin|review/i.test(message)) return fail(message,409);
      console.error("Payment workflow RPC failed", result.error.code);
      return fail("Could not confirm the requested payment step. Reload the application before retrying.",500);
    }

    // Only the activation transaction has created member entitlements.
    // Keep Wallet/notification side effects after commit, never at payment.
    if (action === "activate_signed") {
      const ids = Array.isArray(result.data?.members) ? result.data.members.map((row:{memberId?:string})=>row.memberId).filter((id:string|undefined):id is string=>Boolean(id)) : [];
      if (result.data?.idempotent !== true) await bestEffortSyncGoogleWalletMembers(ids).catch(()=>undefined);
    }
    await broadcastStaffMembershipRefresh(app.enrollment_gym_id).catch(()=>undefined);
    return NextResponse.json({ ok:true, result:result.data }, { headers: { "Cache-Control": "no-store" } });
  } catch (error) {
    console.error("Payment workflow request failed",error instanceof Error?error.name:"unknown");
    return fail("Could not confirm the payment step. Reload the application before retrying.",500);
  }
}
