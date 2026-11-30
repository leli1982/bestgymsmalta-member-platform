import { NextRequest, NextResponse } from "next/server";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { requireSystemPermission } from "@/lib/systemAuth";
import { loadPrintableMembershipApplication, type PrintableApplication, type PrintableParticipant } from "@/lib/printableMembershipApplication";

export const dynamic = "force-dynamic";
const headers = { "Cache-Control": "private, no-store, max-age=0" };
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function GET(request: NextRequest, { params }: { params: Promise<{ memberId: string }> }) {
  try {
    const auth = await requireSystemPermission(request, "members.edit");
    if (auth.error || !auth.context) return auth.error;
    const { memberId } = await params;
    if (!UUID.test(memberId)) return NextResponse.json({error:"Invalid member ID."},{status:400,headers});
    const db = getSupabaseAdmin();
    const [memberResult, linksResult, cardsResult] = await Promise.all([
      db.from("bgm_members").select("id,member_number,first_name,last_name,full_name,id_number,date_of_birth,address_line_1,address_line_2,town,postcode,country,mobile,phone,telephone_no_1,telephone_no_2,email,next_of_kin,official_photo_path,updated_at,archived_at,enrollment_date,membership_expiry,membership_period,enrollment_gym_id,access_scope,access_gym_id,status").eq("id",memberId).maybeSingle(),
      db.from("bgm_membership_members").select("membership_id").eq("member_id",memberId),
      db.from("bgm_member_card_credentials").select("barcode_value").eq("member_id",memberId).eq("status","active")
    ]);
    if(memberResult.error) throw memberResult.error;
    if(linksResult.error) throw linksResult.error;
    if(cardsResult.error) throw cardsResult.error;
    const member=memberResult.data;
    if(!member || member.archived_at) return NextResponse.json({error:"Member not available."},{status:404,headers});
    const ids=(linksResult.data||[]).map(row=>row.membership_id);
    const memberships=ids.length ? await db.from("bgm_memberships").select("id,application_id,membership_type,duration_key,start_date,expiry_date,enrollment_gym_id,status").in("id",ids).neq("status","cancelled").order("start_date",{ascending:false}).order("created_at",{ascending:false}) : {data:[],error:null};
    if(memberships.error) throw memberships.error;
    const latest=memberships.data?.[0];
    let application: PrintableApplication;
    let original: PrintableParticipant | undefined;
    let legacy=false;
    if(latest?.application_id) {
      application=await loadPrintableMembershipApplication(latest.application_id);
      if(!application.activatedAt || application.status!=="activated") return NextResponse.json({error:"The latest linked enrolment is not activated. Contact Super Admin."},{status:409,headers});
      original=application.participants.find(p=>p.memberId===memberId);
      if(!original) return NextResponse.json({error:"The original enrolment could not be matched safely to this member."},{status:409,headers});
    } else {
      legacy=true;
      const gymId=latest?.enrollment_gym_id||member.enrollment_gym_id||"";
      const gym=gymId ? await db.from("bgm_gyms").select("name").eq("id",gymId).maybeSingle():{data:null,error:null};
      if(gym.error) throw gym.error;
      application={id:member.id,applicationReference:member.member_number||"Legacy record",kind:"legacy",membershipType:latest?.membership_type||"",durationKey:latest?.duration_key||member.membership_period||"",startDate:latest?.start_date||"",expiryDate:latest?.expiry_date||member.membership_expiry||"",status:latest?.status||member.status||"",submittedAt:null,paymentReceivedAt:null,activatedAt:null,applicationStaffName:null,activationStaffName:null,enrollmentGymId:gymId,enrollmentGymName:gym.data?.name||gymId,accessScope:member.access_scope==="single_gym"?"single_gym":"network",accessGymId:member.access_gym_id||null,accessGymName:null,basePriceCents:null,currency:"EUR",discountCode:null,discountPercentage:null,discountAmountCents:null,finalAmountCents:null,paymentMethod:null,paymentOtherText:null,paymentStaffName:null,declarationSnapshot:null,sameAddressVerified:false,participants:[]};
    }
    const current: PrintableParticipant={
      ...(original||{id:member.id,participantOrder:1,under18AtSubmission:false,guardianName:"",guardianIdNumber:"",guardianRelationship:"",guardianPhone:"",guardianEmail:"",guardianAddress:"",idVerified:false,studentEligibilityVerified:false,guardianPresentVerified:false,guardianCosignVerified:false}),
      memberId:member.id,memberNumber:member.member_number||null,
      barcode:cardsResult.data?.length===1?cardsResult.data[0].barcode_value:null,
      firstName:member.first_name||(!member.last_name?member.full_name:"")||"",lastName:member.last_name||"",
      idNumber:member.id_number||"",dateOfBirth:member.date_of_birth||"",
      addressLine1:member.address_line_1||"",addressLine2:member.address_line_2||"",town:member.town||"",
      postcode:[member.postcode,member.country].filter(Boolean).join(" "),
      phone:Array.from(new Set([member.mobile,member.phone,member.telephone_no_1,member.telephone_no_2].filter(Boolean))).join(" / "),
      email:member.email||"",nextOfKin:member.next_of_kin||"",
      photoUrl:member.official_photo_path?"/api/system/members/photo/"+encodeURIComponent(member.id)+"?inline=1&v="+encodeURIComponent(member.updated_at):null
    };
    // Only the requested member's sheet is returned, even for a couples enrolment.
    // Original declarations, terms and payment fields remain untouched.
    return NextResponse.json({application:{...application,participants:[current]},legacy,updatedCopyAt:new Date().toISOString()},{headers});
  } catch(error) {
    console.error(error);
    return NextResponse.json({error:"Could not prepare the updated membership form."},{status:500,headers});
  }
}
