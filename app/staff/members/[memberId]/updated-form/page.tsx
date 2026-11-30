import StaffUpdatedMembershipPrint from "@/components/staff/StaffUpdatedMembershipPrint";
export default async function Page({params}:{params:Promise<{memberId:string}>}) {
  const {memberId}=await params;
  return <StaffUpdatedMembershipPrint memberId={memberId}/>;
}
