import StaffApplicationPrint from "@/components/staff/StaffApplicationPrint";

export default async function StaffApplicationPrintPage({
  params, searchParams,
}: {
  params: Promise<{ applicationId: string }>;
  searchParams: Promise<{ autoprint?: string }>;
}) {
  const { applicationId } = await params;
  const query = await searchParams;
  return <StaffApplicationPrint applicationId={applicationId} autoPrint={query.autoprint === "1"} />;
}
