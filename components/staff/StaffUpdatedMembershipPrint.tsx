"use client";
import {useEffect,useLayoutEffect,useRef,useState} from "react";
import MembershipA4Sheet,{type PrintableApplication} from "@/components/staff/MembershipA4Sheet";

export default function StaffUpdatedMembershipPrint({memberId}:{memberId:string}) {
  const [application,setApplication]=useState<PrintableApplication|null>(null);
  const [updatedCopyAt,setUpdatedCopyAt]=useState("");
  const [legacy,setLegacy]=useState(false);
  const [error,setError]=useState("");
  const [printFit,setPrintFit]=useState<"checking"|"fits"|"overflow">("checking");
  const printRootRef=useRef<HTMLElement>(null);
  useEffect(()=>{
    let cancelled=false;
    void fetch("/api/system/members/"+encodeURIComponent(memberId)+"/updated-form",{cache:"no-store",credentials:"same-origin"})
      .then(async response=>{const data=await response.json();if(!response.ok)throw new Error(data.error||"Could not prepare updated form.");if(!cancelled){setApplication(data.application);setLegacy(Boolean(data.legacy));setUpdatedCopyAt(data.updatedCopyAt);}})
      .catch(e=>{if(!cancelled)setError(String(e.message||e));});
    return ()=>{cancelled=true;};
  },[memberId]);
  useLayoutEffect(() => {
    if (!application) return;
    let cancelled = false;
    const root = printRootRef.current;
    if (!root) return;

    const sheets = Array.from(root.querySelectorAll<HTMLElement>(".bgm-member-a4-sheet"));
    const measure = () => {
      if (cancelled) return;
      const overflows = sheets.some((sheet) => {
        const footer = sheet.querySelector<HTMLElement>(".bgm-print-footer");
        const signatures = sheet.querySelectorAll<HTMLElement>(".bgm-signatures");
        const lastSignature = signatures[signatures.length - 1];
        return (
          sheet.scrollHeight > sheet.clientHeight + 1 ||
          !footer ||
          !lastSignature ||
          lastSignature.getBoundingClientRect().bottom + 4 > footer.getBoundingClientRect().top
        );
      });
      setPrintFit((previous) => {
        const next = sheets.length && !overflows ? "fits" : "overflow";
        return previous === next ? previous : next;
      });
    };

    const observer = typeof ResizeObserver !== "undefined" ? new ResizeObserver(measure) : null;
    for (const sheet of sheets) {
      observer?.observe(sheet);
      for (const child of Array.from(sheet.querySelectorAll<HTMLElement>(".bgm-print-section, .bgm-signatures"))) {
        observer?.observe(child);
      }
    }
    const images = Array.from(root.querySelectorAll<HTMLImageElement>(".bgm-member-a4-sheet img"));
    for (const image of images) image.addEventListener("load", measure);
    window.addEventListener("resize", measure);
    document.fonts.ready.then(measure).catch(() => {});
    const frame = window.requestAnimationFrame(measure);
    return () => {
      cancelled = true;
      window.cancelAnimationFrame(frame);
      window.removeEventListener("resize", measure);
      for (const image of images) image.removeEventListener("load", measure);
      observer?.disconnect();
    };
  }, [application]);

  useEffect(() => {
    document.body.classList.toggle("bgm-print-blocked", printFit !== "fits");
    return () => document.body.classList.remove("bgm-print-blocked");
  }, [printFit]);


  if(error)return <main className="p-8 text-red-800 bg-white" role="alert">{error}</main>;
  if(!application)return <main className="p-8">Preparing updated membership form…</main>;
  return <main ref={printRootRef} className="print-root bg-zinc-100 py-6 text-zinc-950 print:bg-white print:py-0">
      <style jsx global>{`
        @media print {
          .no-print { display: none !important; }
          .print-root { background: white !important; padding: 0 !important; }
          .bgm-print-blocker { display: none !important; }
          .bgm-print-blocked .bgm-member-a4-sheet { display: none !important; }
          .bgm-print-blocked .bgm-print-blocker { display: block !important; padding: 12mm; font: 14pt Arial, sans-serif; color: #991b1b; }
        }
      `}</style>


    <div className="no-print mx-auto mb-4 max-w-[194mm] rounded-xl bg-white p-4">
      <p className="font-bold">{legacy?"Legacy record — original enrolment unavailable":"Updated details — original enrolment and payment retained"}</p>
      <p className="text-sm">No payment or activation is performed. Original verification relates to the original enrolment.</p>
      {printFit!=="fits" && <p role="alert" className="text-red-800">{printFit==="checking"?"Checking A4 layout…":"Form exceeds one A4 page. Printing blocked to avoid hiding information."}</p>}
      <button type="button" disabled={printFit!=="fits"} onClick={()=>window.print()} className="mt-3 rounded-xl !bg-zinc-950 p-3 font-black !text-white disabled:opacity-40">PRINT UPDATED MEMBERSHIP FORM</button>
    </div>
    <div className="bgm-print-blocker hidden" aria-hidden="true">Printing blocked: updated form does not fit on one A4 page.</div>
    {application.participants.map(participant=><MembershipA4Sheet key={participant.id} application={application} participant={participant} updatedCopyAt={updatedCopyAt} legacyCopy={legacy}/>)}
  </main>;
}
