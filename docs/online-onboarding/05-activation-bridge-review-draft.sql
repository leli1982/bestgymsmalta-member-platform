-- DESIGN / REVIEW DRAFT ONLY. DO NOT INSTALL ON LIVE.
-- The actual final write bridge is intentionally not exposed to the service role.
-- Cross-workflow identity/card concurrency guards must be proven first.
begin;
set local lock_timeout='3s';
set local statement_timeout='30s';

create table public.bgm_online_activation_safety (
 singleton boolean primary key default true check(singleton),
 integration_ready boolean not null default false,
 review_reference text,
 check(not integration_ready or nullif(btrim(review_reference),'') is not null)
);
insert into public.bgm_online_activation_safety(singleton) values(true);
alter table public.bgm_online_activation_safety enable row level security;
revoke all on public.bgm_online_activation_safety from public,anon,authenticated,service_role;
grant select on public.bgm_online_activation_safety to service_role;
-- No Super Admin route or service role can change this separate engineering gate.

create table public.bgm_online_completions (
 id uuid primary key default gen_random_uuid(),
 application_id uuid not null unique references public.bgm_online_application_requests(application_id),
 entitlement_id uuid not null unique references public.bgm_online_entitlements(id),
 print_id uuid not null unique references public.bgm_online_prints(id),
 membership_id uuid not null unique references public.bgm_memberships(id),
 gym_id text not null references public.bgm_gyms(id),
 order_reference text not null,
 slot_number integer not null check(slot_number between 1 and 100),
 membership_type text not null check(membership_type in ('single','student','couples')),
 duration_key text not null,
 access_scope text not null,
 access_gym_id text references public.bgm_gyms(id),
 participant_count integer not null check(participant_count=case when membership_type='couples' then 2 else 1 end),
 historical_paid_cents bigint not null check(historical_paid_cents>=0),
 completed_at timestamptz not null,
 activated_by uuid not null references public.bgm_system_users(id),
 starts_on date not null,
 expires_on date not null check(expires_on>=starts_on),
 members jsonb not null check(jsonb_typeof(members)='array' and jsonb_array_length(members)=participant_count),
 unique(order_reference,slot_number)
);
create index bgm_online_completions_gym_completed_idx on public.bgm_online_completions(gym_id,completed_at);
alter table public.bgm_online_completions enable row level security;
revoke all on public.bgm_online_completions from public,anon,authenticated,service_role;
grant select,insert on public.bgm_online_completions to service_role;

-- Read-only shared credential check. Own candidate-card row is allowed,
-- but any actual shared card conflict or active payment hold blocks activation.
create function public.bgm_online_shared_card_clear(p_code text)
returns boolean language sql stable security invoker set search_path=''
as $$
 select p_code is not null and p_code ~ '^[A-Z0-9][A-Z0-9-]{0,127}$'
 and p_code not like 'BGM%' and p_code not like 'RETIRED-%'
 and not exists(select 1 from public.bgm_member_card_credentials where upper(btrim(barcode_value))=p_code)
 and not exists(select 1 from public.bgm_legacy_card_claims where upper(btrim(scan3))=p_code and assignment_status='active')
 and not exists(select 1 from public.bgm_members where upper(btrim(member_number))=p_code or upper(btrim(legacy_pk_customer))=p_code)
 and not exists(select 1 from public.bgm_pending_legacy_card_verifications where upper(btrim(scan3))=p_code and status='pending')
 and not exists(select 1 from public.bgm_card_conflict_reviews where upper(btrim(scan3))=p_code and status='unresolved')
 and not exists(select 1 from public.bgm_nfc_cards where upper(btrim(card_uid))=p_code)
 and not exists(select 1 from public.bgm_paid_membership_holds where lower(btrim(barcode))=lower(p_code) and released_at is null)
$$;

-- Existing ordinary pending applications have priority over online onboarding.
-- Read-only; no identity records, pending applications or holds are changed.
create function public.bgm_online_shared_identity_clear(p_identity text)
returns boolean language sql volatile security invoker set search_path=''
as $$
 select nullif(upper(regexp_replace(coalesce(p_identity,''),'[^[:alnum:]]','','g')),'') is not null
 and public.bgm_classify_membership_identity(p_identity)->>'state'='clear'
 and not exists(
   select 1 from public.bgm_membership_application_members am
   join public.bgm_membership_applications a on a.id=am.application_id
   where a.status in ('draft','submitted','awaiting_payment','paid_pending_signature')
   and upper(regexp_replace(coalesce(am.id_number,''),'[^[:alnum:]]','','g'))=
       upper(regexp_replace(coalesce(p_identity,''),'[^[:alnum:]]','','g'))
 )
$$;

-- The candidate implementation below is not callable by the application.
-- Any subsequent release migration must first resolve and test the shared
-- concurrency issue documented in 10-activation-integration-review.md.
-- p_photo_paths are server-generated paths after verified byte-for-byte copies
-- into the existing official photo bucket. Never accept arbitrary browser paths.
create function public.bgm_online_activate_signed_request(p_application_id uuid,p_print_id uuid,p_actor uuid,p_photo_paths jsonb)
returns jsonb language plpgsql security invoker set search_path=''
as $$
declare
 a public.bgm_online_application_requests%rowtype;
 u public.bgm_system_users%rowtype;
 e public.bgm_online_entitlements%rowtype;
 pr public.bgm_online_prints%rowtype;
 sig public.bgm_online_signature_confirmations%rowtype;
 prior public.bgm_online_completions%rowtype;
 membership_id uuid;
 member_id uuid;
 member_number text;
 card_id uuid;
 person jsonb;
 review jsonb;
 print_person jsonb;
 path text;
 code text;
 normalized_id text;
 key_text text;
 member_rows jsonb:='[]'::jsonb;
 n integer;
 completed timestamptz;
 today date;
 staff_name text;
begin
 select * into u from public.bgm_system_users where id=p_actor and active=true;
 if not found or u.role<>'gym_staff' or u.is_super_admin then raise exception 'Enrollment gym staff required.'; end if;
 -- Read-only idempotent retry may return a previously completed membership
 -- even when new online processing has been disabled.
 select * into prior from public.bgm_online_completions where application_id=p_application_id and gym_id=u.gym_id;
 if found then
   return jsonb_build_object('applicationId',prior.application_id,'membershipId',prior.membership_id,'members',prior.members,
     'completedAt',prior.completed_at,'idempotent',true,'amountToCollectCents',0);
 end if;
 -- Settings lock first, then application, order, entitlement and shared keys.
 if not exists(select 1 from public.bgm_online_activation_safety where singleton and integration_ready)
 then raise exception 'Final shared membership activation is not released.'; end if;
 perform public.bgm_online_require_enabled(u.gym_id);
 select * into a from public.bgm_online_application_requests where application_id=p_application_id for update;
 if not found or a.enrollment_gym_id is distinct from u.gym_id then raise exception 'Application unavailable at this gym.'; end if;
 select * into prior from public.bgm_online_completions where application_id=a.application_id;
 if found then
   return jsonb_build_object('applicationId',a.application_id,'membershipId',prior.membership_id,'members',prior.members,
     'completedAt',prior.completed_at,'idempotent',true,'amountToCollectCents',0);
 end if;
 if a.status<>'signed' then raise exception 'Signed membership agreement required.'; end if;
 perform pg_advisory_xact_lock(hashtextextended('bgm-online-order:'||a.order_reference,0));
 select * into e from public.bgm_online_entitlements where application_id=a.application_id and redeemed_at is null for update;
 if not found then raise exception 'Unused verified entitlement required.'; end if;
 select * into pr from public.bgm_online_prints where id=p_print_id and application_id=a.application_id and entitlement_id=e.id;
 if not found then raise exception 'Verified print required.'; end if;
 select * into sig from public.bgm_online_signature_confirmations where print_id=pr.id and application_id=a.application_id;
 if not found then raise exception 'Signed paper confirmation required.'; end if;
 if pr.snapshot->>'membershipType' is distinct from e.membership_type or pr.snapshot->>'durationKey' is distinct from e.duration_key
  or pr.snapshot->>'accessScope' is distinct from e.access_scope or e.access_gym_id is distinct from a.access_gym_id
  or pr.snapshot->>'orderReference' is distinct from a.order_reference or (pr.snapshot->>'slotNumber')::integer is distinct from e.slot_number
  or jsonb_array_length(pr.snapshot->'participants')<>e.participant_count or e.participant_count<>jsonb_array_length(a.participant_payload)
  or e.membership_type<>a.membership_type or e.duration_key<>a.duration_key or e.access_scope<>a.access_scope
  then raise exception 'Signed form no longer matches verified purchase.'; end if;
 if p_photo_paths is null or jsonb_typeof(p_photo_paths)<>'array' or jsonb_array_length(p_photo_paths)<>e.participant_count
 then raise exception 'Official photo promotion required.'; end if;
 -- Acquire the exact normalized card lock namespace already used by the
 -- existing bgm_guard_paid_membership_card trigger. No global table locks.
 -- This alone does NOT prove case-insensitive uniqueness across normal writers.
 for key_text in select distinct lower(btrim(v->'review'->>'barcode'))
  from jsonb_array_elements(pr.snapshot->'participants') v order by 1
 loop
  if not pg_try_advisory_xact_lock(hashtextextended('bgm-paid-card:'||key_text,0))
  then raise exception 'Card currently being processed. Retry later.'; end if;
 end loop;
 -- Proposed identity namespace: ordinary writers must participate or another
 -- proven equivalent must be supplied before the engineering gate is opened.
 for key_text in select distinct upper(regexp_replace(coalesce(v->'person'->>'idNumber',''),'[^[:alnum:]]','','g'))
  from jsonb_array_elements(pr.snapshot->'participants') v order by 1
 loop
  if not pg_try_advisory_xact_lock(hashtextextended('bgm-online-identity:'||key_text,0))
  then raise exception 'Identity currently being processed. Retry later.'; end if;
 end loop;
 -- Serialize with the existing per-gym EOD closure, without changing its RPC.
 -- Do not wait and obstruct a staff closing: online activation may be retried.
 if not pg_try_advisory_xact_lock(hashtextextended('bgm-eod:'||a.enrollment_gym_id,0))
 then raise exception 'Gym End-of-Day is closing. Retry activation after closing.'; end if;
 completed:=clock_timestamp();
 today:=(completed at time zone 'Europe/Malta')::date;
 if pr.starts_on is distinct from today or pr.expires_on is distinct from public.bgm_online_expiry(today,e.duration_key)
 then raise exception 'Print and sign a new agreement for the current Malta date.'; end if;
 if not exists(select 1 from public.bgm_gyms where id=a.enrollment_gym_id and status='active'
   and (e.access_scope<>'single_gym' or single_gym_pricing_enabled))
 then raise exception 'Gym or purchased access unavailable.'; end if;
 staff_name:=nullif(btrim(u.display_name),'');
 if staff_name is null then raise exception 'Activating staff name required.'; end if;

 -- All final checks precede any shared writes. Same identity cannot occur in
 -- two participants and each candidate card must belong to this preparation.
 if (select count(distinct upper(regexp_replace(coalesce(v->'person'->>'idNumber',''),'[^[:alnum:]]','','g')))
     from jsonb_array_elements(pr.snapshot->'participants') v)<>e.participant_count
 then raise exception 'Duplicate participant identity.'; end if;
 for n in 1..e.participant_count loop
  print_person:=pr.snapshot->'participants'->(n-1);
  person:=print_person->'person';review:=print_person->'review';code:=review->>'barcode';
  if person is distinct from a.participant_payload->(n-1) or (print_person->>'participantOrder')::integer is distinct from n
   or review->'idVerified' is distinct from 'true'::jsonb or (e.membership_type='student' and review->'studentVerified' is distinct from 'true'::jsonb)
   or (print_person->'guardianRequired'='true'::jsonb and (not (n=any(sig.guardian_orders)) or review->'guardianPresent' is distinct from 'true'::jsonb))
   or not (n=any(sig.applicant_orders)) then raise exception 'Participant or signature review mismatch.'; end if;
  if e.membership_type='couples' and ((person->>'dateOfBirth')::date>today-interval '18 years' or pr.snapshot->'sameAddressVerified' is distinct from 'true'::jsonb)
   then raise exception 'Couples eligibility mismatch.'; end if;
  if not public.bgm_online_shared_identity_clear(person->>'idNumber') then raise exception 'Identity exists in a member or ordinary pending application.'; end if;
  if not exists(select 1 from public.bgm_online_candidate_cards where application_id=a.application_id and participant_order=n and barcode=code)
   or not public.bgm_online_shared_card_clear(code) then raise exception 'Candidate card changed or unavailable.'; end if;
  path:=p_photo_paths->>(n-1);
  if path is distinct from ('online/'||a.application_id::text||'/'||pr.id::text||'/'||n::text||'.webp')
   or not exists(select 1 from storage.objects where bucket_id='bgm-member-photos' and name=path)
   then raise exception 'Promoted official photo missing.'; end if;
 end loop;

 -- The following writes occur in one transaction. NO ordinary application,
 -- reception receipt, voucher, payment amount or payment timestamp is created.
 insert into public.bgm_memberships(application_id,membership_type,duration_key,start_date,expiry_date,enrollment_gym_id,status,activation_staff_name,activated_by_system_user_id)
 values(null,e.membership_type,e.duration_key,today,pr.expires_on,a.enrollment_gym_id,'active',staff_name,p_actor)
 returning id into membership_id;
 for n in 1..e.participant_count loop
  print_person:=pr.snapshot->'participants'->(n-1);
  person:=print_person->'person';review:=print_person->'review';code:=review->>'barcode';
  path:=p_photo_paths->>(n-1);
  insert into public.bgm_members(full_name,first_name,last_name,email,phone,status,enrollment_date,membership_period,membership_expiry,
    address_line_1,address_line_2,town,postcode,id_number,date_of_birth,next_of_kin,enrollment_gym_id,official_photo_path,access_scope,access_gym_id)
  values(btrim((person->>'firstName')||' '||(person->>'lastName')),btrim(person->>'firstName'),btrim(person->>'lastName'),
    nullif(lower(btrim(person->>'email')),''),nullif(btrim(person->>'phone'),''),'active',today,e.duration_key,pr.expires_on,
    nullif(btrim(person->>'addressLine1'),''),nullif(btrim(person->>'addressLine2'),''),nullif(btrim(person->>'town'),''),nullif(btrim(person->>'postcode'),''),
    nullif(btrim(person->>'idNumber'),''),(person->>'dateOfBirth')::date,nullif(btrim(person->>'nextOfKin'),''),a.enrollment_gym_id,path,e.access_scope,e.access_gym_id)
  returning id,bgm_members.member_number into member_id,member_number;
  insert into public.bgm_member_card_credentials(barcode_value,member_id,application_member_id,status,activated_at,created_by_system_user_id)
  values(code,member_id,null,'active',completed,p_actor) returning id into card_id;
  insert into public.bgm_member_official_photos(member_id,application_member_id,object_path,source,system_user_id,gym_id,staff_name)
  values(member_id,null,path,'new_membership',p_actor,a.enrollment_gym_id,staff_name);
  insert into public.bgm_membership_members(membership_id,member_id,member_role)
  values(membership_id,member_id,case when n=1 then 'primary' else 'partner' end);
  member_rows:=member_rows||jsonb_build_array(jsonb_build_object('memberId',member_id,'memberNumber',member_number,'cardCredentialId',card_id,
   'cardBarcode',code,'participantOrder',n));
 end loop;
 update public.bgm_online_entitlements set redeemed_at=completed,redeemed_by=p_actor where id=e.id and redeemed_at is null;
 if not found then raise exception 'Entitlement already redeemed.'; end if;
 insert into public.bgm_online_entitlement_events(entitlement_id,application_id,event_type,actor_id,gym_id)
 values(e.id,a.application_id,'redeemed',p_actor,a.enrollment_gym_id);
 insert into public.bgm_online_completions(application_id,entitlement_id,print_id,membership_id,gym_id,order_reference,slot_number,
   membership_type,duration_key,access_scope,access_gym_id,participant_count,historical_paid_cents,completed_at,activated_by,starts_on,expires_on,members)
 values(a.application_id,e.id,pr.id,membership_id,a.enrollment_gym_id,a.order_reference,e.slot_number,e.membership_type,e.duration_key,e.access_scope,
   e.access_gym_id,e.participant_count,e.paid_cents,completed,p_actor,today,pr.expires_on,member_rows);
 update public.bgm_online_application_requests set status='activated',revision=revision+1 where application_id=a.application_id;
 return jsonb_build_object('applicationId',a.application_id,'membershipId',membership_id,'members',member_rows,
   'completedAt',completed,'idempotent',false,'amountToCollectCents',0);
end;
$$;
revoke all on function public.bgm_online_shared_card_clear(text),public.bgm_online_shared_identity_clear(text) from public,anon,authenticated;
grant execute on function public.bgm_online_shared_card_clear(text),public.bgm_online_shared_identity_clear(text) to service_role;
-- No callable activation RPC until review and a separate, explicit release migration.
revoke all on function public.bgm_online_activate_signed_request(uuid,uuid,uuid,jsonb) from public,anon,authenticated,service_role;
commit;
