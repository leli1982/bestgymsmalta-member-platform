-- DRAFT ONLY. Install only after review on TEST. Provision private storage bucket
-- bgm-online-preparation-photos using Storage API, maximum 1500000 bytes, image/webp.
-- No shared member, membership, payment, fingerprint or card writes.
begin;
set local lock_timeout='3s';
set local statement_timeout='30s';
create table public.bgm_online_preparations (
 application_id uuid primary key references public.bgm_online_application_requests(application_id),
 entitlement_id uuid not null unique references public.bgm_online_entitlements(id),
 prepared_by uuid not null references public.bgm_system_users(id),
 gym_id text not null references public.bgm_gyms(id),
 prepared_at timestamptz not null default clock_timestamp(),
 application_revision bigint not null,
 same_address_verified boolean not null,
 participant_snapshot jsonb not null check(jsonb_typeof(participant_snapshot)='array')
);
-- Candidate claims protect only against other ONLINE preparations. No ordinary
-- card reservations are made. Activation must recheck all shared conflicts,
-- and must atomically claim the actual shared credential.
create table public.bgm_online_candidate_cards (
 barcode text primary key check(barcode=upper(barcode)),
 application_id uuid not null references public.bgm_online_preparations(application_id),
 participant_order smallint not null check(participant_order in (1,2)),
 unique(application_id,participant_order)
);
alter table public.bgm_online_preparations enable row level security;
alter table public.bgm_online_candidate_cards enable row level security;
revoke all on public.bgm_online_preparations,public.bgm_online_candidate_cards from public,anon,authenticated,service_role;
grant select,insert on public.bgm_online_preparations,public.bgm_online_candidate_cards to service_role;

-- Read-only checks mirror shared release/scanner conflict sources without
-- invoking a Super Admin mutation or changing the ordinary scanner.
create function public.bgm_online_candidate_card_available(p_barcode text)
returns boolean language sql stable security invoker set search_path=''
as $$
 select p_barcode is not null and p_barcode ~ '^[A-Z0-9][A-Z0-9-]{0,127}$'
 and p_barcode not like 'BGM%' and p_barcode not like 'RETIRED-%'
 and not exists(select 1 from public.bgm_member_card_credentials where upper(barcode_value)=p_barcode)
 and not exists(select 1 from public.bgm_legacy_card_claims where upper(scan3)=p_barcode and assignment_status='active')
 and not exists(select 1 from public.bgm_members where upper(member_number)=p_barcode or upper(legacy_pk_customer)=p_barcode)
 and not exists(select 1 from public.bgm_pending_legacy_card_verifications where upper(scan3)=p_barcode and status='pending')
 and not exists(select 1 from public.bgm_card_conflict_reviews where upper(scan3)=p_barcode and status='unresolved')
 and not exists(select 1 from public.bgm_nfc_cards where upper(card_uid)=p_barcode)
 and not exists(select 1 from public.bgm_online_candidate_cards where barcode=p_barcode)
$$;
create function public.bgm_online_prepare_request(p_application_id uuid,p_actor uuid,p_expected_revision bigint,
 p_same_address_verified boolean,p_reviews jsonb)
returns uuid language plpgsql security invoker set search_path=''
as $$
declare
 a public.bgm_online_application_requests%rowtype;
 u public.bgm_system_users%rowtype;
 e public.bgm_online_entitlements%rowtype;
 person jsonb; review jsonb; code text; path text; n integer;
 minor boolean; submitted_on date;
 prepared jsonb:='[]'::jsonb;
begin
 select * into u from public.bgm_system_users where id=p_actor and active=true;
 if not found or u.role<>'gym_staff' or u.is_super_admin then raise exception 'Enrollment gym staff required.'; end if;
 perform public.bgm_online_require_enabled(u.gym_id);
 select * into a from public.bgm_online_application_requests where application_id=p_application_id for update;
 if not found or a.enrollment_gym_id is distinct from u.gym_id or a.status<>'verified'
  or a.revision is distinct from p_expected_revision then raise exception 'Application changed or unavailable.'; end if;
 submitted_on:=(a.created_at at time zone 'Europe/Malta')::date;
 perform pg_advisory_xact_lock(hashtextextended('bgm-online-order:'||a.order_reference,0));
 select * into e from public.bgm_online_entitlements where application_id=a.application_id and redeemed_at is null for update;
 if not found or e.membership_type<>a.membership_type or e.duration_key<>a.duration_key
  or e.access_scope<>a.access_scope or e.access_gym_id is distinct from a.access_gym_id
  or e.participant_count<>jsonb_array_length(a.participant_payload) then raise exception 'Verified purchase reservation required.'; end if;
 if p_reviews is null or jsonb_typeof(p_reviews)<>'array' or jsonb_array_length(p_reviews)<>e.participant_count then
  raise exception 'Every applicant must be prepared.'; end if;
 if e.participant_count=2 and p_same_address_verified is distinct from true then raise exception 'Same-address verification required.'; end if;
 for n in 1..e.participant_count loop
  person:=a.participant_payload->(n-1);review:=p_reviews->(n-1);
  if nullif(btrim(person->>'idNumber'),'') is null or public.bgm_classify_membership_identity(person->>'idNumber')->>'state' is distinct from 'clear' then
   raise exception 'Existing member or invalid identity. Refer to reception renewal workflow.'; end if;
  if (person->>'dateOfBirth')::date>submitted_on then raise exception 'Invalid date of birth.'; end if;
  minor:=(person->>'dateOfBirth')::date>submitted_on-interval '18 years';
  if review->'idVerified' is distinct from 'true'::jsonb
   or (a.membership_type='student' and review->'studentVerified' is distinct from 'true'::jsonb)
   or (minor and (a.membership_type='couples' or review->'guardianPresent' is distinct from 'true'::jsonb
     or jsonb_typeof(person->'guardian') is distinct from 'object')) then raise exception 'Applicant verification incomplete.'; end if;
  code:=review->>'barcode';path:=review->>'photoPath';
  if not public.bgm_online_candidate_card_available(code) then raise exception 'Physical card not available. Scan another card.'; end if;
  if path is null or path !~ ('^'||a.application_id::text||'/[0-9a-f-]{36}/'||n::text||'\.webp$')
   or not exists(select 1 from storage.objects where bucket_id='bgm-online-preparation-photos' and name=path) then
   raise exception 'Official photo missing.'; end if;
  prepared:=prepared||jsonb_build_array(jsonb_build_object('participantOrder',n,'barcode',code,'photoPath',path,
   'idVerified',true,'studentVerified',a.membership_type='student','guardianPresent',minor,'under18',minor));
 end loop;
 insert into public.bgm_online_preparations(application_id,entitlement_id,prepared_by,gym_id,application_revision,same_address_verified,participant_snapshot)
 values(a.application_id,e.id,p_actor,u.gym_id,a.revision,e.participant_count=2,prepared);
 insert into public.bgm_online_candidate_cards(barcode,application_id,participant_order)
 select v->>'barcode',a.application_id,(v->>'participantOrder')::smallint from jsonb_array_elements(prepared) v;
 update public.bgm_online_application_requests set status='prepared',revision=revision+1 where application_id=a.application_id;
 return a.application_id;
end;
$$;
revoke all on function public.bgm_online_candidate_card_available(text) from public,anon,authenticated;
revoke all on function public.bgm_online_prepare_request(uuid,uuid,bigint,boolean,jsonb) from public,anon,authenticated;
grant execute on function public.bgm_online_candidate_card_available(text) to service_role;
grant execute on function public.bgm_online_prepare_request(uuid,uuid,bigint,boolean,jsonb) to service_role;
commit;
