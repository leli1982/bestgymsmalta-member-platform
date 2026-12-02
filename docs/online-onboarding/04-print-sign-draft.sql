-- DRAFT ONLY: isolated printing/signature records; no member activation.
-- Install after standalone settings, ledger, intake and preparation drafts.
begin;
set local lock_timeout='3s';
set local statement_timeout='30s';

-- Match the existing JavaScript UTC date rollover, including month-end/leap-day.
create function public.bgm_online_expiry(p_start date,p_duration text)
returns date language plpgsql immutable strict security invoker set search_path=''
as $$
declare months integer;
begin
 case p_duration
 when '1_session' then return p_start;
 when '1_week' then return p_start+7;
 when '2_weeks' then return p_start+14;
 when '1_month' then months:=1;
 when '3_months' then months:=3;
 when '6_months' then months:=6;
 when '1_year' then months:=12;
 else raise exception 'Unsupported membership duration.';
 end case;
 return (date_trunc('month',p_start::timestamp)+make_interval(months=>months))::date
   +extract(day from p_start)::integer-1;
end;
$$;

create table public.bgm_online_prints (
 id uuid primary key default gen_random_uuid(),
 application_id uuid not null references public.bgm_online_application_requests(application_id),
 entitlement_id uuid not null references public.bgm_online_entitlements(id),
 issue_revision bigint not null check(issue_revision>=0),
 issued_by uuid not null references public.bgm_system_users(id),
 issued_at timestamptz not null default clock_timestamp(),
 starts_on date not null,
 expires_on date not null check(expires_on>=starts_on),
 snapshot jsonb not null check(jsonb_typeof(snapshot)='object'),
 unique(application_id,starts_on),
 unique(id,application_id)
);
create table public.bgm_online_signature_confirmations (
 print_id uuid primary key references public.bgm_online_prints(id),
 application_id uuid not null,
 confirmed_by uuid not null references public.bgm_system_users(id),
 confirmed_at timestamptz not null default clock_timestamp(),
 applicant_orders smallint[] not null,
 guardian_orders smallint[] not null,
 foreign key(print_id,application_id) references public.bgm_online_prints(id,application_id)
);
alter table public.bgm_online_prints enable row level security;
alter table public.bgm_online_signature_confirmations enable row level security;
revoke all on public.bgm_online_prints,public.bgm_online_signature_confirmations from public,anon,authenticated,service_role;
grant select,insert on public.bgm_online_prints,public.bgm_online_signature_confirmations to service_role;

-- Issuance records a dated printable snapshot, not evidence that a physical
-- printer succeeded. Staff separately attests to the signed paper.
create function public.bgm_online_issue_print(p_application_id uuid,p_actor uuid,p_expected_revision bigint)
returns uuid language plpgsql security invoker set search_path=''
as $$
declare
 a public.bgm_online_application_requests%rowtype;
 u public.bgm_system_users%rowtype;
 e public.bgm_online_entitlements%rowtype;
 prep public.bgm_online_preparations%rowtype;
 existing public.bgm_online_prints%rowtype;
 today date:=(clock_timestamp() at time zone 'Europe/Malta')::date;
 expiry date;
 print_id uuid;
 n integer;
 person jsonb;
 review jsonb;
 people jsonb:='[]'::jsonb;
 guardian_required boolean;
 supervision_required boolean;
 gym_name text;
begin
 select * into u from public.bgm_system_users where id=p_actor and active=true;
 if not found or u.role<>'gym_staff' or u.is_super_admin then raise exception 'Enrollment gym staff required.'; end if;
 perform public.bgm_online_require_enabled(u.gym_id);
 select * into a from public.bgm_online_application_requests where application_id=p_application_id for update;
 if not found or a.enrollment_gym_id is distinct from u.gym_id or a.status not in ('prepared','printed','signed')
 then raise exception 'Application unavailable for printing.'; end if;
 perform pg_advisory_xact_lock(hashtextextended('bgm-online-order:'||a.order_reference,0));
 select * into e from public.bgm_online_entitlements where application_id=a.application_id and redeemed_at is null for update;
 if not found then raise exception 'Verified purchase required.'; end if;
 select * into prep from public.bgm_online_preparations where application_id=a.application_id and entitlement_id=e.id;
 if not found then raise exception 'Reception preparation required.'; end if;
 select * into existing from public.bgm_online_prints where application_id=a.application_id and starts_on=today;
 if found then
   -- Retries and reprints return the exact existing snapshot.
   if a.revision is distinct from p_expected_revision and existing.issue_revision is distinct from p_expected_revision
   then raise exception 'Application changed. Reload.'; end if;
   return existing.id;
 end if;
 if a.revision is distinct from p_expected_revision then raise exception 'Application changed. Reload.'; end if;
 if e.participant_count<>jsonb_array_length(a.participant_payload) or e.participant_count<>jsonb_array_length(prep.participant_snapshot)
  or e.membership_type<>a.membership_type or e.duration_key<>a.duration_key or e.access_scope<>a.access_scope
  or e.access_gym_id is distinct from a.access_gym_id then raise exception 'Prepared purchase mismatch.'; end if;
 for n in 1..e.participant_count loop
  person:=a.participant_payload->(n-1);review:=prep.participant_snapshot->(n-1);
  if (review->>'participantOrder')::integer is distinct from n or review->'idVerified' is distinct from 'true'::jsonb
  then raise exception 'Applicant verification missing.'; end if;
  -- Retain the guardian requirements applicable at original submission even
  -- if an applicant has a birthday before signing.
  guardian_required:=(person->>'dateOfBirth')::date>((a.created_at at time zone 'Europe/Malta')::date-interval '18 years');
  supervision_required:=(person->>'dateOfBirth')::date>((a.created_at at time zone 'Europe/Malta')::date-interval '16 years');
  if guardian_required and (review->'guardianPresent' is distinct from 'true'::jsonb or jsonb_typeof(a.declaration_snapshot->'guardian') is distinct from 'object')
    then raise exception 'Guardian requirements must be reviewed before printing.'; end if;
  if not exists(select 1 from public.bgm_online_candidate_cards where application_id=a.application_id and participant_order=n and barcode=review->>'barcode')
    then raise exception 'Prepared physical card missing.'; end if;
  if not exists(select 1 from storage.objects where bucket_id='bgm-online-preparation-photos' and name=review->>'photoPath')
    then raise exception 'Prepared official photo missing.'; end if;
  people:=people||jsonb_build_array(jsonb_build_object('participantOrder',n,'person',person,'review',review,
   'guardianRequired',guardian_required,'supervisionRequired',supervision_required));
 end loop;
 expiry:=public.bgm_online_expiry(today,e.duration_key);
 select name into strict gym_name from public.bgm_gyms where id=a.enrollment_gym_id;
 insert into public.bgm_online_prints(application_id,entitlement_id,issue_revision,issued_by,starts_on,expires_on,snapshot)
 values(a.application_id,e.id,a.revision,p_actor,today,expiry,jsonb_build_object(
   'applicationId',a.application_id,'orderReference',a.order_reference,'slotNumber',e.slot_number,
   'gymName',gym_name,'membershipType',e.membership_type,'durationKey',e.duration_key,
   'accessScope',e.access_scope,'startsOn',today,'expiresOn',expiry,'historicalPaidCents',e.paid_cents,
   'amountToCollectCents',0,'participants',people,'declarations',a.declaration_snapshot,
   'sameAddressVerified',prep.same_address_verified,'issuedBy',u.display_name))
 returning id into print_id;
 update public.bgm_online_application_requests set status='printed',revision=revision+1 where application_id=a.application_id;
 return print_id;
end;
$$;

create function public.bgm_online_confirm_signatures(p_application_id uuid,p_print_id uuid,p_actor uuid,
 p_applicant_orders smallint[],p_guardian_orders smallint[],p_signed_paper_confirmed boolean)
returns uuid language plpgsql security invoker set search_path=''
as $$
declare
 a public.bgm_online_application_requests%rowtype;
 u public.bgm_system_users%rowtype;
 pr public.bgm_online_prints%rowtype;
 actual_applicants smallint[];
 actual_guardians smallint[];
 today date:=(clock_timestamp() at time zone 'Europe/Malta')::date;
begin
 select * into u from public.bgm_system_users where id=p_actor and active=true;
 if not found or u.role<>'gym_staff' or u.is_super_admin then raise exception 'Enrollment gym staff required.'; end if;
 perform public.bgm_online_require_enabled(u.gym_id);
 select * into a from public.bgm_online_application_requests where application_id=p_application_id for update;
 if not found or a.enrollment_gym_id is distinct from u.gym_id or a.status not in ('printed','signed')
 then raise exception 'Application unavailable for signature confirmation.'; end if;
 if p_signed_paper_confirmed is distinct from true then raise exception 'Signed paper confirmation required.'; end if;
 select * into pr from public.bgm_online_prints where id=p_print_id and application_id=a.application_id and starts_on=today;
 if not found then raise exception 'Print a new form for the current Malta date.'; end if;
 select array_agg((v->>'participantOrder')::smallint order by (v->>'participantOrder')::smallint),
  coalesce(array_agg((v->>'participantOrder')::smallint order by (v->>'participantOrder')::smallint)
   filter(where v->'guardianRequired'='true'::jsonb),'{}'::smallint[])
 into actual_applicants,actual_guardians from jsonb_array_elements(pr.snapshot->'participants') v;
 if p_applicant_orders is distinct from actual_applicants or p_guardian_orders is distinct from actual_guardians
 then raise exception 'All required signatures must be confirmed.'; end if;
 if exists(select 1 from public.bgm_online_signature_confirmations where print_id=pr.id and application_id=a.application_id) then return pr.id; end if;
 insert into public.bgm_online_signature_confirmations(print_id,application_id,confirmed_by,applicant_orders,guardian_orders)
 values(pr.id,a.application_id,p_actor,p_applicant_orders,p_guardian_orders);
 update public.bgm_online_application_requests set status='signed',revision=revision+1 where application_id=a.application_id;
 return pr.id;
end;
$$;
revoke all on function public.bgm_online_expiry(date,text), public.bgm_online_issue_print(uuid,uuid,bigint),
 public.bgm_online_confirm_signatures(uuid,uuid,uuid,smallint[],smallint[],boolean) from public,anon,authenticated;
grant execute on function public.bgm_online_expiry(date,text), public.bgm_online_issue_print(uuid,uuid,bigint),
 public.bgm_online_confirm_signatures(uuid,uuid,uuid,smallint[],smallint[],boolean) to service_role;
commit;
