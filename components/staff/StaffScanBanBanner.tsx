export default function StaffScanBanBanner({ reason }: { reason?: string | null }) {
  return (
    <section role="alert" data-testid="staff-permanent-ban-banner"
      className="mx-auto mt-4 max-w-4xl rounded-2xl border-4 border-red-800 bg-red-50 p-4 text-left text-red-950">
      <p className="text-xl font-black">DO NOT ALLOW ACCESS OR RENEWAL</p>
      <p className="mt-2 text-sm font-bold">Ban reason:</p>
      <p className="whitespace-pre-wrap break-words text-base font-semibold">{reason || "Contact Super Admin for the recorded reason."}</p>
      <p className="mt-2 text-sm font-bold">Only Super Admin can lift this ban. Contact management; do not override the warning.</p>
    </section>
  );
}
