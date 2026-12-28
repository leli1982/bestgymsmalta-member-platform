"use client";
import { voucherExtensionLabel } from "@/lib/voucherDurationCore";

import { formatEuropeanDate, formatEuropeanDateTime } from "@/lib/europeanDate";

import EuropeanDateInput from "@/components/ui/EuropeanDateInput";
import MemberBanWarning from "@/components/staff/MemberBanWarning";
import type { MemberBanMatch } from "@/lib/memberBanTypes";
import StaffVoucherSelect from "@/components/staff/StaffVoucherSelect";
import StaffVoucherApprovalStatus from "@/components/staff/StaffVoucherApprovalStatus";
import type { VoucherApprovalStatus } from "@/lib/voucherApprovalCore";
import { calculateMembershipExpiry } from "@/lib/membershipEnrollmentCore";
import type { MembershipDurationKey } from "@/lib/membershipSettingsCore";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  BadgeCheck,
  Barcode,
  ContactRound,
  CreditCard,
  HeartHandshake,
  Loader2,
  Printer,
  Save,
  UserRound,
  X,
} from "lucide-react";

type Participant = {
  id: string;
  updatedAt: string;
  participantOrder: number;
  existingMemberId: string | null;
  matchedMemberId: string | null;
  identityMatchState: string;
  duplicateContactWarning: boolean;
  under18AtSubmission: boolean;
  firstName: string;
  lastName: string;
  addressLine1: string;
  addressLine2: string;
  town: string;
  postcode: string;
  idNumber: string;
  dateOfBirth: string;
  previousExpiryDate?: string;
  phone: string;
  email: string;
  nextOfKin: string;
  guardianName: string;
  guardianIdNumber: string;
  guardianRelationship: string;
  guardianPhone: string;
  guardianEmail: string;
  guardianAddress: string;
  idVerified: boolean;
  studentEligibilityVerified: boolean;
  guardianPresentVerified: boolean;
  guardianCosignVerified: boolean;
  hasPhoto: boolean;
  photoUrl: string | null;
  applicationPhotoUrl: string | null;
  matchedMemberPhotoUrl: string | null;
  matchedMemberNumber: string | null;
  matchedMemberName: string | null;
  matchedMemberStatus: string | null;
  matchedMembershipExpiry: string | null;
  reservedBarcode: string | null;
  currentBarcode: string | null;
  currentCredentialBarcode: string | null;
  cardVerified: boolean;
  renewalCardAction: string | null;
  scannedBarcode: string | null;
};

type Application = {
  id: string;
  reference: string;
  kind: "new" | "renewal";
  source: "staff" | "tablet" | "offline_staff";
  status: string;
  membershipType: string;
  durationKey: string;
  startDate: string;
  expiryDate: string;
  enrollmentGymId: string;
  enrollmentGymName: string;
  submittedAt: string | null;
  paymentReceivedAt: string | null;
  updatedAt: string;
  paymentReceipt?: { id:string; receivedAt:string; paymentMethod:string; paymentOtherText:string|null; staffName:string; basePriceCents:number; discountAmountCents:number; finalAmountCents:number; voucherCode:string|null; reimbursementCents:number; extensionMonths:number; extensionDays:number; expiryDate:string; printedAt:string|null; signedAt:string|null } | null;
  activatedAt: string | null;
  basePriceCents: number | null;
  currency: string;
  priceCatalogVersionId: string | null;
  declarationSnapshot: unknown;
  sameAddressVerified: boolean;
  reviewedBySystemUserId: string | null;
  printConfirmedAt: string | null;
  participants: Participant[];
  banMatches?:MemberBanMatch[];
};

type PricePreview = {
  membershipType: string;
  durationKey: string;
  basePriceCents: number;
  currency: string;
  priceCatalogVersionId: string;
  source: "saved" | "current";
};

type Props = {
  applicationId: string;
  onClose: () => void;
  onChanged: () => void | Promise<void>;
  completionMode?: boolean;
};

const DURATION_OPTIONS = [
  ["1_week", "1 week"],
  ["2_weeks", "2 weeks"],
  ["1_month", "1 month"],
  ["3_months", "3 months"],
  ["6_months", "6 months"],
  ["1_year", "1 year"],
];

function editableSnapshot(application: Application) {
  return {
    action: "save_review",
    membershipType: application.membershipType,
    durationKey: application.durationKey,
    startDate: application.startDate,
    expiryDate: application.expiryDate,
    sameAddressVerified: application.sameAddressVerified,
    participants: application.participants.map((participant) => ({
      id: participant.id,
      participantOrder: participant.participantOrder,
      firstName: participant.firstName,
      lastName: participant.lastName,
      addressLine1: participant.addressLine1,
      addressLine2: participant.addressLine2,
      town: participant.town,
      postcode: participant.postcode,
      idNumber: participant.idNumber,
      dateOfBirth: participant.dateOfBirth,
      phone: participant.phone,
      email: participant.email,
      nextOfKin: participant.nextOfKin,
      idVerified: participant.idVerified,
      studentEligibilityVerified: participant.studentEligibilityVerified,
      guardianPresentVerified: participant.guardianPresentVerified,
      guardianCosignVerified: participant.guardianCosignVerified,
    })),
  };
}

function formatMalta(value: string | null) {
  return formatEuropeanDateTime(value);
}

function formatMoney(cents: number | null, currency: string) {
  if (cents == null) return "—";
  return new Intl.NumberFormat("en-MT", {
    style: "currency",
    currency: currency || "EUR",
  }).format(cents / 100);
}

function declarationEntries(snapshot: unknown) {
  if (!snapshot || typeof snapshot !== "object" || Array.isArray(snapshot)) return [];
  return Object.entries(snapshot as Record<string, unknown>).map(([key, value]) => {
    const item =
      value && typeof value === "object" && !Array.isArray(value)
        ? (value as Record<string, unknown>)
        : {};
    return {
      key,
      versionNo: String(item.versionNo ?? "—"),
      body: String(item.body ?? ""),
    };
  });
}

export default function StaffMembershipReviewModal({
  applicationId,
  onClose,
  onChanged,
}: Props) {
  const [application, setApplication] = useState<Application | null>(null);
  const [form, setForm] = useState<ReturnType<typeof editableSnapshot> | null>(null);
  const [original, setOriginal] = useState("");
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [acting, setActing] = useState(false);
  const [banReviewBusy,setBanReviewBusy]=useState(false);
  const [banReviewError,setBanReviewError]=useState("");
  const [error, setError] = useState("");
  const [scanParticipantId, setScanParticipantId] = useState<string | null>(null);
  const [barcodeValue, setBarcodeValue] = useState("");
  const [manualEntry, setManualEntry] = useState(false);
  const [paymentPrompt, setPaymentPrompt] = useState(false);
  const [paymentRecoveryRequired, setPaymentRecoveryRequired] = useState(false);
  const [signedFormConfirmed,setSignedFormConfirmed] = useState(false);
  const [guardianSignedIds,setGuardianSignedIds] = useState<string[]>([]);
  const [staffName, setStaffName] = useState("");
  const [paymentMethod, setPaymentMethod] = useState<"cash" | "card" | "other" | "">("");
  const [paymentOtherText, setPaymentOtherText] = useState("");
  const [discountCode, setDiscountCode] = useState("");
  const [pricePreview, setPricePreview] = useState<(PricePreview & { snapshotKey: string }) | null>(null);
  const [pricePreviewError, setPricePreviewError] = useState<{ key: string; message: string } | null>(null);
  const [discountPreview, setDiscountPreview] = useState<{
    code: string;
    percentage: number;
    fixedPriceCents?: number | null;
    basePriceCents: number;
    discountAmountCents: number;
    finalAmountCents: number;
    currency: string;
    requiresVerification?: boolean;
    approvalStatus?: VoucherApprovalStatus;
    extensionMonths?: number;
    extensionDays?: number;
    extendedExpiryDate?: string | null;
    voucherQuote?: unknown;
  } | null>(null);
  const [rejectOpen, setRejectOpen] = useState(false);
  const [rejectReason, setRejectReason] = useState("");
  const [activeConfirmation, setActiveConfirmation] = useState<{ activatedAt: string; expiryDate?: string; extensionMonths?: number; extensionDays?: number } | null>(null);
  const barcodeRef = useRef<HTMLInputElement>(null);

  const detailRequestSequence = useRef(0);
  const loadDetail = useCallback(async () => {
    const sequence = ++detailRequestSequence.current;
    const response = await fetch(
      `/api/system/members/applications/${encodeURIComponent(applicationId)}`,
      { cache: "no-store", credentials: "same-origin" }
    );
    const data = await response.json();
    if (!response.ok) {
      throw new Error(data.error || "Could not load membership application.");
    }
    if (sequence !== detailRequestSequence.current) return;
    const next = data.application as Application;
    const snapshot = editableSnapshot(next);
    setApplication(next);
    setPaymentRecoveryRequired(false);
    setForm(snapshot);
    setOriginal(JSON.stringify(snapshot));
    return next;
  }, [applicationId]);

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    loadDetail()
      .catch((requestError) => {
        if (!cancelled) {
          setError(
            requestError instanceof Error
              ? requestError.message
              : "Could not load membership application."
          );
        }
      })
      .finally(() => {
        if (!cancelled) setLoading(false);
      });
    return () => {
      cancelled = true;
    };
  }, [loadDetail]);

  useEffect(() => {
    if (scanParticipantId) barcodeRef.current?.focus();
  }, [scanParticipantId, manualEntry]);

  const paidPending = application?.status === "paid_pending_signature";
  const legacyOffline = application?.source === "offline_staff";
  const dirty = Boolean(form && original && JSON.stringify(form) !== original);
  const priceSelectionKey = form ? form.membershipType + ":" + form.durationKey : "";
  const priceSnapshotKey = application
    ? String(application.priceCatalogVersionId || "") + ":" + String(application.basePriceCents ?? "")
    : "";
  const priceReady = Boolean(
    form && application && pricePreview &&
    pricePreview.membershipType === form.membershipType &&
    pricePreview.durationKey === form.durationKey &&
    pricePreview.snapshotKey === priceSnapshotKey
  );
  const quotedBaseCents = priceReady ? pricePreview!.basePriceCents : null;
  const displayedPriceError = pricePreviewError?.key === priceSelectionKey
    ? pricePreviewError.message : "";

  // A changed selection previews the published scoped price; unchanged choices
  // preserve the saved historical price. Stale responses must never authorize
  // payment or put an old amount back on the screen.
  useEffect(() => {
    if (!application || !form || application.status === "paid_pending_signature" || application.status === "activated") return;
    const controller = new AbortController();
    const selectionKey = form.membershipType + ":" + form.durationKey;
    const snapshotKey = String(application.priceCatalogVersionId || "") + ":" +
      String(application.basePriceCents ?? "");
    setPricePreview(null);
    setPricePreviewError(null);
    void (async () => {
      try {
        const query = new URLSearchParams({
          membershipType: form.membershipType,
          durationKey: form.durationKey,
        });
        const response = await fetch(
          `/api/system/members/applications/${encodeURIComponent(applicationId)}/price-preview?${query}`,
          { cache: "no-store", credentials: "same-origin", signal: controller.signal },
        );
        const data = await response.json();
        if (!response.ok) throw new Error(data.error || "Could not confirm the membership price.");
        if (data.membershipType !== form.membershipType ||
            data.durationKey !== form.durationKey ||
            !Number.isSafeInteger(data.basePriceCents) || data.basePriceCents < 0 ||
            typeof data.currency !== "string" || !data.priceCatalogVersionId) {
          throw new Error("An invalid price was returned. Do not take payment.");
        }
        if (!controller.signal.aborted) setPricePreview({ ...data, snapshotKey });
      } catch (caught) {
        if (!controller.signal.aborted) setPricePreviewError({
          key: selectionKey,
          message: caught instanceof Error ? caught.message : "Could not confirm the membership price.",
        });
      }
    })();
    return () => controller.abort();
  }, [
    applicationId, application?.id, application?.status, application?.basePriceCents,
    application?.priceCatalogVersionId, form?.membershipType, form?.durationKey,
  ]);
  const needsReview = Boolean(
    application?.source === "tablet" && !application.reviewedBySystemUserId
  );

  useEffect(() => {
    const refreshAfterPrint = () => {
      // An in-progress review must not be overwritten when Staff returns to this tab.
      if (!dirty && !acting && !saving) void loadDetail().catch(() => {});
    };
    window.addEventListener("focus", refreshAfterPrint);
    return () => window.removeEventListener("focus", refreshAfterPrint);
  }, [loadDetail, dirty, acting, saving]);

  useEffect(() => {
    if (typeof BroadcastChannel === "undefined") return;
    const channel = new BroadcastChannel("bgm-membership-print");
    channel.onmessage = (event: MessageEvent) => {
      if (
        event.data?.type !== "print-confirmed" ||
        event.data?.applicationId !== applicationId
      ) return;
      // Avoid overwriting changes being made in the review tab.
      if (!dirty && !acting && !saving) {
        void loadDetail().catch((requestError) => {
          setError(
            requestError instanceof Error
              ? requestError.message
              : "Could not refresh the membership print status."
          );
        });
      }
    };
    return () => channel.close();
  }, [applicationId, loadDetail, dirty, acting, saving]);

  const reviewReady = useMemo(() => {
    if (!application || !form) return false;
    return (
      application.participants.length > 0 &&
      application.participants.every((participant, index) => {
        const fields = form.participants[index];
        if (!fields?.firstName.trim() || !fields.lastName.trim() || !fields.idVerified) return false;
        if (form.membershipType === "student" && !fields.studentEligibilityVerified) return false;
        if (
          (participant.identityMatchState === "expired_inactive" || participant.identityMatchState === "active") &&
          participant.matchedMemberId &&
          !participant.existingMemberId
        ) return false;
        return true;
      }) &&
      (form.membershipType !== "couples" || form.sameAddressVerified)
    );
  }, [application, form]);

  // Legacy offline review retains its existing signed-paper workflow. Online
  // payment requires guardian presence, with co-signature after the paid print.
  const guardianSignoffReady = Boolean(application && form && application.participants.every((participant, index) =>
    !participant.under18AtSubmission ||
    (form.participants[index]?.guardianPresentVerified && form.participants[index]?.guardianCosignVerified)
  ));

  const guardianPaymentReady = Boolean(application && form && application.participants.every((participant,index)=> !participant.under18AtSubmission || Boolean(form.participants[index]?.guardianPresentVerified)));
  const allReady = useMemo(() => {
    if (!application || !form) return false;
    const participantReady = application.participants.every((participant, index) => {
      const fields = form.participants[index];
      if (!fields?.firstName.trim() || !fields.lastName.trim()) return false;
      if (!fields.idVerified) return false;
      if (form.membershipType === "student" && !fields.studentEligibilityVerified) {
        return false;
      }
      const cardReady = participant.existingMemberId
        ? participant.cardVerified
        : Boolean(participant.reservedBarcode);
      return cardReady;
    });

    return (
      participantReady &&
      (form.membershipType !== "couples" || form.sameAddressVerified)
    );
  }, [application, form]);

  function updateApplicationField(
    field: "membershipType" | "durationKey" | "startDate" | "expiryDate",
    value: string
  ) {
    setForm((current) => {
      if (!current) return current;
      if (field === "durationKey") {
        let expiryDate = current.expiryDate;
        try {
          expiryDate = calculateMembershipExpiry(current.startDate, value as MembershipDurationKey);
        } catch {
          // Keep invalid dates visible for existing server-side validation.
        }
        return { ...current, durationKey: value, expiryDate };
      }
      return { ...current, [field]: value };
    });
    if (field === "durationKey" || field === "membershipType") {
      // Voucher previews are tied to the previously saved price snapshot.
      setDiscountPreview(null);
    }
  }

  function updateParticipant(
    index: number,
    field: keyof ReturnType<typeof editableSnapshot>["participants"][number],
    value: string | boolean
  ) {
    if (field === "id" || field === "participantOrder") return;
    setForm((current) => {
      if (!current) return current;
      const participants = [...current.participants];
      participants[index] = { ...participants[index], [field]: value };
      return { ...current, participants };
    });
  }

  async function saveReviewIfDirty() {
    if(application?.banMatches?.length) return false;
    if (!form || !dirty) return true;
    if (needsReview) {
      setError("Confirm the online application review before proceeding to completion.");
      return false;
    }
    setSaving(true);
    setError("");
    try {
      const response = await fetch(
        `/api/system/members/applications/${encodeURIComponent(applicationId)}`,
        {
          method: "PATCH",
          credentials: "same-origin",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ ...form, action: "save_review" }),
        }
      );
      const data = await response.json();
      if (!response.ok) throw new Error(data.error || "Could not save membership review.");
      const latest=await loadDetail();
      await onChanged();
      return Boolean(latest&&!latest.banMatches?.length);
    } catch (requestError) {
      setError(
        requestError instanceof Error
          ? requestError.message
          : "Could not save membership review."
      );
      return false;
    } finally {
      setSaving(false);
    }
  }

  async function requestClose() {
    if (acting || saving) return;
    if (needsReview) {
      if (
        dirty &&
        !window.confirm(
          "Close without confirming the review? Unsaved edits will be discarded; this application will remain in REVIEW."
        )
      ) return;
      onClose();
      return;
    }
    if (!(await saveReviewIfDirty())) return;
    onClose();
  }

  async function confirmReview() {
    if (!form || !needsReview || !reviewReady || acting || saving) return;
    setSaving(true);
    setError("");
    try {
      const response = await fetch(
        `/api/system/members/applications/${encodeURIComponent(applicationId)}`,
        {
          method: "PATCH",
          credentials: "same-origin",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ ...form, action: "save_review" }),
        }
      );
      const data = await response.json();
      if (!response.ok) throw new Error(data.error || "Could not confirm membership review.");
      await loadDetail();
      await onChanged();
    } catch (requestError) {
      setError(
        requestError instanceof Error ? requestError.message : "Could not confirm membership review."
      );
    } finally {
      setSaving(false);
    }
  }

  async function reuseExistingMember(applicationMemberId: string) {
    if (
      needsReview &&
      dirty &&
      !window.confirm(
        "Match this existing member now? Unsaved review edits will be discarded so identity and verification can be checked again."
      )
    ) return;
    if (!needsReview && !(await saveReviewIfDirty())) return;
    setActing(true);
    setError("");
    try {
      const response = await fetch(
        `/api/system/members/applications/${encodeURIComponent(applicationId)}`,
        {
          method: "PATCH",
          credentials: "same-origin",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            action: "reuse_existing_member",
            applicationMemberId,
          }),
        }
      );
      const data = await response.json();
      if (!response.ok) throw new Error(data.error || "Could not confirm renewal.");
      await loadDetail();
      await onChanged();
    } catch (requestError) {
      setError(
        requestError instanceof Error
          ? requestError.message
          : "Could not confirm renewal."
      );
    } finally {
      setActing(false);
    }
  }

  async function rejectApplication() {
    if (!rejectReason.trim()) {
      setError("A rejection reason is required.");
      return;
    }
    setActing(true);
    setError("");
    try {
      const response = await fetch(
        `/api/system/members/applications/${encodeURIComponent(applicationId)}`,
        {
          method: "PATCH",
          credentials: "same-origin",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            action: "reject_application",
            reason: rejectReason.trim(),
          }),
        }
      );
      const data = await response.json();
      if (!response.ok) throw new Error(data.error || "Could not reject application.");
      await onChanged();
      onClose();
    } catch (requestError) {
      setError(
        requestError instanceof Error
          ? requestError.message
          : "Could not reject application."
      );
    } finally {
      setActing(false);
    }
  }

  function openScan(participantId?: string) {
    if (!application || needsReview) return;
    const target =
      participantId ||
      application.participants.find((participant) =>
        participant.existingMemberId
          ? !participant.cardVerified
          : !participant.reservedBarcode
      )?.id ||
      application.participants[0]?.id;
    setScanParticipantId(target || null);
    setBarcodeValue("");
    setManualEntry(false);
    setError("");
  }

  async function submitCard(event?: React.FormEvent) {
    event?.preventDefault();
    if (!scanParticipantId || !barcodeValue.trim()) return;
    if (!(await saveReviewIfDirty())) return;
    setActing(true);
    setError("");
    try {
      const response = await fetch("/api/system/members/card/assign", {
        method: "POST",
        credentials: "same-origin",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          applicationMemberId: scanParticipantId,
          barcode: barcodeValue.trim(),
        }),
      });
      const data = await response.json();
      if (!response.ok) {
        if (response.status === 409) {
          throw new Error(
            data.error || "Card conflict: that card is already assigned or reserved."
          );
        }
        throw new Error(data.error || "Could not assign card.");
      }
      await loadDetail();
      await onChanged();
      setBarcodeValue("");
      setScanParticipantId(null);
    } catch (requestError) {
      setError(
        requestError instanceof Error ? requestError.message : "Could not assign card."
      );
    } finally {
      setActing(false);
    }
  }

  async function openPrint() {
    if (needsReview) {
      setError("Confirm the online application review before printing.");
      return;
    }
    if (!(await saveReviewIfDirty())) return;
    window.open(
      `/staff/applications/${encodeURIComponent(applicationId)}/print`,
      "_blank",
      "noopener,noreferrer"
    );
  }

  async function applyDiscountCode() {
    if (!discountCode.trim()) {
      setDiscountPreview(null);
      setError("");
      return;
    }
    if (!priceReady) {
      setError("Confirm the updated membership price before applying a discount code.");
      return;
    }
    if (!(await saveReviewIfDirty())) return;
    setActing(true);
    setError("");
    try {
      const response = await fetch(
        `/api/system/members/applications/${encodeURIComponent(applicationId)}/discount`,
        {
          method: "POST",
          credentials: "same-origin",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ code: discountCode.trim() }),
        }
      );
      const data = await response.json();
      if (!response.ok) throw new Error(data.error || "Discount code is unavailable.");
      setDiscountCode(data.code || discountCode.trim().toUpperCase());
      setDiscountPreview(data);
    } catch (requestError) {
      setDiscountPreview(null);
      setError(
        requestError instanceof Error
          ? requestError.message
          : "Could not validate the discount code."
      );
    } finally {
      setActing(false);
    }
  }

  async function openPaymentPrompt() {
    if (paymentRecoveryRequired) return;
    if (!(await saveReviewIfDirty())) return;
    // Recheck immediately before the payment prompt, including a ban added after opening the application.
    try {const current=await loadDetail();if(!current||current.banMatches?.length) return;}catch {setError("Could not verify current membership eligibility. Do not collect payment.");return;}
    if (dirty) { setDiscountPreview(null); setDiscountCode(""); }
    setError("");
    setPaymentPrompt(true);
  }

  async function activateMembership(event: React.FormEvent) {
    event.preventDefault();
    if (paymentRecoveryRequired || acting) return;
    if (needsReview) {
      setError("Confirm the online application review before taking payment.");
      return;
    }
    if (legacyOffline && !application?.printConfirmedAt) {
      setError("Print and confirm the membership form before taking payment.");
      return;
    }
    if (!priceReady) {
      setError("The selected membership price is not confirmed. Do not take payment until it updates.");
      return;
    }
    if (!allReady || !staffName.trim() || !paymentMethod) return;
    if (legacyOffline ? !guardianSignoffReady : !guardianPaymentReady) {
      setError(legacyOffline ? "Confirm guardian attendance and signature on the printed form before taking payment." : "Confirm guardian attendance before taking payment.");
      return;
    }
    if (paymentMethod === "other" && !paymentOtherText.trim()) return;
    if (discountPreview?.requiresVerification && discountPreview.approvalStatus !== "approved") {
      setError("Super Admin approval is required before accepting payment.");
      return;
    }
    if (discountCode.trim() && !discountPreview) {
      setError("Apply the discount code before confirming payment.");
      return;
    }
    if (!legacyOffline && dirty) {
      setPaymentPrompt(false);
      setError("Save and review the changed membership details before taking payment.");
      return;
    }
    if (legacyOffline && !(await saveReviewIfDirty())) return;
    setActing(true);
    setError("");
    let printWindow: Window | null = null;
    if (!legacyOffline) {
      // Reserve a tab for the user gesture before the payment network call.
      // A blocked tab never prevents durable payment or manual reprinting.
      printWindow = window.open("about:blank", "_blank");
      if (printWindow) printWindow.opener = null;
    }
    try {
      // A saved review may reprice when a new catalog is published mid-flow.
      // Require staff to review any resulting change before recording payment.
      const query = new URLSearchParams({
        membershipType: form!.membershipType, durationKey: form!.durationKey,
      });
      const confirmation = await fetch(
        `/api/system/members/applications/${encodeURIComponent(applicationId)}/price-preview?${query}`,
        { cache: "no-store", credentials: "same-origin" },
      );
      const confirmed = await confirmation.json();
      if (!confirmation.ok || !Number.isSafeInteger(confirmed.basePriceCents)) {
        throw new Error(confirmed.error || "Could not reconfirm the payment amount.");
      }
      if (confirmed.basePriceCents !== quotedBaseCents) {
        await loadDetail();
        throw new Error("The membership price has changed. Review the new total before confirming payment.");
      }
      const response = await fetch(legacyOffline ? "/api/system/members/enroll" : `/api/system/members/applications/${encodeURIComponent(applicationId)}/payment`, {
        method: "POST",
        credentials: "same-origin",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          ...(legacyOffline ? { action: "activate", applicationId } : { action: "record_payment", expectedUpdatedAt: application!.updatedAt,
            expectedFinalAmountCents: discountPreview?.finalAmountCents ?? quotedBaseCents,
            expectedParticipants: application!.participants.map(p=>({id:p.id,updatedAt:p.updatedAt,reservedBarcode:p.reservedBarcode,currentBarcode:p.currentCredentialBarcode})) }),
          paymentMethod,
          paymentOtherText: paymentMethod === "other" ? paymentOtherText.trim() : "",
          staffName: staffName.trim(),
          discountCode: discountCode.trim(),
          voucherQuote: discountPreview?.voucherQuote,
        }),
      });
      const data = await response.json();
      if (!response.ok) throw new Error(data.error || "Could not record membership payment.");
      if (!legacyOffline) {
        const receipt = data.result;
        if (!receipt?.receiptId) throw new Error("Payment status could not be confirmed. Reload the application before accepting payment again.");
        setApplication(current=>current ? {...current,status:receipt.status,paymentReceivedAt:receipt.paymentReceivedAt,expiryDate:receipt.expiryDate} : current);
        setPaymentPrompt(false);
        setSignedFormConfirmed(false);
        setGuardianSignedIds([]);
        if (printWindow && !printWindow.closed) printWindow.location.href = `/staff/applications/${encodeURIComponent(applicationId)}/print?autoprint=1`;
        await loadDetail();
        await onChanged();
        return;
      }
      const activatedAt = new Date().toISOString();
      setActiveConfirmation({ activatedAt, expiryDate: data.activation?.expiryDate, extensionMonths: data.activation?.voucherExtensionMonths, extensionDays: data.activation?.voucherExtensionDays });
      setPaymentPrompt(false);
      await onChanged();
      // Keep the activation confirmation open until staff finish or print the updated form.
    } catch (requestError) {
      try { if (printWindow && !printWindow.closed && printWindow.location.href === "about:blank") printWindow.close(); } catch { /* Leave a navigated print tab intact. */ }
      if (!legacyOffline) {
        setPaymentPrompt(false);
        setPaymentRecoveryRequired(true);
      }
      await loadDetail().catch(()=>{});
      setError(requestError instanceof Error ? requestError.message : "Could not confirm payment status. Reload before accepting payment again.");
    } finally {
      setActing(false);
    }
  }

  async function confirmSignedAndActivate() {
    const receipt=application?.paymentReceipt;
    if (!receipt?.printedAt || !signedFormConfirmed || !staffName.trim() || acting) return;
    const required=application!.participants.filter(p=>p.under18AtSubmission).map(p=>p.id);
    if (!required.every(id=>guardianSignedIds.includes(id))) return;
    setActing(true); setError("");
    try {
      const response=await fetch(`/api/system/members/applications/${encodeURIComponent(applicationId)}/payment`,{
        method:"POST",credentials:"same-origin",headers:{"Content-Type":"application/json"},
        body:JSON.stringify({action:"activate_signed",receiptId:receipt.id,staffName:staffName.trim(),signedFormConfirmed:true,guardianSignedParticipantIds:guardianSignedIds}),
      });
      const data=await response.json();
      if (!response.ok) throw new Error(data.error || "Could not activate signed membership.");
      setActiveConfirmation({activatedAt:new Date().toISOString(),expiryDate:data.result?.expiryDate,extensionMonths:data.result?.voucherExtensionMonths,extensionDays:data.result?.voucherExtensionDays});
      await onChanged();
    } catch (caught) {
      await loadDetail().catch(()=>{});
      setError(caught instanceof Error ? caught.message : "Could not confirm activation. Reload before retrying.");
    } finally {setActing(false);}
  }

  async function decideBan(match:MemberBanMatch,decision:"same_person"|"different_person") {
    if(banReviewBusy||!match.participantId||!match.revision) return;
    if(decision==="different_person"&&match.hardMatch) return;
    setBanReviewBusy(true);setBanReviewError("");
    try {
      const response=await fetch("/api/system/members/applications/"+encodeURIComponent(applicationId)+"/ban-review",{
        method:"POST",credentials:"same-origin",headers:{"Content-Type":"application/json"},
        body:JSON.stringify({banId:match.banId,participantId:match.participantId,decision,revision:match.revision}),
      });
      const data=await response.json();
      if(!response.ok||data.ok!==true) throw new Error(data.error||"Could not confirm the ban review.");
      await onChanged();
      if(data.declined&&!data.paymentReviewRequired){onClose();return;}
      await loadDetail();
      if(data.paymentReviewRequired) setBanReviewError("Declined. Do not activate or alter payment. Contact management.");
    } catch(caught) {setBanReviewError(caught instanceof Error?caught.message:"Could not confirm ban review. Reload the application.");}
    finally{setBanReviewBusy(false);}
  }

  const pendingBan=application?.banMatches?.[0];
  if(pendingBan&&!activeConfirmation) return <MemberBanWarning key={pendingBan.banId+":"+pendingBan.participantId}
    match={pendingBan} busy={banReviewBusy} error={banReviewError}
    paymentRecorded={Boolean(application?.paymentReceivedAt||application?.source==="offline_staff"||paidPending)}
    onDecision={decision=>void decideBan(pendingBan,decision)} onClose={onClose}/>;

  if (activeConfirmation) {
    const primary = application?.participants[0];
    return (
      <div
        className="fixed inset-0 z-[60] flex items-center justify-center bg-black/50 p-4"
        role="dialog"
        aria-modal="true"
      >
        <div className="w-full max-w-xl rounded-3xl bg-white p-8 text-center shadow-2xl">
          <span className="mx-auto flex h-20 w-20 items-center justify-center rounded-full bg-emerald-100 text-emerald-700">
            <BadgeCheck className="h-11 w-11" />
          </span>
          <p className="mt-5 text-xs font-black uppercase tracking-[0.2em] text-emerald-600">
            Payment received
          </p>
          <h2 className="mt-2 text-3xl font-black text-zinc-950">MEMBERSHIP ACTIVE</h2>
          <p className="mt-3 text-lg font-bold text-zinc-700">
            {primary
              ? `${primary.firstName} ${primary.lastName}`
              : application?.reference}
          </p>
          <p className="mt-4 text-sm font-semibold text-zinc-500">
            {formatMalta(activeConfirmation.activatedAt)}
          </p>
          
          {Boolean(activeConfirmation.extensionMonths || activeConfirmation.extensionDays) && (
            <div className="mt-4 rounded-xl bg-emerald-50 p-4 text-sm font-bold text-emerald-900">
              {voucherExtensionLabel(activeConfirmation.extensionMonths, activeConfirmation.extensionDays)} · New expiry: {formatEuropeanDate(activeConfirmation.expiryDate || "")}
              {legacyOffline && <button type="button" onClick={() => window.open(`/staff/applications/${encodeURIComponent(applicationId)}/print`, "_blank", "noopener,noreferrer")} className="mt-3 block w-full rounded-lg border border-emerald-300 bg-white px-3 py-2">Print updated membership form</button>}
            </div>
          )}
          <button type="button" onClick={onClose} className="mt-4 w-full rounded-xl border border-zinc-300 bg-white px-4 py-3 font-black text-zinc-800">FINISH</button>
        </div>
      </div>
    );
  }

  if (paymentRecoveryRequired) return <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4" role="dialog" aria-modal="true"><div className="w-full max-w-lg rounded-3xl bg-white p-6"><h2 className="text-xl font-black text-amber-900">Confirm payment status</h2><p className="mt-3 text-sm font-bold">The payment result could not be verified. Do not collect another payment. Reload the application to recover its current status.</p>{error && <p role="alert" className="mt-3 text-sm text-red-800">{error}</p>}<button type="button" onClick={()=>void loadDetail().catch(e=>setError(String(e.message||e)))} className="mt-4 w-full rounded-xl bg-[#ffb400] p-3 font-black">RELOAD PAYMENT STATUS</button><button type="button" onClick={onClose} className="mt-2 w-full rounded-xl border p-3 font-bold">CLOSE</button></div></div>;

  if (application && (paidPending || application.status==="activated")) {
    const receipt=application.paymentReceipt;
    const requiredGuardians=application.participants.filter(p=>p.under18AtSubmission);
    const alreadyActive=application.status==="activated";
    return <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4" role="dialog" aria-modal="true">
      <div className="max-h-[96vh] w-full max-w-2xl overflow-auto rounded-3xl bg-white p-6 shadow-2xl">
        <div className="flex items-start justify-between gap-3">
          <div><p className="text-xs font-black text-[#ffb400]">{application.reference}</p><h2 className="mt-1 text-2xl font-black">{alreadyActive?"MEMBERSHIP ACTIVE":"PAID — AWAITING SIGNATURE"}</h2><p className="mt-2 text-sm font-bold">{application.participants.map(p=>p.firstName+" "+p.lastName).join(" & ")}</p></div>
          <button type="button" aria-label="Close review" onClick={onClose} disabled={acting} className="rounded-xl border p-2"><X className="h-5 w-5"/></button>
        </div>
        {alreadyActive ? <button type="button" onClick={onClose} className="mt-5 w-full rounded-xl bg-[#ffb400] p-3 font-black">FINISH</button> : receipt ? <>
          <div className="mt-5 grid gap-2 sm:grid-cols-2">
            <Summary label="Payment recorded" value={formatMoney(receipt.finalAmountCents,application.currency)}/>
            <Summary label="Payment method" value={receipt.paymentMethod==="other"?receipt.paymentOtherText || "Other":receipt.paymentMethod.toUpperCase()}/>
            <Summary label="Received" value={formatMalta(receipt.receivedAt)}/>
            <Summary label="Expiry date" value={formatEuropeanDate(receipt.expiryDate)}/>
            {receipt.voucherCode && <Summary label="Voucher" value={receipt.voucherCode}/>}
            {Boolean(receipt.extensionMonths||receipt.extensionDays) && <Summary label="Voucher extension" value={voucherExtensionLabel(receipt.extensionMonths,receipt.extensionDays)}/>}
          </div>
          <p className="mt-4 rounded-xl bg-emerald-50 p-3 text-sm font-bold text-emerald-900">Payment is recorded. Do not collect it again. The membership is not activated until the paid form has been signed and confirmed.</p>
          <button type="button" onClick={()=>window.open(`/staff/applications/${encodeURIComponent(applicationId)}/print`,"_blank","noopener,noreferrer")} disabled={acting} className="mt-4 flex w-full items-center justify-center gap-2 rounded-xl border-2 border-zinc-900 !bg-white p-3 font-black !text-zinc-950 hover:!bg-zinc-100 disabled:opacity-50"><Printer className="h-5 w-5"/>{receipt.printedAt?"REPRINT PAID FORM":"PRINT PAID FORM"}</button>
          {!receipt.printedAt ? <p className="mt-3 text-sm font-bold text-amber-800">Print the paid form and confirm printing in the print window. Then return here to confirm signatures.</p> : <div className="mt-4 space-y-3">
            <p className="text-sm font-bold text-emerald-700">Paid form printed ✓</p>
            <Check label="I confirm the paid form has been signed by the member(s) and staff." checked={signedFormConfirmed} onChange={setSignedFormConfirmed}/>
            {requiredGuardians.map(p=><Check key={p.id} label={`Guardian co-signature confirmed for ${p.firstName} ${p.lastName}`} checked={guardianSignedIds.includes(p.id)} onChange={checked=>setGuardianSignedIds(ids=>checked?[...ids,p.id]:ids.filter(id=>id!==p.id))}/>)}
            <input value={staffName} onChange={e=>setStaffName(e.target.value)} placeholder="Activation Staff Name" className="w-full rounded-xl border border-zinc-300 !bg-white p-3 font-bold !text-zinc-950 placeholder:!text-zinc-500 caret-zinc-950"/>
            <button type="button" onClick={()=>void confirmSignedAndActivate()} disabled={acting||!signedFormConfirmed||!staffName.trim()||!requiredGuardians.every(p=>guardianSignedIds.includes(p.id))} className="w-full rounded-xl bg-emerald-700 p-4 font-black text-white disabled:opacity-40">{acting?"ACTIVATING…":"SIGN CONFIRMED & ACTIVATE MEMBERSHIP"}</button>
          </div>}
          <button type="button" disabled={acting} onClick={()=>void loadDetail().catch(e=>setError(String(e.message||e)))} className="mt-3 w-full rounded-xl border border-zinc-300 !bg-white p-2 text-sm font-bold !text-zinc-950">Refresh payment status</button>
        </> : <><p className="mt-4 font-bold text-amber-800">Payment is already recorded. Refresh this application to recover its receipt. Do not take payment again.</p><button type="button" onClick={()=>void loadDetail().catch(e=>setError(String(e.message||e)))} className="mt-3 w-full rounded-xl border !bg-white p-3 font-bold !text-zinc-950">REFRESH PAYMENT STATUS</button></>}
        {error && <p role="alert" aria-live="assertive" className="mt-4 rounded-xl border border-red-500 bg-red-50 p-3 font-bold text-red-800">{error}</p>}
      </div>
    </div>;
  }

  return (
    <div
      className="fixed inset-0 z-50 flex items-end justify-center bg-black/50 sm:items-center sm:p-5"
      role="dialog"
      aria-modal="true"
    >
      <div className="max-h-[96vh] w-full overflow-auto rounded-t-3xl bg-[#f6f6f6] shadow-2xl sm:max-w-5xl sm:rounded-3xl">
        <div className="sticky top-0 z-10 flex items-center justify-between border-b border-zinc-200 bg-white/95 px-5 py-4 backdrop-blur sm:px-6">
          <div className="min-w-0">
            <p className="truncate text-xs font-black uppercase tracking-[0.16em] text-[#ffb400]">
              {application?.reference || "Membership application"}
            </p>
            <h2 className="truncate text-xl font-black text-zinc-950">
              {needsReview ? "Review online application" : "Complete membership"}
            </h2>
            {application && (
              <p className="mt-0.5 text-xs font-semibold text-zinc-400">
                Submitted {formatMalta(application.submittedAt)} ·{" "}
                {application.enrollmentGymName}
              </p>
            )}
          </div>
          <button
            type="button"
            onClick={() => void requestClose()}
            className="rounded-xl border border-zinc-200 bg-white p-2.5 text-zinc-500 hover:bg-zinc-50"
            aria-label="Close review"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        {loading && (
          <div className="flex min-h-80 items-center justify-center">
            <Loader2 className="h-8 w-8 animate-spin text-[#ffb400]" />
          </div>
        )}
        {!loading && error && (
          <div className="mx-5 mt-5 rounded-2xl border border-red-200 bg-red-50 p-4 text-sm font-semibold text-red-700 sm:mx-6">
            {error}
          </div>
        )}

        {!loading && application && form && (
          <div className="space-y-5 p-5 sm:p-6">
            {needsReview && (
              <section className="rounded-3xl border border-orange-200 bg-orange-50 p-5 sm:p-6">
                <p className="text-xs font-black uppercase tracking-[0.16em] text-orange-700">STEP 1 · STAFF REVIEW</p>
                <h3 className="mt-2 text-xl font-black text-zinc-950">Verify the online application</h3>
                <p className="mt-2 text-sm font-semibold text-zinc-700">
                  Compare each participant with their ID, resolve existing-member matches,
                  verify student and guardian details where applicable, and confirm the membership dates.
                  Card assignment, payment and printing follow after confirming this review.
                </p>
              </section>
            )}
            <section className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm sm:p-6">
              <div className="grid gap-4 sm:grid-cols-3">
                <Summary label="Historical base price" value={formatMoney(application.basePriceCents, application.currency)} />
                <Summary label="Membership" value={`${application.membershipType} · ${application.durationKey.replaceAll("_", " ")}`} />
                <Summary label="Dates" value={`${formatEuropeanDate(application.startDate)} → ${formatEuropeanDate(application.expiryDate)}`} />
              </div>
              {declarationEntries(application.declarationSnapshot).length > 0 && (
                <details className="mt-4 rounded-2xl bg-zinc-50 p-4">
                  <summary className="cursor-pointer text-sm font-black text-zinc-800">
                    Historical declaration versions
                  </summary>
                  <div className="mt-3 space-y-3">
                    {declarationEntries(application.declarationSnapshot).map((item) => (
                      <div key={item.key} className="text-sm text-zinc-600">
                        <p className="font-black capitalize text-zinc-800">
                          {item.key.replaceAll("_", " ")} · version {item.versionNo}
                        </p>
                        {item.body && <p className="mt-1 whitespace-pre-wrap">{item.body}</p>}
                      </div>
                    ))}
                  </div>
                </details>
              )}
            </section>

            {form.participants.map((participantForm, index) => {
              const participant = application.participants[index];
              const reusesExistingMember = Boolean(participant?.existingMemberId);
              const possibleRenewal =
                participant?.identityMatchState === "expired_inactive" &&
                Boolean(participant.matchedMemberId) &&
                !reusesExistingMember;
              const cardReady = reusesExistingMember
                ? Boolean(participant?.cardVerified)
                : Boolean(participant?.reservedBarcode);

              return (
                <section
                  key={participantForm.id}
                  className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm sm:p-6"
                >
                  {application.kind === "renewal" && (
                    <div className="mb-4 rounded-xl border border-zinc-200 bg-zinc-50 p-3 text-sm text-zinc-800">
                      <strong>Previous Exp Date:</strong> {formatEuropeanDate(participant?.previousExpiryDate || "")}
                      <span className="ml-2 text-xs text-zinc-500">Filing reference only</span>
                    </div>
                  )}
                  {needsReview && participant?.identityMatchState === "active" && !reusesExistingMember && (
                    <div className="mb-5 rounded-2xl border-2 border-red-300 bg-red-50 p-4">
                      <p className="text-sm font-black text-red-800">Existing active membership found</p>
                      <p className="mt-2 text-sm font-semibold text-zinc-800">
                        Verify the existing membership at reception before proceeding with this application.
                      </p>
                    </div>
                  )}
                  {possibleRenewal && (
                    <div className="mb-5 rounded-2xl border-2 border-amber-300 bg-amber-50 p-4">
                      <p className="text-xs font-black uppercase tracking-[0.14em] text-amber-700">
                        EXISTING MEMBER FOUND — POSSIBLE RENEWAL
                      </p>
                      <p className="mt-2 font-black text-zinc-950">
                        {participant.matchedMemberName || "Existing member"}{" "}
                        {participant.matchedMemberNumber
                          ? `· ${participant.matchedMemberNumber}`
                          : ""}
                      </p>
                      <p className="mt-1 text-sm text-zinc-600">
                        Status: {participant.matchedMemberStatus || "unknown"} · Expiry:{" "}
                        {participant.matchedMembershipExpiry || "—"}
                      </p>
                      {needsReview && (
                        <p className="mt-3 text-xs font-semibold text-amber-900">
                          Match the existing member before editing or confirming the online review.
                        </p>
                      )}
                      <button
                        type="button"
                        disabled={acting || saving}
                        onClick={() => void reuseExistingMember(participant.id)}
                        className="mt-4 rounded-xl bg-amber-700 px-4 py-2.5 text-sm font-black text-white disabled:opacity-40"
                      >
                        Renew Existing Member
                      </button>
                    </div>
                  )}

                  {reusesExistingMember && (
                    <div className="mb-5 rounded-2xl border border-emerald-200 bg-emerald-50 p-4 text-sm font-bold text-emerald-800">
                      Existing member reuse confirmed. This participant will renew the matched
                      member rather than create a duplicate record.
                    </div>
                  )}

                  {participant?.duplicateContactWarning && (
                    <div className="mb-5 rounded-2xl border border-orange-200 bg-orange-50 p-4 text-sm font-bold text-orange-800">
                      Duplicate contact warning: this phone number or email is already used by
                      another member. Verify identity before continuing.
                    </div>
                  )}

                  <div className="flex flex-wrap items-start justify-between gap-4">
                    <div className="flex items-center gap-4">
                      <ApplicantPhoto
                        key={participant.id}
                        photoUrl={participant.applicationPhotoUrl
                          ? `${participant.applicationPhotoUrl}&inline=1`
                          : participant.photoUrl}
                        fullName={`${participantForm.firstName} ${participantForm.lastName}`.trim()}
                      />
                      <div>
                        <p className="text-xs font-black uppercase tracking-[0.16em] text-zinc-400">
                          Participant {index + 1}
                        </p>
                        <h3 className="mt-1 text-2xl font-black text-zinc-950">
                          {participantForm.firstName} {participantForm.lastName}
                        </h3>
                        <div className="mt-2 flex flex-wrap gap-2">
                          <span
                            className={`rounded-full px-3 py-1 text-[11px] font-black ${
                              participant?.hasPhoto
                                ? "bg-emerald-100 text-emerald-700"
                                : "bg-amber-100 text-amber-700"
                            }`}
                          >
                            {participant?.hasPhoto ? "PHOTO ✓" : "PHOTO LATER"}
                          </span>
                          <span
                            className={`rounded-full px-3 py-1 text-[11px] font-black ${
                              cardReady
                                ? "bg-emerald-100 text-emerald-700"
                                : "bg-orange-100 text-orange-700"
                            }`}
                          >
                            {cardReady ? "CARD ASSIGNED ✓" : "CARD REQUIRED"}
                          </span>
                        </div>
                      </div>
                    </div>
                    {cardReady && (
                      <p className="rounded-2xl bg-zinc-950 px-4 py-2 text-sm font-black text-white">
                        {participant.reservedBarcode ||
                          participant.scannedBarcode ||
                          participant.currentBarcode}
                      </p>
                    )}
                  </div>

                  <div className="mt-6 grid gap-5 lg:grid-cols-2">
                    <div>
                      <h4 className="flex items-center gap-2 text-sm font-black uppercase tracking-wide text-zinc-500">
                        <ContactRound className="h-4 w-4" /> Personal
                      </h4>
                      <div className="mt-3 grid gap-3 sm:grid-cols-2">
                        <Field label="First name" value={participantForm.firstName} onChange={(value) => updateParticipant(index, "firstName", value)} />
                        <Field label="Surname" value={participantForm.lastName} onChange={(value) => updateParticipant(index, "lastName", value)} />
                        <Field label="ID number" value={participantForm.idNumber} onChange={(value) => updateParticipant(index, "idNumber", value)} />
                        <Field label="Date of birth" type="date" value={participantForm.dateOfBirth} onChange={(value) => updateParticipant(index, "dateOfBirth", value)} />
                      </div>
                    </div>
                    <div>
                      <h4 className="flex items-center gap-2 text-sm font-black uppercase tracking-wide text-zinc-500">
                        <UserRound className="h-4 w-4" /> Contact
                      </h4>
                      <div className="mt-3 grid gap-3 sm:grid-cols-2">
                        <Field label="Phone" value={participantForm.phone} onChange={(value) => updateParticipant(index, "phone", value)} />
                        <Field label="Email" value={participantForm.email} onChange={(value) => updateParticipant(index, "email", value)} />
                        <Field label="Address" value={participantForm.addressLine1} onChange={(value) => updateParticipant(index, "addressLine1", value)} />
                        <Field label="Address line 2" value={participantForm.addressLine2} onChange={(value) => updateParticipant(index, "addressLine2", value)} />
                        <Field label="Town / locality" value={participantForm.town} onChange={(value) => updateParticipant(index, "town", value)} />
                        <Field label="Postcode" value={participantForm.postcode} onChange={(value) => updateParticipant(index, "postcode", value)} />
                        <Field label="Next of kin" value={participantForm.nextOfKin} onChange={(value) => updateParticipant(index, "nextOfKin", value)} />
                      </div>
                    </div>
                  </div>

                  {participant.under18AtSubmission && (
                    <div className="mt-5 rounded-2xl bg-violet-50 p-4">
                      <p className="text-xs font-black uppercase tracking-wide text-violet-700">
                        Guardian on application
                      </p>
                      <p className="mt-2 text-sm font-bold text-zinc-800">
                        {participant.guardianName || "—"} · {participant.guardianRelationship || "—"}
                      </p>
                      <p className="mt-1 text-sm text-zinc-600">
                        ID {participant.guardianIdNumber || "—"} · {participant.guardianPhone || "—"} · {participant.guardianEmail || "—"}
                      </p>
                    </div>
                  )}

                  <div className="mt-5 rounded-2xl border border-zinc-200 bg-zinc-50 p-4">
                    <p className="text-xs font-black uppercase tracking-[0.14em] text-zinc-500">
                      Reception verification
                    </p>
                    <div className="mt-3 grid gap-3 sm:grid-cols-2">
                      <Check
                        label="ID / passport verified"
                        checked={participantForm.idVerified}
                        onChange={(checked) => updateParticipant(index, "idVerified", checked)}
                      />
                      {application.membershipType === "student" && (
                        <Check
                          label="Student eligibility verified"
                          checked={participantForm.studentEligibilityVerified}
                          onChange={(checked) =>
                            updateParticipant(index, "studentEligibilityVerified", checked)
                          }
                        />
                      )}
                      {participant.under18AtSubmission && (!legacyOffline || application.printConfirmedAt) && (
                        <>
                          <Check
                            label="Guardian present verified"
                            checked={participantForm.guardianPresentVerified}
                            onChange={(checked) =>
                              updateParticipant(index, "guardianPresentVerified", checked)
                            }
                          />
                          {legacyOffline && <Check
                            label="Guardian co-sign verified"
                            checked={participantForm.guardianCosignVerified}
                            onChange={(checked) =>
                              updateParticipant(index, "guardianCosignVerified", checked)
                            }
                          />}
                        </>
                      )}
                    </div>
                  </div>

                  {participant.under18AtSubmission && !application.printConfirmedAt && (
                    <p className="mt-3 text-sm font-semibold text-violet-800">
                      {legacyOffline ? "Print the application first. Once the guardian has attended and signed it, confirm attendance and co-signing here before payment." : "Confirm guardian attendance before payment. Guardian co-signature is confirmed after the paid form is printed."}
                    </p>
                  )}

                  {!needsReview && <button
                    type="button"
                    onClick={() => openScan(participant.id)}
                    className="mt-5 inline-flex items-center gap-2 rounded-xl border border-zinc-300 px-3 py-2 text-sm font-black text-zinc-700"
                  >
                    <Barcode className="h-4 w-4" />{" "}
                    {cardReady
                      ? "Verify / change card"
                      : reusesExistingMember
                        ? "Verify membership card"
                        : "Assign this card"}
                  </button>}
                </section>
              );
            })}

            <section className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm sm:p-6">
              <h4 className="flex items-center gap-2 text-sm font-black uppercase tracking-wide text-zinc-500">
                <HeartHandshake className="h-4 w-4" /> Membership
              </h4>
              <div className="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
                <label className="text-xs font-black uppercase tracking-wide text-zinc-400">
                  Type
                  <select
                    value={form.membershipType}
                    onChange={(event) => updateApplicationField("membershipType", event.target.value)}
                    className="mt-1.5 w-full rounded-xl border border-zinc-300 bg-white px-3 py-2.5 text-sm font-bold normal-case tracking-normal text-zinc-900"
                  >
                    <option value="single">Single</option>
                    <option value="couples">Couples</option>
                    <option value="student">Student</option>
                  </select>
                </label>
                <label className="text-xs font-black uppercase tracking-wide text-zinc-400">
                  Duration
                  <select
                    value={form.durationKey}
                    onChange={(event) => updateApplicationField("durationKey", event.target.value)}
                    className="mt-1.5 w-full rounded-xl border border-zinc-300 bg-white px-3 py-2.5 text-sm font-bold normal-case tracking-normal text-zinc-900"
                  >
                    {DURATION_OPTIONS.map(([value, label]) => (
                      <option key={value} value={value}>{label}</option>
                    ))}
                  </select>
                </label>
                <Field label="Start date" type="date" value={form.startDate} onChange={(value) => updateApplicationField("startDate", value)} />
                <Field label="Expiry date" type="date" value={form.expiryDate} onChange={(value) => updateApplicationField("expiryDate", value)} />
              </div>
              {form.membershipType === "couples" && (
                <div className="mt-4">
                  <Check
                    label="Same-address evidence verified"
                    checked={form.sameAddressVerified}
                    onChange={(checked) =>
                      setForm((current) =>
                        current ? { ...current, sameAddressVerified: checked } : current
                      )
                    }
                  />
                </div>
              )}
            </section>

            {scanParticipantId && (
              <section className="rounded-3xl border-2 border-orange-300 bg-orange-50 p-5 sm:p-6">
                <div className="flex items-start justify-between gap-3">
                  <div>
                    <p className="text-xs font-black uppercase tracking-[0.16em] text-orange-600">
                      Scan Card
                    </p>
                    <h3 className="mt-1 text-xl font-black text-zinc-950">
                      Scan the physical card now
                    </h3>
                  </div>
                  <button
                    type="button"
                    onClick={() => setScanParticipantId(null)}
                    className="rounded-xl p-2 text-zinc-500"
                  >
                    <X className="h-5 w-5" />
                  </button>
                </div>
                <form onSubmit={submitCard} className="mt-4 flex flex-col gap-3 sm:flex-row">
                  <input
                    ref={barcodeRef}
                    data-bgm-scan-input="true"
                    value={barcodeValue}
                    onChange={(event) => setBarcodeValue(event.target.value)}
                    placeholder={manualEntry ? "Enter card barcode manually" : "Scanner input"}
                    className="min-w-0 flex-1 rounded-2xl border border-orange-300 bg-white px-4 py-3 text-lg font-black text-zinc-950 placeholder:text-zinc-400 caret-zinc-950 outline-none focus:ring-4 focus:ring-orange-100"
                  />
                  <button
                    disabled={acting || !barcodeValue.trim()}
                    className="rounded-2xl bg-zinc-950 px-5 py-3 text-sm font-black text-white disabled:opacity-40"
                  >
                    Confirm card
                  </button>
                </form>
                <button
                  type="button"
                  onClick={() => {
                    setManualEntry(true);
                    window.setTimeout(() => barcodeRef.current?.focus(), 0);
                  }}
                  className="mt-3 text-sm font-bold text-orange-700 underline underline-offset-4"
                >
                  Scanner not working? Enter card manually
                </button>
              </section>
            )}

            {rejectOpen && (
              <section className="rounded-3xl border-2 border-red-300 bg-red-50 p-5 sm:p-6">
                <h3 className="text-xl font-black text-zinc-950">Reject Application</h3>
                <p className="mt-1 text-sm text-zinc-600">
                  A reason is mandatory and will be saved in the audit trail. Any reserved
                  cards for this application will be released.
                </p>
                <textarea
                  value={rejectReason}
                  onChange={(event) => setRejectReason(event.target.value)}
                  rows={3}
                  placeholder="Reason for rejection"
                  className="mt-4 w-full rounded-2xl border border-red-300 bg-white px-4 py-3 text-sm font-semibold text-zinc-950 placeholder:text-zinc-400 caret-zinc-950 outline-none focus:ring-4 focus:ring-red-100"
                />
                <div className="mt-3 flex gap-3">
                  <button
                    type="button"
                    onClick={() => void rejectApplication()}
                    disabled={acting || !rejectReason.trim()}
                    className="rounded-xl bg-red-700 px-4 py-2.5 text-sm font-black text-white disabled:opacity-40"
                  >
                    Reject Application
                  </button>
                  <button
                    type="button"
                    onClick={() => setRejectOpen(false)}
                    className="rounded-xl border border-red-300 bg-white px-4 py-2.5 text-sm font-black text-red-700"
                  >
                    Cancel
                  </button>
                </div>
              </section>
            )}

            {paymentPrompt && (
              <section className="rounded-3xl border-2 border-emerald-300 bg-emerald-50 p-5 sm:p-6">
                <h3 className="text-xl font-black text-zinc-950">Confirm payment received</h3>
                <p className="mt-1 text-sm text-zinc-600">
                  Membership rates and discount values are controlled by Super Admin. Staff can select an available discount code.
                </p>

                <div className="mt-4 grid gap-3 sm:grid-cols-3">
                  <Summary
                    label="Base Price"
                    value={formatMoney(
                      quotedBaseCents,
                      priceReady ? pricePreview!.currency : application.currency
                    )}
                  />
                  <Summary
                    label="Discount"
                    value={discountPreview
                      ? (discountPreview.fixedPriceCents != null ? `Fixed price · -${formatMoney(discountPreview.discountAmountCents, discountPreview.currency)}` : discountPreview.percentage > 0 ? `${discountPreview.percentage}% · -${formatMoney(discountPreview.discountAmountCents, discountPreview.currency)}` : "No price discount")
                      : "No discount"}
                  />
                  <Summary
                    label="Final Total"
                    value={formatMoney(
                      priceReady
                        ? discountPreview?.finalAmountCents ?? quotedBaseCents
                        : null,
                      priceReady ? pricePreview!.currency : application.currency
                    )}
                  />
                </div>
                <p role="status" aria-live="polite" className={`mt-3 text-sm font-bold ${priceReady ? "text-emerald-800" : "text-red-800"}`}>
                  {priceReady
                    ? pricePreview?.source === "saved"
                      ? "Saved application price confirmed."
                      : "Updated published price for this membership. Reapply any discount."
                    : displayedPriceError || "Checking the selected membership price… Payment is temporarily disabled."}
                </p>

                <div className="mt-4">
                  <label className="text-xs font-black uppercase tracking-wide text-emerald-800">
                    Discount code
                    <div className="mt-1.5 flex gap-2">
                      <StaffVoucherSelect
                        applicationId={applicationId}
                        value={discountCode}
                        onChange={(code) => {
                          setDiscountCode(code);
                          setDiscountPreview(null);
                        }}
                        className="min-w-0 flex-1 rounded-xl border border-emerald-300 bg-white px-3 py-2.5 font-mono font-bold uppercase text-zinc-950 outline-none"
                      />
                      <button
                        type="button"
                        onClick={() => void applyDiscountCode()}
                        disabled={acting || !priceReady || !discountCode.trim()}
                        className="rounded-xl bg-zinc-950 px-4 py-2.5 text-sm font-black text-white disabled:opacity-40"
                      >
                        Apply code
                      </button>
                    </div>
                  </label>
                </div>

                {Boolean(discountPreview?.extensionMonths || discountPreview?.extensionDays) && (
                  <p className="mt-3 rounded-xl bg-white p-3 text-sm font-black text-emerald-800">{voucherExtensionLabel(discountPreview?.extensionMonths, discountPreview?.extensionDays)} · New expiry: {formatEuropeanDate(discountPreview?.extendedExpiryDate || "")}</p>
                )}
                {discountPreview?.requiresVerification ? (
                  <StaffVoucherApprovalStatus
                    applicationId={applicationId}
                    code={discountCode}
                    status={discountPreview.approvalStatus || "pending"}
                    onStatusChange={(status) => setDiscountPreview((current) =>
                      current?.code === discountCode ? { ...current, approvalStatus: status } : current)}
                  />
                ) : null}

                <form onSubmit={activateMembership} className="mt-4 space-y-4">
                  <fieldset>
                    <legend className="text-xs font-black uppercase tracking-wide text-emerald-800">Payment method</legend>
                    <div className="mt-2 grid grid-cols-3 gap-2">
                      {(["cash", "card", "other"] as const).map((method) => (
                        <label
                          key={method}
                          className={`cursor-pointer rounded-xl border px-3 py-3 text-center text-sm font-black capitalize text-zinc-950 ${
                            paymentMethod === method
                              ? "border-emerald-700 bg-emerald-100"
                              : "border-emerald-300 bg-white"
                          }`}
                        >
                          <input
                            type="radio"
                            name="paymentMethod"
                            value={method}
                            checked={paymentMethod === method}
                            onChange={() => setPaymentMethod(method)}
                            className="mr-2 accent-emerald-700"
                          />
                          {method === "cash" ? "Cash" : method === "card" ? "Card" : "Other"}
                        </label>
                      ))}
                    </div>
                  </fieldset>

                  {paymentMethod === "other" && (
                    <input
                      value={paymentOtherText}
                      onChange={(event) => setPaymentOtherText(event.target.value)}
                      placeholder="Describe Other payment method"
                      className="w-full rounded-2xl border border-emerald-300 bg-white px-4 py-3 font-bold text-zinc-950 placeholder:text-zinc-400 caret-zinc-950 outline-none"
                    />
                  )}

                  <input
                    value={staffName}
                    onChange={(event) => setStaffName(event.target.value)}
                    placeholder="Payment Staff Name"
                    className="w-full rounded-2xl border border-emerald-300 bg-white px-4 py-3 font-bold text-zinc-950 placeholder:text-zinc-400 caret-zinc-950 outline-none focus:ring-4 focus:ring-emerald-100"
                  />

                  <button
                    disabled={
                      acting ||
                      !priceReady ||
                      !staffName.trim() ||
                      !paymentMethod ||
                      (paymentMethod === "other" && !paymentOtherText.trim()) ||
                      Boolean(discountCode.trim() && !discountPreview) ||
                      Boolean(discountPreview?.requiresVerification && discountPreview.approvalStatus !== "approved")
                    }
                    className="w-full rounded-2xl bg-emerald-700 px-5 py-3 text-sm font-black text-white disabled:opacity-40"
                  >
                    {acting ? (legacyOffline ? "Activating…" : "Recording payment…") : legacyOffline ? "PAYMENT RECEIVED — ACTIVATE" : "PAYMENT RECEIVED & PRINT"}
                  </button>
                </form>
              </section>
            )}

            <div className="sticky bottom-0 z-10 -mx-5 -mb-5 border-t border-zinc-200 bg-white/95 p-4 backdrop-blur sm:-mx-6 sm:-mb-6 sm:p-5">
              {error && <p role="alert" aria-live="assertive" className="mb-3 rounded-xl border-2 border-red-500 bg-red-50 p-3 text-sm font-black text-red-900">{error}</p>}
              {dirty && (
                <p className="mb-3 flex items-center gap-2 text-xs font-bold text-orange-700">
                  <Save className="h-4 w-4" />
                  {needsReview
                    ? "Unsaved review changes. Confirm the review to save them and continue."
                    : "Corrections and verification will be saved before the next action."}
                </p>
              )}
              {!needsReview && !allReady && (
                <p className="mb-3 text-xs font-bold text-amber-700">
                  Complete the required verification and card action for every participant
                  before payment. A missing photo does not block activation.
                </p>
              )}
              {!needsReview && legacyOffline && allReady && !application.printConfirmedAt && (
                <p className="mb-3 text-xs font-bold text-orange-700">
                  Next step: print the membership form and confirm it was printed. Payment stays locked until this is done.
                </p>
              )}
              {!needsReview && legacyOffline && application.printConfirmedAt && !guardianSignoffReady && (
                <p className="mb-3 text-xs font-bold text-violet-800">
                  The form has been printed. Verify guardian attendance and co-signing before payment.
                </p>
              )}
              {!needsReview && legacyOffline && application.printConfirmedAt && guardianSignoffReady && (
                <p className="mb-3 text-xs font-bold text-emerald-700">
                  Membership form printed ✓ · Payment is now available.
                </p>
              )}
              {!needsReview && !legacyOffline && allReady && <p className="mb-3 text-xs font-bold text-emerald-700">Next: record payment, print the paid form, then confirm signatures and activate.</p>}
              {needsReview ? (
                <>
                  <p className="mb-3 text-sm font-bold text-orange-800">
                    {reviewReady
                      ? "Confirm review to continue to card verification and payment. Guardian signature verification follows printing."
                      : "Verify ID, eligibility and guardian details, and resolve any existing-member match before confirming."}
                  </p>
                  <div className="grid gap-3 sm:grid-cols-2">
                    <button
                      type="button"
                      onClick={() => void confirmReview()}
                      disabled={!reviewReady || acting || saving}
                      className="min-h-14 rounded-2xl bg-[#ffb400] px-5 py-3 text-sm font-black text-zinc-950 disabled:cursor-not-allowed disabled:opacity-35"
                    >
                      {saving ? "CONFIRMING REVIEW…" : "CONFIRM REVIEW → CONTINUE"}
                    </button>
                    <button
                      type="button"
                      onClick={() => setRejectOpen(true)}
                      disabled={acting || saving}
                      className="min-h-14 rounded-2xl border-2 border-red-300 bg-red-50 px-4 py-3 text-sm font-black text-red-700 disabled:opacity-40"
                    >
                      Reject Application
                    </button>
                  </div>
                </>
              ) : (
              <div className={`grid gap-3 ${legacyOffline?"sm:grid-cols-4":"sm:grid-cols-3"}`}>
                <button
                  type="button"
                  onClick={() => openScan()}
                  disabled={acting || saving}
                  className="inline-flex min-h-14 items-center justify-center gap-2 rounded-2xl bg-zinc-950 px-4 py-3 text-sm font-black text-white disabled:opacity-40"
                >
                  <Barcode className="h-5 w-5" /> SCAN CARD
                </button>
                {legacyOffline && <button
                  type="button"
                  onClick={() => void openPrint()}
                  disabled={!allReady || acting || saving}
                  className="inline-flex min-h-14 items-center justify-center gap-2 rounded-2xl border-2 border-zinc-950 bg-white px-4 py-3 text-sm font-black text-zinc-950 disabled:cursor-not-allowed disabled:opacity-35"
                >
                  <Printer className="h-5 w-5" /> {application.printConfirmedAt ? "PRINTED ✓" : "PRINT MEMBERSHIP"}
                </button>}
                <button
                  type="button"
                  onClick={() => void openPaymentPrompt()}
                  disabled={!allReady || (legacyOffline ? !guardianSignoffReady || !application.printConfirmedAt : !guardianPaymentReady) || acting || saving}
                  className="inline-flex min-h-14 items-center justify-center gap-2 rounded-2xl bg-emerald-700 px-4 py-3 text-sm font-black text-white disabled:cursor-not-allowed disabled:opacity-35"
                >
                  <CreditCard className="h-5 w-5" /> PAYMENT RECEIVED
                </button>
                <button
                  type="button"
                  onClick={() => setRejectOpen(true)}
                  disabled={acting || saving}
                  className="inline-flex min-h-14 items-center justify-center rounded-2xl border-2 border-red-300 bg-red-50 px-4 py-3 text-sm font-black text-red-700 disabled:opacity-40"
                >
                  Reject Application
                </button>
              </div>
              )}
            </div>
          </div>
        )}
      </div>
    </div>
  );
}

function ApplicantPhoto({
  photoUrl,
  fullName,
}: {
  photoUrl: string | null;
  fullName: string;
}) {
  const [failed, setFailed] = useState(false);
  const [retry, setRetry] = useState(0);
  const src = photoUrl
    ? `${photoUrl}${photoUrl.includes("?") ? "&" : "?"}retry=${retry}`
    : null;

  useEffect(() => {
    setFailed(false);
    setRetry(0);
  }, [photoUrl]);

  if (!src || failed) {
    return (
      <div className="flex h-40 w-32 shrink-0 flex-col items-center justify-center gap-2 rounded-3xl border border-orange-200 bg-orange-50 p-2 text-center text-orange-700 sm:h-52 sm:w-44">
        <UserRound className="h-9 w-9" aria-hidden="true" />
        <span className="text-xs font-bold">
          {failed ? "Photo could not load" : "No applicant photo"}
        </span>
        {failed && (
          <button
            type="button"
            onClick={() => {
              setFailed(false);
              setRetry((value) => value + 1);
            }}
            className="rounded-lg border border-orange-300 bg-white px-3 py-1.5 text-xs font-black text-orange-800"
          >
            Retry photo
          </button>
        )}
      </div>
    );
  }

  return (
    <img
      src={src}
      alt={`${fullName || "Applicant"} photo`}
      onError={() => setFailed(true)}
      className="h-40 w-32 shrink-0 rounded-3xl border border-zinc-200 bg-zinc-100 object-cover sm:h-52 sm:w-44"
    />
  );
}

function Field({
  label,
  value,
  onChange,
  type = "text",
}: {
  label: string;
  value: string;
  onChange: (value: string) => void;
  type?: string;
}) {
  return (
    <label className="text-xs font-black uppercase tracking-wide text-zinc-400">
      {label}
      {type === "date" ? (
        <EuropeanDateInput
          value={value || ""}
          onValueChange={onChange}
          className="mt-1.5 w-full rounded-xl border border-zinc-300 bg-white px-3 py-2.5 text-sm font-bold normal-case tracking-normal text-zinc-900 outline-none focus:border-[#ffb400] focus:ring-3 focus:ring-orange-100"
        />
      ) : (
        <input
          type={type}
          value={value || ""}
          onChange={(event) => onChange(event.target.value)}
          className="mt-1.5 w-full rounded-xl border border-zinc-300 bg-white px-3 py-2.5 text-sm font-bold normal-case tracking-normal text-zinc-900 outline-none focus:border-[#ffb400] focus:ring-3 focus:ring-orange-100"
        />
      )}
    </label>
  );
}

function Check({
  label,
  checked,
  onChange,
}: {
  label: string;
  checked: boolean;
  onChange: (checked: boolean) => void;
}) {
  return (
    <label className="flex cursor-pointer items-center gap-3 rounded-xl border border-zinc-200 bg-white px-3 py-3 text-sm font-bold text-zinc-800">
      <input
        type="checkbox"
        checked={checked}
        onChange={(event) => onChange(event.target.checked)}
        className="h-5 w-5 accent-[#ffb400]"
      />
      {label}
    </label>
  );
}

function Summary({ label, value }: { label: string; value: string }) {
  return (
    <div className="rounded-2xl bg-zinc-50 p-4">
      <p className="text-[11px] font-black uppercase tracking-wide text-zinc-400">{label}</p>
      <p className="mt-1 text-sm font-black text-zinc-900">{value}</p>
    </div>
  );
}
