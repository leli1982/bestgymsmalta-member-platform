import { NextRequest,NextResponse } from "next/server";
import { getSystemContext } from "@/lib/systemAuth";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { parseOnlineVerification } from "@/lib/onlineVerificationCore";
export const dynamic="force-dynamic";
const reply=(body:object,status=200)=>NextResponse.json(body,{status,headers:{"Cache-Control":"no-store"}});
export async function POST(request:NextRequest){
  try{
    const auth=await getSystemContext(request);
    if(!auth)return reply({error:"System login required."},401);
    if(auth.isSuperAdmin||auth.role!=="gym_staff"||!auth.gymId)return reply({error:"Only staff at the enrollment gym may verify purchases."},403);
    if(process.env.BGM_ONLINE_ONBOARDING_RELEASE_READY!=="true")return reply({error:"Online processing is not released."},503);
    if(!(request.headers.get("content-type")||"").toLowerCase().startsWith("application/json"))return reply({error:"Invalid request format."},415);
    // Browser session is cookie-based. Require the exact same origin for a mutation.
    if(request.headers.get("origin")!==request.nextUrl.origin)return reply({error:"Invalid request origin."},403);
    const body=await request.text();
    if(body.length>64000)return reply({error:"Order too large."},413);
    let form;
    try{form=parseOnlineVerification(JSON.parse(body));}
    catch(e){return reply({error:e instanceof SyntaxError?"Invalid order verification.":e instanceof Error?e.message:"Invalid order verification."},400);}
    const db=getSupabaseAdmin();
    const result=await db.rpc("bgm_online_verify_and_reserve",{
      p_application_id:form.applicationId,p_actor:auth.systemUserId,p_items:form.items,
      p_membership_total_cents:form.membershipTotalCents,p_order_reference:form.orderReference,
      p_expected_revision:form.revision,p_original_paid_confirmation_checked:true,
    });
    if(result.error||!result.data)return reply({error:"Purchase could not be reserved. Check the original order, unused quantity, enrollment gym and application status. Refer discrepancies to Super Admin."},409);
    return reply({ok:true,entitlementId:result.data,amountToCollectCents:0});
  }catch{return reply({error:"Online verification unavailable."},503);}
}
