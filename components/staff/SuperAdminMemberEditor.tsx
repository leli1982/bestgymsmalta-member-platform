"use client";
import { voucherExtensionLabel } from "@/lib/voucherDurationCore";

import { formatEuropeanDate } from "@/lib/europeanDate";

import EuropeanDateInput from "@/components/ui/EuropeanDateInput";
import StaffRegistrationPhotoControls from "@/components/staff/StaffRegistrationPhotoControls";

import { useCallback, useEffect, useState, type FormEvent } from "react";
import { ArrowLeft, BadgeCheck, Barcode, RefreshCcw, Save, ShieldCheck, UserRound } from "lucide-react";
import { EDITABLE_PROFILE_FIELDS, type MemberProfileDraft } from "@/lib/superAdminMemberProfileCore";
import SuperAdminMemberCancellation, { type CancellationEdit } from "@/components/staff/SuperAdminMemberCancellation";
import SuperAdminCouplesCancellation, { type CouplesCancellationEdit } from "@/components/staff/SuperAdminCouplesCancellation";
import SuperAdminMemberAccountActions from "@/components/staff/SuperAdminMemberAccountActions";
import SuperAdminMemberVoucherCorrection from "@/components/staff/SuperAdminMemberVoucherCorrection";

type Member = MemberProfileDraft & {
  id: string; memberNumber: string; fullName: string; status: string;
  membershipExpiry: string | null; enrollmentDate: string | null;
  membershipPeriod: string | null; enrollmentGymId: string | null;
  originalEnrollmentGym: string | null; legacyPkCustomer: string | null;
  photoUrl: string | null; updatedAt: string;
  cancellationEffectiveDate: string | null; cancellationReason: string; cancellationRecordedAt: string | null;
  archivedAt: string | null; archivedReason: string | null;
  activeBan?: {id:string;reason:string;bannedAt:string;dateOfBirth:string|null} | null;
};
type Membership = {
  id: string; role: string; membershipType: string; duration: string;
  startDate: string; expiryDate: string; enrollmentGymId: string;
  status: string; participantCount: number; application: {
    application_reference: string; base_price_cents: number | null;
    discount_amount_cents: number | null; final_amount_cents: number | null;
    currency: string; payment_method: string | null;
    payment_other_text: string | null; payment_staff_name: string | null;
    payment_received_at: string | null; discount_code_snapshot: string | null;
    discount_percentage_snapshot: number | null; voucher_extension_months_snapshot?: number; voucher_extension_days_snapshot?: number; voucher_terms_snapshot?: unknown; updated_at: string;
  } | null;
};
type DateEdit = {
  allowed: boolean;
  reason: string;
  membershipId: string | null;
  expectedMembershipUpdatedAt: string | null;
  startDate: string;
  expiryDate: string;
};
type Detail = {
  member: Member; activeCardNumber: string | null; activeCardSource?: "credential" | "legacy_scan3" | null;
  dateEdit: DateEdit;
  cancellationEdit: CancellationEdit;
  couplesCancellationEdit?: CouplesCancellationEdit | null;
  gyms: Array<{ id: string; name: string; status: string }>;
  vouchers: Array<{ id: string; code: string; percentage: number; active: boolean; valid_from: string | null; valid_until: string | null; max_uses: number | null; successful_uses: number }>;
  legacyVoucherCorrection: {
    id: string; voucher_code: string; voucher_percentage: number;
    confirmed_original_paid_cents: number; corrected_final_amount_cents: number;
    refund_due_cents: number; currency: string; membership_expiry_snapshot: string | null; applied_at: string;
  } | null;
  memberships: Membership[];
};
const FIELDS: Array<{ key: keyof MemberProfileDraft; label: string; type?: string; wide?: boolean }> = [
  { key: "firstName", label: "First name" },
  { key: "lastName", label: "Last name" },
  { key: "email", label: "Email", type: "email" },
  { key: "mobile", label: "Mobile / contact number", type: "tel" },
  { key: "dateOfBirth", label: "Date of birth", type: "date" },
  { key: "idNumber", label: "ID / passport number" },
  { key: "addressLine1", label: "Address line 1", wide: true },
  { key: "addressLine2", label: "Address line 2", wide: true },
  { key: "town", label: "Town" },
  { key: "postcode", label: "Postcode" },
  { key: "country", label: "Country" },
  { key: "companyName", label: "Company" },
  { key: "gender", label: "Gender" },
  { key: "phone", label: "Phone", type: "tel" },
  { key: "telephoneNo1", label: "Telephone 1", type: "tel" },
  { key: "telephoneNo2", label: "Telephone 2", type: "tel" },
  { key: "nextOfKin", label: "Next of kin / emergency contact", wide: true },
  { key: "notes", label: "Member notes", wide: true },
];
function profileOf(member: Member): MemberProfileDraft {
  return Object.fromEntries(EDITABLE_PROFILE_FIELDS.map((key) => [key, member[key] || ""])) as MemberProfileDraft;
}
function currency(cents: number | null | undefined, code = "EUR") {
  return cents == null ? "Not recorded" : new Intl.NumberFormat("en-MT", {
    style: "currency", currency: code || "EUR",
  }).format(cents / 100);
}
function gymName(gyms: Detail["gyms"], id: string | null) {
  return gyms.find((gym) => gym.id === id)?.name || id || "Not recorded";
}

export default function SuperAdminMemberEditor({ memberId }: { memberId: string }) {
  const [detail, setDetail] = useState<Detail | null>(null);
  const [profile, setProfile] = useState<MemberProfileDraft | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [photo, setPhoto] = useState<File | null>(null);
  const [photoPreview, setPhotoPreview] = useState("");
  useEffect(() => {
    if (!photo) { setPhotoPreview(""); return; }
    const url = URL.createObjectURL(photo);
    setPhotoPreview(url);
    return () => URL.revokeObjectURL(url);
  }, [photo]);
  const [gymSelection, setGymSelection] = useState("");
  const [gymSaving, setGymSaving] = useState(false);
  const [gymMessage, setGymMessage] = useState("");
  const [gymError, setGymError] = useState("");
  const [dateStart, setDateStart] = useState("");
  const [dateExpiry, setDateExpiry] = useState("");
  const [dateSaving, setDateSaving] = useState(false);
  const [dateError, setDateError] = useState("");
  const [dateMessage, setDateMessage] = useState("");
  const [cardBarcode, setCardBarcode] = useState("");
  const [cardReason, setCardReason] = useState("lost");
  const [cardGymId, setCardGymId] = useState("");
  const [cardSaving, setCardSaving] = useState(false);
  const [cardError, setCardError] = useState("");
  const [cardMessage, setCardMessage] = useState("");
  const [cancelDraftDirty, setCancelDraftDirty] = useState(false);
  const [cancelBusy, setCancelBusy] = useState(false);
  const [error, setError] = useState("");
  const [message, setMessage] = useState("");

  const load = useCallback(async () => {
    setLoading(true);
    setError("");
    try {
      const response = await fetch(`/api/system/admin/members/${encodeURIComponent(memberId)}`, {
        cache: "no-store", credentials: "same-origin",
      });
      const result = await response.json();
      if (!response.ok) throw new Error(result.error || "Could not load member.");
      const dateEdit: DateEdit = result.dateEdit || {
        allowed: false, reason: "Reload this member to verify the current membership.",
        membershipId: null, expectedMembershipUpdatedAt: null,
        startDate: result.member.enrollmentDate || "",
        expiryDate: result.member.membershipExpiry || "",
      };
      setDetail({
        ...(result as Detail),
        vouchers: Array.isArray(result.vouchers) ? result.vouchers : [],
        legacyVoucherCorrection: result.legacyVoucherCorrection || null,
        dateEdit,
        cancellationEdit: result.cancellationEdit,
      });
      setProfile(profileOf(result.member));
      setGymSelection(result.member.enrollmentGymId || "");
      const activeGymIds = new Set((result.gyms || []).filter((gym: Detail["gyms"][number]) => gym.status === "active").map((gym: Detail["gyms"][number]) => gym.id));
      setCardGymId(activeGymIds.has(result.member.enrollmentGymId) ? result.member.enrollmentGymId : "");
      setDateStart(dateEdit.startDate);
      setDateExpiry(dateEdit.expiryDate);
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Could not load member.");
    } finally {
      setLoading(false);
    }
  }, [memberId]);

  useEffect(() => { void load(); }, [load]);

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!detail || !profile || (!changed && !photo) || saving || gymSaving || dateSaving || cancelBusy || cardSaving || gymChanged || dateChanged || cardDraftDirty || cancelDraftDirty) return;
    setSaving(true);
    setMessage("");
    setError("");
    let profileSaved = false;
    let savedPhotoUrl = "";
    try {
      if (changed) {
        const response = await fetch(`/api/system/admin/members/${encodeURIComponent(memberId)}`, {
          method: "PATCH",
          credentials: "same-origin",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ expectedUpdatedAt: detail.member.updatedAt, profile }),
        });
        const result = await response.json();
        if (!response.ok) throw new Error(result.error || "Could not save member.");
        profileSaved = true;
      }
      if (photo) {
        const body = new FormData();
        body.set("memberId", memberId);
        body.set("file", photo);
        body.set("source", "reception_capture");
        const response = await fetch("/api/system/members/photo", { method: "POST", credentials: "same-origin", body });
        const result = await response.json();
        if (!response.ok || !result.ok || !result.captured || typeof result.photoUrl !== "string" || !result.photoUrl) {
          throw new Error(result.error || "Could not save official member photo.");
        }
        savedPhotoUrl = result.photoUrl;
        setPhoto(null);
      }
      await load();
      if (savedPhotoUrl) setDetail(old => old ? { ...old, member: { ...old.member, photoUrl: savedPhotoUrl } } : old);
      setMessage(savedPhotoUrl ? (profileSaved ? "Personal details and official photo saved and audited." : "Official member photo saved and audited.") : "Personal details saved and audited.");
    } catch (caught) {
      if (profileSaved) await load();
      setError((profileSaved ? "Personal details saved. Photo not saved: " : "") + (caught instanceof Error ? caught.message : "Could not save member."));
    } finally {
      setSaving(false);
    }
  }

  async function saveGym() {
    if (!detail || gymSaving || saving || dateSaving || cancelBusy || cardSaving || !gymSelection || changed || dateChanged || cardDraftDirty || cancelDraftDirty) return;
    setGymSaving(true);
    setGymError("");
    setGymMessage("");
    try {
      const response = await fetch(`/api/system/admin/members/${encodeURIComponent(memberId)}/enrollment-gym`, {
        method: "PATCH",
        credentials: "same-origin",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          enrollmentGymId: gymSelection,
          expectedUpdatedAt: detail.member.updatedAt,
        }),
      });
      const result = await response.json();
      if (!response.ok) throw new Error(result.error || "Could not change the enrollment gym.");
      await load();
      setGymMessage(result.changed
        ? "Current enrollment gym changed and audited. Future visits will use this gym."
        : "The selected gym is already assigned to this member.");
    } catch (caught) {
      setGymError(caught instanceof Error ? caught.message : "Could not change the enrollment gym.");
    } finally {
      setGymSaving(false);
    }
  }

  async function saveDates() {
    if (!detail || !detail.dateEdit.allowed || dateSaving || saving || gymSaving || cancelBusy || cardSaving || changed || gymChanged || cardDraftDirty || cancelDraftDirty || !dateChanged) return;
    setDateSaving(true);
    setDateError("");
    setDateMessage("");
    try {
      const response = await fetch(`/api/system/admin/members/${encodeURIComponent(memberId)}/membership-dates`, {
        method: "PATCH",
        credentials: "same-origin",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          expectedMemberUpdatedAt: detail.member.updatedAt,
          membershipId: detail.dateEdit.membershipId,
          expectedMembershipUpdatedAt: detail.dateEdit.expectedMembershipUpdatedAt,
          startDate: dateStart || null,
          expiryDate: dateExpiry,
        }),
      });
      const result = await response.json();
      if (!response.ok) throw new Error(result.error || "Could not correct the membership dates.");
      await load();
      setDateMessage(result.changed
        ? "Membership dates corrected and audited. Current expiry updated; original payment history was not changed."
        : "The selected membership dates are already saved.");
    } catch (caught) {
      setDateError(caught instanceof Error ? caught.message : "Could not correct the membership dates.");
    } finally {
      setDateSaving(false);
    }
  }

  async function replaceCard() {
    if (!detail || cardSaving || saving || gymSaving || dateSaving || cancelBusy || changed || gymChanged || dateChanged || cancelDraftDirty) return;
    const barcode = cardBarcode.trim();
    if (!barcode) {
      setCardError("Scan or enter the replacement physical card number.");
      return;
    }
    if (!cardGymId) {
      setCardError("Select the gym handling this card replacement.");
      return;
    }
    if (barcode === detail.activeCardNumber) {
      setCardError("The new card must be different from the member's current active card.");
      return;
    }

    setCardSaving(true);
    setCardError("");
    setCardMessage("");
    try {
      const response = await fetch("/api/system/members/card/replace", {
        method: "POST",
        credentials: "same-origin",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          memberId,
          barcode,
          reason: cardReason,
          gymId: cardGymId,
        }),
      });
      const result = await response.json();
      if (!response.ok) throw new Error(result.error || "Could not replace the physical card.");
      setCardBarcode("");
      await load();
      setCardMessage(
        `Physical card ${result.replacement.newBarcode} is now active. The previous card was retired and the membership dates were not changed.`
      );
    } catch (caught) {
      setCardError(caught instanceof Error ? caught.message : "Could not replace the physical card.");
    } finally {
      setCardSaving(false);
    }
  }

  const member = detail?.member;
  const changed = Boolean(member && profile && JSON.stringify(profile) !== JSON.stringify(profileOf(member)));
  const gymChanged = Boolean(member && gymSelection && gymSelection !== (member.enrollmentGymId || ""));
  const dateChanged = Boolean(detail && (dateStart !== detail.dateEdit.startDate || dateExpiry !== detail.dateEdit.expiryDate));
  const cardDraftDirty = Boolean(cardBarcode.trim());

  return (
    <main className="bgm-admin-light min-h-screen bg-[#f6f6f6] px-4 py-6 text-zinc-950 sm:px-8">
      <div className="mx-auto max-w-6xl space-y-5">
        <header className="rounded-3xl border border-zinc-200 bg-white p-5 sm:p-7">
          <a href="/staff/admin/membership-tools?tool=members" className="inline-flex items-center gap-2 text-sm font-bold text-orange-700">
            <ArrowLeft size={17} /> Member browser
          </a>
          <div className="mt-4 flex flex-wrap items-center justify-between gap-3">
            <div><p className="text-xs font-black uppercase tracking-[.18em] text-orange-700">Super Admin / Member management</p>
              <h1 className="mt-1 text-3xl font-black">Member editor</h1>
              <p className="mt-2 text-sm text-zinc-600">Personal details are editable below. Membership, card and payment records are shown separately.</p>
            </div>
            <button type="button" onClick={() => void load()} disabled={loading || saving || gymSaving || dateSaving || cardSaving || cancelBusy}
              className="inline-flex items-center gap-2 rounded-xl border border-zinc-200 px-4 py-3 text-sm font-bold disabled:opacity-50">
              <RefreshCcw size={16} /> Reload
            </button>
          </div>
        </header>
        {loading && !detail && <section className="rounded-3xl bg-white p-8">Loading member details…</section>}
        {error && <div role="alert" className="rounded-2xl border border-red-200 bg-red-50 p-4 text-sm font-bold text-red-800">{error}</div>}
        {message && <div role="status" className="rounded-2xl border border-emerald-200 bg-emerald-50 p-4 text-sm font-bold text-emerald-800">{message}</div>}
        {member && detail && profile && (
          <>
            <section className="grid gap-4 rounded-3xl border border-zinc-200 bg-white p-5 sm:grid-cols-[112px_minmax(0,1fr)] sm:p-7">
              {member.photoUrl
                ? <img src={member.photoUrl} alt={member.fullName + " official member photo"} className="h-28 w-28 rounded-2xl bg-zinc-100 object-cover" />
                : <div className="flex h-28 w-28 items-center justify-center rounded-2xl bg-zinc-100 text-zinc-400"><UserRound size={42}/></div>}
              <div className="min-w-0">
                <p className="text-xs font-black uppercase tracking-widest text-orange-700">Permanent BGM membership number</p>
                <p className="mt-1 break-all font-mono text-3xl font-black">{member.memberNumber}</p>
                <p className="mt-2 text-lg font-bold">{member.fullName || "Member name not recorded"}</p>
                <p className="mt-1 text-sm text-zinc-600">Current card: <strong>{detail.activeCardNumber || "Card not assigned"}</strong> · Status: <strong>{member.cancellationEffectiveDate && member.cancellationEffectiveDate <= detail.cancellationEdit.today ? "cancelled" : member.status}</strong></p>
                <p className="mt-1 text-sm text-zinc-600">Original pkCustomer: <strong>{member.legacyPkCustomer || "Not recorded"}</strong> (Super Admin only)</p>
                <p className="mt-2 text-xs text-zinc-500">Retake or upload an official member photo in the personal details section below.</p>
              </div>
            </section>
            <form onSubmit={(event) => void save(event)} className="rounded-3xl border border-zinc-200 bg-white p-5 sm:p-7">
              <div className="flex items-center gap-2"><ShieldCheck className="text-orange-700" size={22}/><h2 className="text-xl font-black">Personal details</h2></div>
              <p className="mt-2 text-sm text-zinc-500">Super Admin may correct all legitimate member detail fields below. Permanent BGM identity, legacy pkCustomer, card credentials and audit metadata remain protected.</p>
              <fieldset disabled={saving || loading || gymSaving || dateSaving || cardSaving || cancelBusy} className="mt-5 space-y-3">
                <legend className="text-base font-black">Member photo</legend>
                {(photoPreview || member.photoUrl) && <img src={photoPreview || member.photoUrl || ""} alt={photo ? "New photo preview" : "Current member photo"} className="h-40 w-40 rounded-xl object-cover" />}
                <StaffRegistrationPhotoControls existingPhotoUrl={member.photoUrl} onCaptured={setPhoto} onUploaded={setPhoto} onPhotoLater={() => setPhoto(null)} />
                {photo && <p className="text-sm font-bold">New photo selected. Save personal details to replace the official photo.</p>}
              </fieldset>
              <div className="mt-5 grid gap-4 sm:grid-cols-2">
                {FIELDS.map(({ key, label, type, wide }) => (
                  <label key={key} className={wide ? "block sm:col-span-2" : "block"}>
                    <span className="mb-1.5 block text-sm font-bold">{label}</span>
                    <input type={type || "text"} value={profile[key]}
                      onChange={(event) => { setProfile((old) => old ? { ...old, [key]: event.target.value } : old); setMessage(""); }}
                      required={key === "firstName" || key === "lastName"}
                      maxLength={key === "firstName" || key === "lastName" ? 100 : key === "email" ? 254 : 500}
                      className="w-full rounded-xl border border-zinc-300 bg-white px-4 py-3 text-base outline-none focus:border-orange-600 focus:ring-2 focus:ring-orange-100" />
                  </label>
                ))}
              </div>
              <div className="mt-6 flex flex-wrap items-center gap-3 border-t border-zinc-100 pt-5">
                <button disabled={(!changed && !photo) || gymChanged || dateChanged || cardDraftDirty || cancelDraftDirty || saving || loading || gymSaving || dateSaving || cardSaving || cancelBusy} type="submit"
                  className="inline-flex items-center gap-2 rounded-xl bg-orange-600 px-5 py-3 font-black text-white disabled:cursor-not-allowed disabled:bg-zinc-300">
                  <Save size={17} /> {saving ? "Saving…" : "Save personal details"}
                </button>
                {(changed || photo) && <span className="text-sm font-medium text-amber-700">You have unsaved changes.</span>}
                {(gymChanged || dateChanged || cardDraftDirty || cancelDraftDirty) && <span className="text-sm font-medium text-amber-700">Save or discard gym, membership date, card or cancellation changes before saving personal details.</span>}
              </div>
            </form>
            <section className="rounded-3xl border border-zinc-200 bg-white p-5 sm:p-7">
              <div className="flex items-center gap-2"><Barcode size={22} className="text-orange-700"/><h2 className="text-xl font-black">Physical card</h2></div>
              <p className="mt-2 text-sm text-zinc-600">
                Current active card: <strong className="font-mono">{detail.activeCardNumber || "Not assigned"}</strong>
                {detail.activeCardSource === "legacy_scan3" ? " · imported Scan3 card" : ""}
              </p>
              <p className="mt-2 text-sm text-zinc-600">Use this for a lost, stolen or damaged card, or to assign a replacement physical card. The permanent BGM member number never changes.</p>
              <div className="mt-5 grid gap-4 sm:grid-cols-3">
                <label className="block text-sm font-bold text-zinc-900">
                  Reason
                  <select value={cardReason}
                    onChange={(event) => { setCardReason(event.target.value); setCardError(""); setCardMessage(""); }}
                    disabled={cardSaving || loading}
                    className="mt-1 w-full rounded-xl border border-zinc-300 bg-white px-4 py-3 text-base text-zinc-950 disabled:opacity-60">
                    <option value="lost">Lost</option>
                    <option value="stolen">Stolen</option>
                    <option value="damaged">Damaged</option>
                    <option value="other">Other</option>
                  </select>
                </label>
                <label className="block text-sm font-bold text-zinc-900">
                  Replacement handled at
                  <select value={cardGymId}
                    onChange={(event) => { setCardGymId(event.target.value); setCardError(""); setCardMessage(""); }}
                    disabled={cardSaving || loading}
                    className="mt-1 w-full rounded-xl border border-zinc-300 bg-white px-4 py-3 text-base text-zinc-950 disabled:opacity-60">
                    <option value="">Select gym</option>
                    {detail.gyms.filter((gym) => gym.status === "active").map((gym) => (
                      <option key={gym.id} value={gym.id}>{gym.name}</option>
                    ))}
                  </select>
                </label>
                <label className="block text-sm font-bold text-zinc-900">
                  New physical card number
                  <input data-bgm-scan-input="true" value={cardBarcode}
                    onChange={(event) => { setCardBarcode(event.target.value); setCardError(""); setCardMessage(""); }}
                    onKeyDown={(event) => { if (event.key === "Enter") { event.preventDefault(); void replaceCard(); } }}
                    placeholder="Scan or enter new card"
                    disabled={cardSaving || loading}
                    className="mt-1 w-full rounded-xl border border-zinc-300 bg-white px-4 py-3 font-mono text-base text-zinc-950 disabled:opacity-60"/>
                </label>
              </div>
              {(changed || gymChanged || dateChanged || cancelDraftDirty) && <p className="mt-3 text-sm font-bold text-amber-800">Save or discard other member changes before replacing the card.</p>}
              {cardError && <p role="alert" className="mt-3 text-sm font-bold text-red-800">{cardError}</p>}
              {cardMessage && <p role="status" className="mt-3 text-sm font-bold text-emerald-800">{cardMessage}</p>}
              <button type="button" onClick={() => void replaceCard()}
                disabled={!cardBarcode.trim() || !cardGymId || changed || gymChanged || dateChanged || cancelDraftDirty || saving || gymSaving || dateSaving || cardSaving || cancelBusy || loading}
                className="mt-4 inline-flex items-center gap-2 rounded-xl bg-orange-600 px-5 py-3 text-sm font-black text-white disabled:cursor-not-allowed disabled:bg-zinc-300">
                <Barcode size={17}/>{cardSaving ? "Saving card…" : detail.activeCardNumber ? "Replace / reassign physical card" : "Assign physical card"}
              </button>
              <p className="mt-3 rounded-xl bg-zinc-50 p-3 text-xs text-zinc-600">On success the old card is retired immediately, the new card becomes the only current card, and the action is audited. Membership dates and payment history are unchanged.</p>
            </section>
            <section className="rounded-3xl border border-zinc-200 bg-white p-5 sm:p-7">
              <div className="flex items-center gap-2"><BadgeCheck size={22} className="text-orange-700"/><h2 className="text-xl font-black">Gym and membership</h2></div>
              <p className="mt-2 text-sm text-zinc-600">All memberships give access to every BGM gym. Enrollment gym is not changed by visiting another location.</p>
              <dl className="mt-5 grid gap-3 sm:grid-cols-2">
                {([
                  ["Original enrollment gym (Excel)", member.originalEnrollmentGym || "Not recorded"],
                  ["Current enrollment gym", gymName(detail.gyms, member.enrollmentGymId)],
                  ["Recorded member start date", member.enrollmentDate || "Unknown — not provided in original Excel"],
                  ["Current membership expiry (ExpiryDate1)", formatEuropeanDate(member.membershipExpiry, "Not recorded")],
                ] as Array<[string, string]>).map(([label, value]) => <div key={label} className="rounded-xl bg-zinc-50 p-4">
                  <dt className="text-xs font-bold uppercase text-zinc-500">{label}</dt><dd className="mt-1 break-words font-bold">{value}</dd>
                </div>)}
              </dl>
              <div className="mt-5 rounded-2xl border border-orange-200 bg-orange-50 p-4">
                <h3 className="text-base font-black text-orange-950">Reassign current enrollment gym</h3>
                <p className="mt-2 text-sm text-orange-950">This changes only this member’s current gym, affecting future check-in attribution. Existing visit snapshots, the original Excel gym and shared couples membership records stay unchanged. Visits recorded before snapshots existed have unverified historical origin.</p>
                <label className="mt-4 block text-sm font-bold text-zinc-900" htmlFor="member-current-enrollment-gym">New enrollment gym</label>
                <select id="member-current-enrollment-gym" value={gymSelection}
                  onChange={(event) => { setGymSelection(event.target.value); setGymMessage(""); setGymError(""); }}
                  disabled={gymSaving || saving || dateSaving || cancelBusy || loading}
                  className="mt-1 w-full rounded-xl border border-zinc-300 bg-white px-4 py-3 text-base text-zinc-950 disabled:opacity-60">
                  <option value="">Select an active gym</option>
                  {member.enrollmentGymId && !detail.gyms.some((gym) => gym.id === member.enrollmentGymId && gym.status === "active") && (
                    <option value={member.enrollmentGymId} disabled>Current gym (inactive): {gymName(detail.gyms, member.enrollmentGymId)}</option>
                  )}
                  {detail.gyms.filter((gym) => gym.status === "active").map((gym) => (
                    <option key={gym.id} value={gym.id}>{gym.name}</option>
                  ))}
                </select>
                {(changed || dateChanged || cancelDraftDirty) && <p className="mt-2 text-sm font-bold text-amber-800">Save or discard personal details, membership date or cancellation changes before changing the gym.</p>}
                {gymError && <p role="alert" className="mt-2 text-sm font-bold text-red-800">{gymError}</p>}
                {gymMessage && <p role="status" className="mt-2 text-sm font-bold text-emerald-800">{gymMessage}</p>}
                <button type="button" onClick={() => void saveGym()}
                  disabled={!gymChanged || changed || dateChanged || cancelDraftDirty || saving || gymSaving || dateSaving || cancelBusy || loading}
                  className="mt-4 inline-flex items-center gap-2 rounded-xl bg-zinc-950 px-5 py-3 text-sm font-black text-white disabled:cursor-not-allowed disabled:bg-zinc-300">
                  <Save size={17}/>{gymSaving ? "Saving gym…" : "Save enrollment gym"}
                </button>
              </div>
              <div className="mt-5 rounded-2xl border border-zinc-200 bg-zinc-50 p-4">
                <h3 className="text-base font-black text-zinc-950">Correct current membership dates</h3>
                <p className="mt-2 text-sm text-zinc-600">This is a correction of an existing membership, not a renewal or payment. Changing expiry can change scanner access for an active member. Eligible inactive memberships may be reactivated if the corrected dates cover today; cancellations and archives are not overridden. Past visits, application/payment snapshots and the original Excel gym stay unchanged.</p>
                <p className="mt-2 text-sm font-semibold text-zinc-700">{detail.dateEdit.reason}</p>
                <p className="mt-2 text-xs text-zinc-600">For a current couples membership, saving a date correction updates both linked members together in one audited operation. Other shared membership types remain blocked.</p>
                {detail.dateEdit.membershipId && <p className="mt-2 text-xs text-zinc-500">Editing the current membership record. Previously purchased membership periods and transactions remain historical records.</p>}
                <div className="mt-4 grid gap-3 sm:grid-cols-2">
                  <label className="block text-sm font-bold text-zinc-900">
                    {detail.dateEdit.membershipId ? "Current membership start date" : "Verified start date (optional for legacy imports)"}
                    <EuropeanDateInput value={dateStart}
                      disabled={!detail.dateEdit.allowed || saving || gymSaving || dateSaving || cancelBusy || loading}
                      onValueChange={(value) => { setDateStart(value); setDateMessage(""); setDateError(""); }}
                      className="mt-1 block w-full rounded-xl border border-zinc-300 bg-white px-4 py-3 text-base text-zinc-950 disabled:opacity-60"/>
                  </label>
                  <label className="block text-sm font-bold text-zinc-900">
                    Current membership expiry
                    <EuropeanDateInput value={dateExpiry} required
                      disabled={!detail.dateEdit.allowed || saving || gymSaving || dateSaving || cancelBusy || loading}
                      onValueChange={(value) => { setDateExpiry(value); setDateMessage(""); setDateError(""); }}
                      className="mt-1 block w-full rounded-xl border border-zinc-300 bg-white px-4 py-3 text-base text-zinc-950 disabled:opacity-60"/>
                  </label>
                </div>
                {!detail.dateEdit.membershipId && detail.dateEdit.allowed &&
                  <p className="mt-2 text-xs text-zinc-600">If the original Excel record did not provide a start date, leave it blank unless the actual date has been verified. No date is calculated from membership duration.</p>}
                {(changed || gymChanged || cancelDraftDirty) && <p className="mt-2 text-sm font-bold text-amber-800">Save or discard personal details, gym or cancellation changes before correcting membership dates.</p>}
                {dateError && <p role="alert" className="mt-2 text-sm font-bold text-red-800">{dateError}</p>}
                {dateMessage && <p role="status" className="mt-2 text-sm font-bold text-emerald-800">{dateMessage}</p>}
                <button type="button" onClick={() => void saveDates()}
                  disabled={!detail.dateEdit.allowed || !dateChanged || !dateExpiry || (Boolean(dateStart) && dateStart > dateExpiry)
                    || changed || gymChanged || cancelDraftDirty || saving || gymSaving || dateSaving || cancelBusy || loading}
                  className="mt-4 inline-flex items-center gap-2 rounded-xl bg-zinc-950 px-5 py-3 text-sm font-black text-white disabled:cursor-not-allowed disabled:bg-zinc-300">
                  <Save size={17}/>{dateSaving ? "Saving membership dates…" : "Save membership dates"}
                </button>
              </div>
              <SuperAdminMemberCancellation
                member={member}
                edit={detail.cancellationEdit}
                otherEditsPending={changed || gymChanged || dateChanged}
                disabled={saving || gymSaving || dateSaving || loading || cancelBusy}
                onDraftChange={setCancelDraftDirty}
                onBusyChange={setCancelBusy}
                onUpdated={load}
              />
              {detail.couplesCancellationEdit && <SuperAdminCouplesCancellation
                member={member}
                edit={detail.couplesCancellationEdit}
                otherEditsPending={changed || gymChanged || dateChanged}
                disabled={saving || gymSaving || dateSaving || loading}
                onDraftChange={setCancelDraftDirty}
                onBusyChange={setCancelBusy}
                onUpdated={load}
              />}
              <p className="mt-4 rounded-xl border border-orange-200 bg-orange-50 p-3 text-sm text-orange-900">Cancellation remains separate from Archive, Restore and permanent deletion. Historical Excel records and payments are not altered by this form.</p>
            </section>
            <SuperAdminMemberAccountActions member={member}
              otherEditsPending={changed || gymChanged || dateChanged || cancelDraftDirty}
              disabled={saving || gymSaving || dateSaving || loading || cancelBusy}
              onBusyChange={setCancelBusy} onUpdated={load}/>
            <SuperAdminMemberVoucherCorrection
              memberId={memberId}
              memberStatus={member.status}
              expectedMemberUpdatedAt={member.updatedAt}
              memberships={detail.memberships}
              vouchers={detail.vouchers}
              legacyCorrection={detail.legacyVoucherCorrection}
              disabled={saving || gymSaving || dateSaving || loading || cancelBusy || changed || gymChanged || dateChanged || cardDraftDirty || cancelDraftDirty}
              onUpdated={load}
            />
            <section className="rounded-3xl border border-zinc-200 bg-white p-5 sm:p-7">
              <h2 className="text-xl font-black">Membership and payment records</h2>
              <p className="mt-2 text-sm text-zinc-600">Current and historical records. Voucher corrections for eligible paid individual memberships are handled in the audited Super Admin section above. Couples may share one membership.</p>
              {detail.memberships.length === 0
                ? <p className="mt-4 rounded-xl bg-zinc-50 p-4 text-sm">No linked membership transaction is recorded for this member. Their imported expiry date is shown above; no start date or payment has been invented.</p>
                : <div className="mt-4 space-y-3">{detail.memberships.map((item) => (
                  <article key={item.id} className="rounded-2xl border border-zinc-200 p-4">
                    <div className="flex flex-wrap justify-between gap-2"><strong className="capitalize">{item.membershipType} · {item.duration.replaceAll("_", " ")}</strong>
                      <span className="text-sm font-bold">{item.status} · {item.role}</span></div>
                    <p className="mt-2 text-sm">From {formatEuropeanDate(item.startDate)} until {formatEuropeanDate(item.expiryDate)} · Enrollment: {gymName(detail.gyms, item.enrollmentGymId)}</p>
                    {item.application
                      ? <dl className="mt-3 grid gap-2 text-sm sm:grid-cols-2">
                          <div>Recorded price: <strong>{currency(item.application.base_price_cents, item.application.currency)}</strong></div>
                          <div>Recorded voucher: <strong>{item.application.discount_code_snapshot || "None"}{item.application.discount_percentage_snapshot == null ? "" : ` · ${item.application.discount_percentage_snapshot}%`}</strong></div>
                          {Boolean(item.application.voucher_extension_months_snapshot || item.application.voucher_extension_days_snapshot) && <div>Promotional extension: <strong>{voucherExtensionLabel(item.application.voucher_extension_months_snapshot, item.application.voucher_extension_days_snapshot)}</strong></div>}
                          <div>Recorded discount: <strong>{currency(item.application.discount_amount_cents, item.application.currency)}</strong></div>
                          <div>Recorded final amount: <strong>{currency(item.application.final_amount_cents, item.application.currency)}</strong></div>
                          <div>Payment method: <strong>{item.application.payment_method || "Not recorded"}</strong></div>
                          <div>Payment received: <strong>{item.application.payment_received_at || "Not recorded"}</strong></div>
                          <div>Outstanding balance: <strong>Not tracked in this record</strong></div>
                        </dl>
                      : <p className="mt-2 text-sm text-zinc-500">No linked payment application.</p>}
                  </article>
                ))}</div>}
              <p className="mt-4 text-xs text-zinc-500">Retroactive voucher corrections preserve an audit trail and create a separate refund-required alert. Shared/couples transactions remain protected from individual edits.</p>
            </section>
          </>
        )}
      </div>
    </main>
  );
}
