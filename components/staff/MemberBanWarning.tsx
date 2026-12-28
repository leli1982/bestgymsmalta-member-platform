"use client";
import { useState } from "react";
import { AlertTriangle, UserRound } from "lucide-react";
import type { MemberBanMatch } from "@/lib/memberBanTypes";
import { formatEuropeanDate } from "@/lib/europeanDate";

type Props={
  match:MemberBanMatch;
  busy?:boolean;
  error?:string;
  onDecision?:(decision:"same_person"|"different_person")=>void;
  onClose:()=>void;
  superAdmin?:boolean;
  paymentRecorded?:boolean;
};

export default function MemberBanWarning({match,busy=false,error,onDecision,onClose,superAdmin=false,paymentRecorded=false}:Props) {
  const [photoFailed,setPhotoFailed]=useState(false);
  return <div role="dialog" aria-modal="true" aria-labelledby="member-ban-warning-title"
    className="fixed inset-0 z-[90] flex items-center justify-center bg-black/70 p-4">
    <div className="max-h-[95vh] w-full max-w-xl overflow-auto rounded-3xl bg-white text-zinc-950 shadow-2xl">
      <header className="flex items-center gap-3 bg-red-800 px-6 py-5 text-white">
        <AlertTriangle className="h-8 w-8 shrink-0" aria-hidden="true"/>
        <h2 id="member-ban-warning-title" className="text-xl font-black">{match.declined?"MEMBERSHIP DECLINED":match.hardMatch?"PERMANENTLY BANNED MEMBER":"SUSPECTED BANNED PERSON"}</h2>
      </header>
      <div className="space-y-4 p-5 sm:p-6">
        {match.participantOrder && <p className="text-sm font-bold text-zinc-600">Applicant {match.participantOrder}</p>}
        <div className="flex items-start gap-4">
          <div className="flex h-32 w-28 shrink-0 items-center justify-center overflow-hidden rounded-xl border border-zinc-200 bg-zinc-100 sm:h-40 sm:w-36">
            {match.photoUrl&&!photoFailed?<img src={match.photoUrl} alt="Recorded member photograph" className="h-full w-full object-contain" onError={()=>setPhotoFailed(true)}/>:<div className="text-center text-zinc-600"><UserRound className="mx-auto h-10 w-10"/><p className="mt-1 text-xs font-bold">Photo unavailable</p></div>}
          </div>
          <div className="min-w-0 flex-1 space-y-1">
            <p className="text-xl font-black break-words">{match.fullName}</p>
            <p className="font-bold">{match.memberNumber}</p>
            <p className="text-sm">Date of birth: {match.dateOfBirth?formatEuropeanDate(match.dateOfBirth):"Not recorded"}</p>
            <p className="pt-2 text-sm font-bold text-red-900">{match.banActive===false?"Historical ban reason (ban lifted)":"Ban reason (staff only)"}</p>
            <p className="whitespace-pre-wrap break-words text-sm">{match.reason}</p>
          </div>
        </div>
        {paymentRecorded && <p className="rounded-xl bg-amber-100 p-3 text-sm font-bold text-amber-900">Payment may already be recorded. Do not collect again or refund automatically; contact management if declined.</p>}
        {!match.declined && (match.hardMatch ? <p className="rounded-xl bg-red-50 p-3 text-sm font-bold text-red-900">This exact BGM account cannot be renewed or reactivated. If this is a different person, search for their correct record.</p>
         : <p className="rounded-xl bg-amber-50 p-3 text-sm font-bold text-amber-900">The name and date of birth match a banned person. Verify the applicant against the recorded identity and photo when available.</p>)}
        {match.declined && <p className="rounded-xl bg-red-100 p-3 font-bold text-red-900">This application was declined after identity confirmation. It cannot be activated. Contact Super Admin to resolve any payment and cancel the application.</p>}
        {error&&<p role="alert" className="rounded-xl bg-red-100 p-3 text-sm font-bold text-red-900">{error}</p>}
        {!match.declined&&onDecision&&<div className="grid gap-3">
          <button type="button" disabled={busy} className="rounded-xl bg-red-800 p-4 font-black text-white disabled:opacity-50" onClick={()=>onDecision("same_person")}>Same person — decline membership</button>
          {!match.hardMatch&&<button type="button" disabled={busy} className="rounded-xl bg-emerald-700 p-4 font-black text-white disabled:opacity-50" onClick={()=>onDecision("different_person")}>Different person — please proceed</button>}
        </div>}
        {superAdmin&&match.hardMatch&&<a className="block rounded-xl border border-zinc-300 p-3 text-center font-bold" href={"/staff/admin/members/"+encodeURIComponent(match.memberId)}>Open member in Super Admin</a>}
        <button type="button" disabled={busy} onClick={onClose} className="w-full rounded-xl border border-zinc-300 p-3 text-sm font-bold"> {match.hardMatch&&!onDecision?"Decline / search for another person":"Close without proceeding"}</button>
      </div>
    </div>
  </div>;
}
