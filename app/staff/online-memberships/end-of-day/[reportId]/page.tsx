import OnlineMembershipEodSection from "@/components/online/OnlineMembershipEodSection";
export const dynamic="force-dynamic";
export default async function Page({params}:{params:Promise<{reportId:string}>}){
 const {reportId}=await params;
 return <main className="mx-auto max-w-4xl p-4"><OnlineMembershipEodSection reportId={reportId}/></main>;
}
