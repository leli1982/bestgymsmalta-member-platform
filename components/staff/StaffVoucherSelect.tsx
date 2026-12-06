"use client";
import { voucherExtensionLabel } from "@/lib/voucherDurationCore";

import { useCallback, useEffect, useState } from "react";

type Voucher = { code: string; percentage: number; fixedPriceCents?: number | null; extensionMonths?: number; extensionDays?: number; requiresVerification?: boolean };

type Props = {
  value: string;
  applicationId?: string;
  onChange: (code: string) => void;
  className?: string;
};

export default function StaffVoucherSelect({ value, onChange, className, applicationId }: Props) {
  const [vouchers, setVouchers] = useState<Voucher[]>([]);
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(true);

  const loadVouchers = useCallback(async () => {
    try {
      const response = await fetch(`/api/system/members/active-vouchers${applicationId ? `?applicationId=${encodeURIComponent(applicationId)}` : ""}`, {
        credentials: "same-origin",
        cache: "no-store",
      });
      const payload = await response.json();
      if (!response.ok || !Array.isArray(payload.vouchers)) {
        throw new Error("Could not load active vouchers.");
      }
      setVouchers(payload.vouchers);
      setError("");
    } catch {
      setError("Vouchers unavailable — select this field to retry.");
    } finally {
      setLoading(false);
    }
  }, [applicationId]);

  useEffect(() => {
    void loadVouchers();
  }, [loadVouchers]);

  const listed = vouchers.some((voucher) => voucher.code === value);

  return (
    <>
      <select
        aria-label="Discount code"
        value={value}
        onChange={(event) => onChange(event.target.value)}
        onFocus={() => void loadVouchers()}
        className={className}
      >
        <option value="">No voucher</option>
        {vouchers.map((voucher) => (
          <option key={voucher.code} value={voucher.code}>
            {voucher.code} — {[voucher.fixedPriceCents != null ? `Fixed price €${(voucher.fixedPriceCents / 100).toFixed(2)}` : voucher.percentage > 0 ? `${voucher.percentage}% off` : "", voucherExtensionLabel(voucher.extensionMonths, voucher.extensionDays)].filter(Boolean).join(" · ")}{voucher.requiresVerification ? " (approval required)" : ""}
          </option>
        ))}
        {value && !listed && (
          <option value={value} disabled>{value} — no longer available</option>
        )}
      </select>
      {loading && <span className="text-xs font-semibold text-zinc-500">Loading active vouchers…</span>}
      {error && <span role="alert" className="text-xs font-semibold text-red-700">{error}</span>}
    </>
  );
}
