import OnlineMembershipPrint from "@/components/online/OnlineMembershipPrint";
export const dynamic="force-dynamic";
export default async function Page({params}:{params:Promise<{printId:string}>}){
 const {printId}=await params;
 return <OnlineMembershipPrint printId={printId}/>;
}
