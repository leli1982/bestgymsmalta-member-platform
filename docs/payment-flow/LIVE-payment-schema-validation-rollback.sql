-- LIVE PAYMENT RELEASE CANDIDATE. DO NOT EXECUTE BEFORE THE APPROVED 23:00 MALTA WINDOW.
-- Requires explicit final release gates and exact production baseline.
-- Structural definitions only; never imports or copies TEST data.
begin;
set local lock_timeout='3s';
set local statement_timeout='120s';
set local check_function_bodies=on;
do $preflight$
begin
 if not exists (select 1 from public.bgm_end_of_day_reports where id='4482386d-2dad-488f-8b11-28b85c6ed8e5' and gym_id='bgm-marsascala' and business_date='2026-11-30') or exists (select 1 from public.bgm_end_of_day_reports where id='0589be1b-0dc8-4e3a-adae-b51b7ab29177') then raise exception 'Wrong environment; abort'; end if;
 if current_setting('server_version_num')::integer <150000 then raise exception 'Unsupported database version'; end if;
 if to_regclass('public.bgm_membership_payment_receipts') is not null or to_regclass('public.bgm_paid_membership_holds') is not null then raise exception 'Payment schema already present; abort'; end if;
 if (select count(*) from information_schema.columns where table_schema='public' and data_type='numeric' and (table_name,column_name) in (('bgm_discount_codes','percentage'),('bgm_membership_applications','discount_percentage_snapshot'),('bgm_legacy_member_voucher_corrections','voucher_percentage'),('bgm_member_refund_alerts','voucher_percentage')))<>4 then raise exception 'Decimal voucher baseline missing'; end if;
 if md5(pg_get_functiondef('public.bgm_activate_membership_application(uuid,text,uuid)'::regprocedure))<>'66f06d0472d3b84c04bb72732d66960d' then raise exception 'Activation baseline differs'; end if;
 if md5(pg_get_functiondef('public.bgm_submit_end_of_day(text,uuid,text,date,jsonb)'::regprocedure))<>'5d75da5f08a779e59ca0bca161e2e26e' then raise exception 'EOD baseline differs'; end if;
 if md5(pg_get_functiondef('public.bgm_submit_combined_end_of_day(text,uuid,text,date,jsonb,integer,integer,text,integer,timestamptz,integer,integer,integer)'::regprocedure))<>'d6307bc202ff2728ebc4540392966ce8' then raise exception 'Combined EOD baseline differs'; end if;
 if md5(pg_get_functiondef('public.bgm_reserve_membership_application_numbers(uuid,uuid)'::regprocedure))<>'587bc3875cfcac0beacb5660ca808be6' then raise exception 'Number reservation baseline differs'; end if;
end;
$preflight$;

-- SOURCE: 01-payment-receipt-draft.sql
-- DRAFT ONLY. Do not execute until all payment/activation, EOD and UI gates
-- in payment-print-sign-activate-release-contract.md are complete.
-- This first part establishes an immutable payment receipt and evidence model.
-- It deliberately does not enable a payable state or replace an existing RPC.
-- The final release migration must combine this with the reviewed state
-- transition, voucher capacity, card/participant locks and EOD changes.

create table public.bgm_membership_payment_receipts (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null unique
    references public.bgm_membership_applications(id) on delete restrict,
  collecting_gym_id text not null references public.bgm_gyms(id) on delete restrict,
  collected_by_system_user_id uuid not null, -- immutable historical actor identifier
  collecting_staff_name text not null check (length(btrim(collecting_staff_name)) between 1 and 120),
  received_at timestamptz not null,
  business_date date not null,
  payment_method text not null check (payment_method in ('cash','card','other')),
  payment_other_text text,
  currency text not null default 'EUR' check (currency='EUR'),
  base_price_cents integer not null check (base_price_cents >= 0),
  discount_amount_cents integer not null check (discount_amount_cents >= 0),
  final_amount_cents integer not null check (final_amount_cents >= 0),
  reimbursement_cents integer not null check (reimbursement_cents >= 0),
  voucher_id uuid references public.bgm_discount_codes(id) on delete restrict,
  voucher_code text,
  voucher_percentage numeric check (voucher_percentage is null or (voucher_percentage between 0 and 100 and voucher_percentage=trunc(voucher_percentage,2))),
  voucher_terms jsonb,
  voucher_approval_id uuid,
  extension_months integer not null default 0 check (extension_months between 0 and 120),
  extension_days integer not null default 0 check (extension_days between 0 and 365),
  application_kind text not null check (application_kind in ('new','renewal')),
  membership_type text not null check (membership_type in ('single','student','couples')),
  duration_key text not null,
  price_catalog_version_id uuid not null references public.bgm_membership_price_catalog_versions(id) on delete restrict,
  access_scope text not null check (access_scope in ('network','neptunes_only','single_gym')),
  access_gym_id text references public.bgm_gyms(id) on delete restrict,
  starts_on date not null,
  base_expires_on date not null,
  expires_on date not null,
  -- Receipt terms are immutable. These three milestones are written only by
  -- restricted RPCs. Signing and activation must occur in the same transaction.
  printed_at timestamptz,
  printed_by_system_user_id uuid,
  signed_at timestamptz,
  signed_by_system_user_id uuid,
  activated_at timestamptz,
  check (business_date = (received_at at time zone 'Europe/Malta')::date),
  check (base_price_cents = discount_amount_cents::bigint + final_amount_cents),
  check ((payment_method='other' and nullif(btrim(payment_other_text),'') is not null)
    or (payment_method<>'other' and payment_other_text is null)),
  check ((access_scope='network' and access_gym_id is null)
    or (access_scope<>'network' and access_gym_id is not null)),
  check (base_expires_on >= starts_on and expires_on >= base_expires_on),
  check ((voucher_id is null and voucher_code is null and voucher_percentage is null
      and voucher_terms is null and voucher_approval_id is null
      and discount_amount_cents=0 and reimbursement_cents=0
      and extension_months=0 and extension_days=0 and expires_on=base_expires_on)
    or (voucher_id is not null and voucher_code is not null and voucher_percentage between 0 and 100
      and voucher_percentage is not null and voucher_terms is not null)),
  check (expires_on = public.bgm_add_voucher_months(base_expires_on,extension_months)+extension_days),
  check ((printed_at is null and printed_by_system_user_id is null)
    or (printed_at is not null and printed_by_system_user_id is not null and printed_at>=received_at)),
  check ((signed_at is null and signed_by_system_user_id is null)
    or (signed_at is not null and signed_by_system_user_id is not null and printed_at is not null and signed_at>=printed_at)),
  check (activated_at is null or (signed_at is not null and activated_at>=signed_at))
);
alter table public.bgm_membership_payment_receipts enable row level security;
revoke all on table public.bgm_membership_payment_receipts from public,anon,authenticated;
grant select,insert,update on table public.bgm_membership_payment_receipts to service_role;
create index bgm_payment_receipts_gym_received_idx
  on public.bgm_membership_payment_receipts(collecting_gym_id,received_at);
create index bgm_payment_receipts_reserved_voucher_idx
  on public.bgm_membership_payment_receipts(voucher_id)
  where activated_at is null and voucher_id is not null;

-- Freeze the receipt regardless of whether a request is retried or a second
-- client tries to change the application. No deleting or replacing receipts.
create function public.bgm_guard_membership_payment_receipt() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op='DELETE' then raise exception 'A payment receipt cannot be deleted.'; end if;
  if (to_jsonb(new)-array['printed_at','printed_by_system_user_id','signed_at','signed_by_system_user_id','activated_at'])
      is distinct from
     (to_jsonb(old)-array['printed_at','printed_by_system_user_id','signed_at','signed_by_system_user_id','activated_at']) then
    raise exception 'A recorded payment cannot be changed.';
  end if;
  if (old.printed_at is not null and
      (new.printed_at is distinct from old.printed_at or new.printed_by_system_user_id is distinct from old.printed_by_system_user_id))
    or (old.signed_at is not null and
      (new.signed_at is distinct from old.signed_at or new.signed_by_system_user_id is distinct from old.signed_by_system_user_id))
    or (old.activated_at is not null and new.activated_at is distinct from old.activated_at) then
    raise exception 'Recorded signature or activation evidence cannot be changed.';
  end if;
  return new;
end;
$$;
create trigger bgm_guard_membership_payment_receipt
  before update or delete on public.bgm_membership_payment_receipts
  for each row execute function public.bgm_guard_membership_payment_receipt();

-- No state changes or function replacement in this draft. The complete
-- release must add atomic receipt creation, application/participant/credential
-- freezes, voucher reservation capacity, print confirmation, signed activation,
-- and receipt-based End of Day before exposing the new workflow.


-- SOURCE: 03-paid-application-guards-draft.sql
-- DRAFT ONLY. Review with the other payment-flow SQL parts; do not apply
-- this independently. The final migration must be atomic.

alter table public.bgm_membership_applications
  drop constraint bgm_membership_applications_status_check,
  add constraint bgm_membership_applications_status_check
    check (status in ('draft','submitted','awaiting_payment','paid_pending_signature','activated','cancelled'));

-- Durable application/participant locks. The receipt is inserted before
-- paid status, and before the holds. Released holds remain as audit evidence.
create table public.bgm_paid_membership_holds (
  id uuid primary key default gen_random_uuid(),
  receipt_id uuid not null references public.bgm_membership_payment_receipts(id) on delete restrict,
  participant_id uuid not null references public.bgm_membership_application_members(id) on delete restrict,
  existing_member_id uuid, -- historical identifier; pending guard protects deletion
  barcode text not null check (btrim(barcode)<>''),
  existing_expiry date,
  existing_active_card_id uuid,
  released_at timestamptz,
  unique(receipt_id,participant_id)
);
alter table public.bgm_paid_membership_holds enable row level security;
revoke all on table public.bgm_paid_membership_holds from public,anon,authenticated;
grant select,insert,update on table public.bgm_paid_membership_holds to service_role;
create unique index bgm_paid_pending_member_hold on public.bgm_paid_membership_holds(existing_member_id)
  where released_at is null and existing_member_id is not null;
create unique index bgm_paid_pending_card_hold on public.bgm_paid_membership_holds(lower(btrim(barcode)))
  where released_at is null;
create index bgm_paid_pending_participant_hold on public.bgm_paid_membership_holds(participant_id)
  where released_at is null;

-- Prevent old activation paths or admin voucher corrections from consuming
-- capacity already promised to a paid application. The voucher row is locked
-- by UPDATE, and new payment holds use that same lock. The paid activation
-- converts its reservation first, then increments successful_uses atomically.
create function public.bgm_guard_reserved_voucher_capacity() returns trigger
language plpgsql set search_path = '' as $$
declare reservations bigint;
begin
  if new.max_uses is null then return new; end if;
  if new.successful_uses > old.successful_uses or new.max_uses is distinct from old.max_uses then
    select count(*) into reservations from public.bgm_membership_payment_receipts
      where voucher_id=new.id and activated_at is null;
    if reservations>0 and new.successful_uses::bigint+reservations>new.max_uses then
      raise exception 'Discount code capacity is reserved by paid memberships.';
    end if;
  end if;
  return new;
end;
$$;
create trigger bgm_guard_reserved_voucher_capacity before update of successful_uses,max_uses on public.bgm_discount_codes
for each row execute function public.bgm_guard_reserved_voucher_capacity();

-- No cancellation, price/date/identity/voucher change, deletion or conversion
-- back to unpaid after payment. Only the signed activation transaction may
-- leave the pending state. Existing historical activated records are untouched.
create function public.bgm_guard_paid_membership_application() returns trigger
language plpgsql set search_path = '' as $$
declare r public.bgm_membership_payment_receipts%rowtype;
begin
  if tg_op='DELETE' then
    if old.status='paid_pending_signature' then raise exception 'Paid application cannot be deleted.'; end if;
    return old;
  end if;
  if tg_op='INSERT' then
    if new.status='paid_pending_signature' then raise exception 'Use the payment recording transaction.'; end if;
    return new;
  end if;
  if old.status='paid_pending_signature' then
    select * into r from public.bgm_membership_payment_receipts where application_id=old.id;
    if not found then raise exception 'Paid application is missing its receipt.'; end if;
    if new.status='activated' then
      if r.signed_at is null or r.activated_at is null or new.activated_at is distinct from r.activated_at
        or not exists(select 1 from public.bgm_memberships where application_id=old.id) then
        raise exception 'Signed paid form is required before activation.';
      end if;
      if (to_jsonb(new)-array['status','activated_at','reviewed_by_system_user_id','updated_at'])
        is distinct from (to_jsonb(old)-array['status','activated_at','reviewed_by_system_user_id','updated_at']) then
        raise exception 'Paid membership details cannot change during activation.';
      end if;
    elsif new.status<>'paid_pending_signature'
      or (to_jsonb(new)-'updated_at') is distinct from (to_jsonb(old)-'updated_at') then
      raise exception 'Payment has been recorded. Resume the paid application instead of editing or cancelling it.';
    end if;
  elsif new.status='paid_pending_signature' then
    if old.status not in ('submitted','awaiting_payment') then raise exception 'Application is not awaiting payment.'; end if;
    select * into r from public.bgm_membership_payment_receipts where application_id=new.id;
    if not found or r.activated_at is not null or r.signed_at is not null
      or new.payment_received_at is distinct from r.received_at
      or new.payment_business_date is distinct from r.business_date
      or new.payment_method is distinct from r.payment_method
      or new.payment_other_text is distinct from r.payment_other_text
      or new.payment_staff_name is distinct from r.collecting_staff_name
      or new.payment_system_user_id is distinct from r.collected_by_system_user_id
      or new.enrollment_gym_id is distinct from r.collecting_gym_id
      or new.application_kind is distinct from r.application_kind
      or new.membership_type is distinct from r.membership_type
      or new.duration_key is distinct from r.duration_key
      or new.price_catalog_version_id is distinct from r.price_catalog_version_id
      or new.currency is distinct from r.currency
      or new.access_scope is distinct from r.access_scope
      or new.access_gym_id is distinct from r.access_gym_id
      or new.base_price_cents is distinct from r.base_price_cents
      or new.discount_amount_cents is distinct from r.discount_amount_cents
      or new.final_amount_cents is distinct from r.final_amount_cents
      or new.discount_reimbursement_cents_snapshot is distinct from r.reimbursement_cents
      or new.discount_code_id is distinct from r.voucher_id
      or new.discount_code_snapshot is distinct from r.voucher_code
      or new.discount_percentage_snapshot is distinct from r.voucher_percentage
      or new.voucher_terms_snapshot is distinct from (case when r.voucher_terms ? 'extensionMonths' then r.voucher_terms else null end)
      or new.voucher_extension_months_snapshot is distinct from r.extension_months
      or new.voucher_extension_days_snapshot is distinct from r.extension_days
      or new.start_date is distinct from r.starts_on
      or new.expiry_date is distinct from r.expires_on then
      raise exception 'Paid application does not match the recorded receipt.';
    end if;
    if (select count(*) from public.bgm_paid_membership_holds where receipt_id=r.id and released_at is null)
      <> (select count(*) from public.bgm_membership_application_members where application_id=new.id) then
      raise exception 'Paid participant and card holds are required.';
    end if;
  end if;
  return new;
end;
$$;
create trigger bgm_guard_paid_membership_application
  before insert or update or delete on public.bgm_membership_applications
  for each row execute function public.bgm_guard_paid_membership_application();

-- Serialise participant mutations against the payment transaction's parent
-- lock. During the signed activation transaction the only permitted change
-- to the participant is the actual guardian co-sign evidence.
create function public.bgm_guard_paid_membership_participant() returns trigger
language plpgsql set search_path = '' as $$
declare aid uuid; app_status text; r public.bgm_membership_payment_receipts%rowtype;
begin
  if tg_op='UPDATE' and new.application_id is distinct from old.application_id then
    raise exception 'Membership participants cannot be reassigned.';
  end if;
  if tg_op='INSERT' then aid:=new.application_id; else aid:=old.application_id; end if;
  select status into app_status from public.bgm_membership_applications where id=aid for update;
  if app_status='paid_pending_signature' then
    select * into r from public.bgm_membership_payment_receipts where application_id=aid;
    if tg_op<>'UPDATE' or r.signed_at is null then raise exception 'Paid membership participants are locked.'; end if;
    if (to_jsonb(new)-array['guardian_cosign_verified_at','guardian_cosign_verified_by_system_user_id','updated_at'])
      is distinct from (to_jsonb(old)-array['guardian_cosign_verified_at','guardian_cosign_verified_by_system_user_id','updated_at'])
      or new.guardian_cosign_verified_at is distinct from r.signed_at
      or new.guardian_cosign_verified_by_system_user_id is distinct from r.signed_by_system_user_id then
      raise exception 'Paid participant details cannot be changed.';
    end if;
  end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end;
$$;
create trigger bgm_guard_paid_membership_participant
  before insert or update or delete on public.bgm_membership_application_members
  for each row execute function public.bgm_guard_paid_membership_participant();

-- Paid renewals retain their existing membership until signing. The member
-- row lock in payment recording serialises this check with renewal/admin
-- writes. Keep ordinary expiry-status normalisation and unrelated contact
-- editing working, while protecting membership and verified identity fields.
create function public.bgm_guard_paid_renewal_member() returns trigger
language plpgsql set search_path = '' as $$
begin
  if exists(select 1 from public.bgm_paid_membership_holds h
    join public.bgm_membership_payment_receipts r on r.id=h.receipt_id
    where h.existing_member_id=old.id and h.released_at is null and r.signed_at is null) then
    if tg_op='DELETE' then raise exception 'Member has a paid renewal awaiting signature.'; end if;
    if row(new.membership_expiry,new.membership_period,new.enrollment_date,new.enrollment_gym_id,
      new.date_of_birth,new.member_number)
      is distinct from row(old.membership_expiry,old.membership_period,old.enrollment_date,old.enrollment_gym_id,
      old.date_of_birth,old.member_number) then
      raise exception 'Member has a paid renewal awaiting signature.';
    end if;
  end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end;
$$;
create trigger bgm_guard_paid_renewal_member before update or delete on public.bgm_members
for each row execute function public.bgm_guard_paid_renewal_member();

-- Protect the reserved physical card and any active card attached to a
-- paid renewal. Acquire the same locks before checking/inserting holds.
-- A lock-order conflict rolls back one request instead of losing payment/card
-- integrity. The final integration test must exercise concurrent replacements.
create function public.bgm_guard_paid_membership_card() returns trigger
language plpgsql set search_path = '' as $$
declare
  old_member uuid; new_member uuid; old_participant uuid; new_participant uuid;
  old_barcode text; new_barcode text; key_text text;
begin
  if tg_op<>'INSERT' then old_member:=old.member_id; old_participant:=old.application_member_id; old_barcode:=lower(btrim(old.barcode_value)); end if;
  if tg_op<>'DELETE' then new_member:=new.member_id; new_participant:=new.application_member_id; new_barcode:=lower(btrim(new.barcode_value)); end if;
  -- Same ordering for two-barcode changes; case-insensitive hold protection.
  for key_text in select distinct k from unnest(array[old_barcode,new_barcode]) k where k is not null order by k loop
    perform pg_advisory_xact_lock(hashtextextended('bgm-paid-card:'||key_text,0));
  end loop;
  perform 1 from public.bgm_members where id in (old_member,new_member) order by id for update;
  perform 1 from public.bgm_membership_applications a
    where a.id in (select p.application_id from public.bgm_membership_application_members p where p.id in (old_participant,new_participant))
    order by a.id for update;
  if exists(select 1 from public.bgm_paid_membership_holds h join public.bgm_membership_payment_receipts r on r.id=h.receipt_id
     where h.released_at is null and r.signed_at is null
       and (h.existing_member_id in (old_member,new_member)
          or h.participant_id in (old_participant,new_participant)
          or lower(btrim(h.barcode)) in (old_barcode,new_barcode))) then
    raise exception 'Physical card is held for a paid membership awaiting signature.';
  end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end;
$$;
create trigger bgm_guard_paid_membership_card before insert or update or delete on public.bgm_member_card_credentials
for each row execute function public.bgm_guard_paid_membership_card();

-- The payment RPC populates holds before changing application status;
-- the signed activation verifies and releases them atomically.
-- Review performance and lock ordering in TEST before enabling any new route.


-- SOURCE: 02-record-payment-draft.sql
-- DRAFT ONLY; not a runnable standalone migration.
-- Depends on 01 receipt schema and pending-state/freeze/capacity guards.
-- New online staff path only. Legacy/offline activation remains unchanged
-- until the complete migration, APIs and staff UI are tested together.

create function public.bgm_record_membership_payment(
  p_application_id uuid,
  p_payment_method text,
  p_payment_other_text text,
  p_payment_staff_name text,
  p_discount_code text,
  p_system_user_id uuid,
  p_expected_application_updated_at timestamptz,
  p_expected_final_amount_cents integer,
  p_voucher_quote jsonb,
  p_expected_participant_revisions jsonb
) returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  a public.bgm_membership_applications%rowtype;
  u record;
  part public.bgm_membership_application_members%rowtype;
  v public.bgm_discount_codes%rowtype;
  receipt public.bgm_membership_payment_receipts%rowtype;
  c public.bgm_membership_price_catalog_versions%rowtype;
  rate public.bgm_membership_price_entries%rowtype;
  member_row public.bgm_members%rowtype;
  card_row public.bgm_member_card_credentials%rowtype;
  reserved_count bigint;
  hold_barcode text;
  original_card_id uuid;
  original_expiry date;
  expected_participant jsonb;
  reviewed_reserved_barcode text;
  reviewed_current_barcode text;
  participant_count integer;
  approval_id uuid;
  voucher_terms jsonb;
  method text := lower(btrim(coalesce(p_payment_method,'')));
  other_text text := nullif(btrim(coalesce(p_payment_other_text,'')),'');
  staff text := nullif(btrim(coalesce(p_payment_staff_name,'')),'');
  requested_code text := upper(btrim(coalesce(p_discount_code,'')));
  collected_at timestamptz;
  today date;
  final_cents integer;
  discount_cents integer := 0;
  reimbursement_cents integer := 0;
  extension_months integer := 0;
  extension_days integer := 0;
  final_expiry date;
begin
  if p_application_id is null or p_system_user_id is null or staff is null
    or length(staff)>120 or method not in ('cash','card','other')
    or (method='other' and other_text is null)
    or length(coalesce(other_text,''))>250
    or p_expected_final_amount_cents is null or p_expected_final_amount_cents<0
    or p_expected_application_updated_at is null then
    raise exception 'Payment details and reviewed quote are required.';
  end if;
  if method<>'other' then other_text:=null; end if;
  select id,gym_id,is_super_admin into u from public.bgm_system_users where id=p_system_user_id and active=true;
  if not found then raise exception 'Payment staff account is not active.'; end if;
  select * into a from public.bgm_membership_applications where id=p_application_id for update;
  if not found then raise exception 'Membership application was not found.'; end if;
  if not u.is_super_admin and u.gym_id is distinct from a.enrollment_gym_id then
    raise exception 'This application belongs to another gym.';
  end if;

  -- Network retry: same application and same payment terms means same receipt.
  -- Never accept a different method, amount or voucher on a recorded payment.
  select * into receipt from public.bgm_membership_payment_receipts where application_id=a.id;
  if found then
    if receipt.payment_method is distinct from method
      or receipt.payment_other_text is distinct from other_text
      or receipt.final_amount_cents is distinct from p_expected_final_amount_cents
      or upper(coalesce(receipt.voucher_code,'')) is distinct from requested_code then
      raise exception 'Payment is already recorded. Resume the paid application instead.';
    end if;
    return jsonb_build_object('receiptId',receipt.id,'applicationId',a.id,'status',a.status,
      'paymentReceivedAt',receipt.received_at,'finalAmountCents',receipt.final_amount_cents,
      'expiryDate',receipt.expires_on,'idempotent',true);
  end if;

  if a.status not in ('submitted','awaiting_payment') or a.payment_received_at is not null then
    raise exception 'Membership application is not awaiting payment.';
  end if;
  if a.application_source='offline_staff' then raise exception 'Offline payment requires its existing synchronisation workflow.'; end if;
  if a.updated_at is distinct from p_expected_application_updated_at then
    raise exception 'Application has changed. Review it again before taking payment.';
  end if;
  if a.application_source='tablet' and a.reviewed_by_system_user_id is null then
    raise exception 'Confirm the online application review before taking payment.';
  end if;
  if a.start_date is null or a.expiry_date is null or a.expiry_date<a.start_date then
    raise exception 'Valid membership dates are required.';
  end if;
  if a.price_catalog_version_id is null or a.base_price_cents is null then
    raise exception 'Review the membership price before taking payment.';
  end if;
  select * into c from public.bgm_membership_price_catalog_versions where id=a.price_catalog_version_id;
  if not found or c.status not in ('published','retired') or c.access_scope is distinct from a.access_scope
    or c.gym_id is distinct from a.access_gym_id then raise exception 'Application access price catalogue is invalid.'; end if;
  select * into rate from public.bgm_membership_price_entries where catalog_version_id=c.id
    and membership_type=a.membership_type and duration_key=a.duration_key;
  if not found or rate.amount_cents is distinct from a.base_price_cents or rate.currency is distinct from a.currency then
    raise exception 'Application price snapshot is invalid.';
  end if;

  -- Synchronise receipt booking with atomic End of Day close. Time is taken
  -- after obtaining the lock; a waiting transaction cannot backdate takings.
  perform pg_advisory_xact_lock(hashtextextended('bgm-eod:'||a.enrollment_gym_id,0));
  collected_at:=clock_timestamp();
  today:=(collected_at at time zone 'Europe/Malta')::date;
  -- Existing voucher quote helpers use transaction-start now(). Require a
  -- fresh review if the transaction crosses Malta midnight while waiting.
  if today is distinct from (now() at time zone 'Europe/Malta')::date then
    raise exception 'Business date has changed. Review the price and voucher again.';
  end if;

  select count(*) into participant_count from public.bgm_membership_application_members where application_id=a.id;
  if participant_count <> (case when a.membership_type='couples' then 2 else 1 end) then
    raise exception 'Membership application has an invalid participant count.';
  end if;
  if a.membership_type='couples' and a.same_address_verified_at is null then
    raise exception 'Same-address verification is required.';
  end if;

  if p_expected_participant_revisions is null or jsonb_typeof(p_expected_participant_revisions)<>'array'
    or jsonb_array_length(p_expected_participant_revisions)<>participant_count then
    raise exception 'Reviewed participant details are required before taking payment.';
  end if;
  for part in select * from public.bgm_membership_application_members where application_id=a.id order by participant_order for update loop
    select value into expected_participant from jsonb_array_elements(p_expected_participant_revisions) where value->>'id'=part.id::text;
    if not found or (expected_participant->>'updatedAt')::timestamptz is distinct from part.updated_at then
      raise exception 'Participant details have changed. Review again before taking payment.';
    end if;
    select barcode_value into reviewed_reserved_barcode from public.bgm_member_card_credentials
      where application_member_id=part.id and status='reserved' for update;
    select barcode_value into reviewed_current_barcode from public.bgm_member_card_credentials
      where member_id=coalesce(part.existing_member_id,part.matched_member_id) and status='active' for update;
    if expected_participant->>'reservedBarcode' is distinct from reviewed_reserved_barcode
      or expected_participant->>'currentBarcode' is distinct from reviewed_current_barcode then
      raise exception 'Verified card has changed. Review again before taking payment.';
    end if;
    if part.existing_member_id is null and part.matched_member_id is not null and part.identity_match_state in ('active','expired_inactive') then
      raise exception 'Resolve the existing member identity before taking payment.';
    end if;
  end loop;

  -- Reserve BGM numbers before the paid copy can be printed; no permanent
  -- member, membership entitlement or active card is created by this call.
  perform public.bgm_reserve_membership_application_numbers(a.id,p_system_user_id);
  for part in select * from public.bgm_membership_application_members where application_id=a.id order by participant_order for update loop
    if part.id_verified_at is null then raise exception 'ID / passport verification is required.'; end if;
    if a.membership_type='student' and part.student_eligibility_verified_at is null then
      raise exception 'Student eligibility verification is required.';
    end if;
    if part.date_of_birth is null then raise exception 'Verified date of birth is required.'; end if;
    if part.under_18_at_submission or part.date_of_birth>(today-interval '18 years')::date then
      if part.guardian_present_verified_at is null or a.declaration_snapshot->'guardian' is null
        or nullif(btrim(coalesce(a.declaration_snapshot->'guardian'->>'body','')),'') is null
        or nullif(btrim(coalesce(part.guardian_name,'')),'') is null
        or nullif(btrim(coalesce(part.guardian_id_number,'')),'') is null
        or nullif(btrim(coalesce(part.guardian_relationship,'')),'') is null
        or nullif(btrim(coalesce(part.guardian_phone,'')),'') is null
        or nullif(btrim(coalesce(part.guardian_email,'')),'') is null
        or nullif(btrim(coalesce(part.guardian_address,'')),'') is null then
        raise exception 'Guardian presence and consent details are required before taking payment.';
      end if;
      -- Physical co-sign is confirmed only AFTER printing the paid form.
    end if;
    if part.existing_member_id is not null then
      select * into member_row from public.bgm_members where id=part.existing_member_id for update;
      if not found then raise exception 'Existing renewal member was not found.'; end if;
      if part.previous_expiry_date is not null and part.previous_expiry_date is distinct from member_row.membership_expiry then
        raise exception 'Previous membership expiry has changed. Review the renewal again.';
      end if;
      if member_row.date_of_birth is not null and part.date_of_birth is distinct from member_row.date_of_birth then
        raise exception 'Renewal date of birth differs from existing member record.';
      end if;
      if lower(coalesce(member_row.status,''))='active' and (member_row.membership_expiry is null or member_row.membership_expiry>=today)
         and part.identity_match_state='expired_inactive' then
        raise exception 'Existing matched member is active and must be reviewed again.';
      end if;
      if coalesce(part.renewal_card_action,'') not in ('keep','replace') or nullif(btrim(coalesce(part.renewal_scanned_barcode,'')),'') is null
        or part.renewal_card_verified_at is null then raise exception 'Renewal membership card must be scanned and verified.'; end if;
      perform pg_advisory_xact_lock(hashtextextended('bgm-paid-card:'||lower(btrim(part.renewal_scanned_barcode)),0));
      select * into card_row from public.bgm_member_card_credentials where member_id=part.existing_member_id and status='active' for update;
      if part.renewal_card_action='keep' then
        if found then
          if card_row.barcode_value is distinct from part.renewal_scanned_barcode then
            raise exception 'Verified renewal card no longer matches the active member card.';
          end if;
        elsif exists(select 1 from public.bgm_member_card_credentials where lower(btrim(barcode_value))=lower(btrim(part.renewal_scanned_barcode))) then
          raise exception 'Verified renewal card is already registered to another credential.';
        end if;
      else
        select * into card_row from public.bgm_member_card_credentials where application_member_id=part.id and status='reserved'
          and barcode_value=part.renewal_scanned_barcode for update;
        if not found then raise exception 'Reserved renewal replacement card is required.'; end if;
      end if;
      if exists(select 1 from public.bgm_paid_membership_holds where existing_member_id=part.existing_member_id and released_at is null) then
        raise exception 'This member already has a paid renewal awaiting signature.';
      end if;
    else
      if part.reserved_member_number is null then
        -- A renewal can exceptionally include a new participant. Reserve the
        -- same number the existing activation would otherwise allocate later.
        update public.bgm_membership_application_members set reserved_member_number=public.bgm_next_member_number(), updated_at=clock_timestamp()
          where id=part.id and reserved_member_number is null returning * into part;
        if not found then raise exception 'Reserved BGM membership number is required.'; end if;
        insert into public.bgm_audit_log(system_user_id,context_gym_id,action_key,entity_type,entity_id,after_data)
          values(p_system_user_id,a.enrollment_gym_id,'membership.application.member_number_reserved','membership_application',a.id::text,
          jsonb_build_object('participantId',part.id,'reservedMemberNumber',part.reserved_member_number));
      end if;
      select * into card_row from public.bgm_member_card_credentials where application_member_id=part.id and status='reserved' for update;
      if not found then raise exception 'Reserved membership card is required.'; end if;
    end if;
    -- Clear any obsolete pre-payment co-sign flag; paid-copy signatures
    -- are recorded by the final signed activation transaction only.
    if part.guardian_cosign_verified_at is not null then
      update public.bgm_membership_application_members set guardian_cosign_verified_at=null,guardian_cosign_verified_by_system_user_id=null,updated_at=clock_timestamp()
        where id=part.id;
    end if;
  end loop;

  final_cents:=a.base_price_cents;
  final_expiry:=a.expiry_date;
  if requested_code<>'' then
    select * into v from public.bgm_discount_codes where upper(btrim(bgm_discount_codes.code))=requested_code for update;
    if not found or not v.active or (v.valid_from is not null and today<v.valid_from)
      or (v.valid_until is not null and today>v.valid_until) then raise exception 'Discount code is unavailable.'; end if;
    select count(*) into reserved_count from public.bgm_membership_payment_receipts where voucher_id=v.id and activated_at is null;
    if v.max_uses is not null and v.successful_uses::bigint+reserved_count>=v.max_uses then
      raise exception 'Discount code has no remaining uses.';
    end if;
    if not public.bgm_voucher_is_eligible(v,a) then raise exception 'Discount code is not eligible for this membership.'; end if;
    if p_voucher_quote is distinct from public.bgm_membership_voucher_quote(v,a) then
      raise exception 'Discount code terms or membership details changed. Apply the voucher again.';
    end if;
    voucher_terms:=public.bgm_voucher_approval_terms(v);
    if v.requires_verification then
      select id into approval_id from public.bgm_voucher_approval_requests where application_id=a.id and voucher_id=v.id
        and status='approved' and bgm_voucher_approval_requests.voucher_terms=public.bgm_voucher_approval_terms(v)
        order by reviewed_at desc nulls last,requested_at desc,id limit 1 for update;
      if not found then raise exception 'Voucher requires Super Admin approval before payment.'; end if;
    end if;
    discount_cents:=round(a.base_price_cents*v.percentage/100.0)::integer;
    final_cents:=greatest(a.base_price_cents-discount_cents,0);
    reimbursement_cents:=coalesce(v.reimbursement_value_cents,0);
    if a.duration_key<>'1_session' then
      extension_months:=public.bgm_voucher_effective_extension(v,today);
      extension_days:=public.bgm_voucher_effective_days(v,today);
      final_expiry:=public.bgm_add_voucher_months(a.expiry_date,extension_months)+extension_days;
    end if;
  elsif p_voucher_quote is not null then raise exception 'Unexpected voucher quote.';
  end if;
  if final_cents is distinct from p_expected_final_amount_cents then
    raise exception 'Payment amount has changed. Review before collecting payment.';
  end if;

  insert into public.bgm_membership_payment_receipts(
    application_id,collecting_gym_id,collected_by_system_user_id,collecting_staff_name,
    received_at,business_date,payment_method,payment_other_text,currency,
    base_price_cents,discount_amount_cents,final_amount_cents,reimbursement_cents,
    voucher_id,voucher_code,voucher_percentage,voucher_terms,voucher_approval_id,extension_months,extension_days,
    application_kind,membership_type,duration_key,price_catalog_version_id,access_scope,access_gym_id,starts_on,base_expires_on,expires_on)
  values(a.id,a.enrollment_gym_id,p_system_user_id,staff,collected_at,today,method,other_text,a.currency,
    a.base_price_cents,discount_cents,final_cents,reimbursement_cents,v.id,v.code,v.percentage,voucher_terms,approval_id,extension_months,extension_days,
    a.application_kind,a.membership_type,a.duration_key,a.price_catalog_version_id,a.access_scope,a.access_gym_id,a.start_date,a.expiry_date,final_expiry)
  returning * into receipt;

  for part in select * from public.bgm_membership_application_members where application_id=a.id order by participant_order loop
    original_card_id:=null; original_expiry:=null;
    if part.existing_member_id is not null then
      select membership_expiry into original_expiry from public.bgm_members where id=part.existing_member_id;
      select id into original_card_id from public.bgm_member_card_credentials where member_id=part.existing_member_id and status='active';
      hold_barcode:=part.renewal_scanned_barcode;
    else
      select barcode_value into strict hold_barcode from public.bgm_member_card_credentials where application_member_id=part.id and status='reserved';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('bgm-paid-card:'||lower(btrim(hold_barcode)),0));
    insert into public.bgm_paid_membership_holds(receipt_id,participant_id,existing_member_id,barcode,existing_expiry,existing_active_card_id)
      values(receipt.id,part.id,part.existing_member_id,hold_barcode,original_expiry,original_card_id);
  end loop;

  update public.bgm_membership_applications set
    status='paid_pending_signature',payment_received_at=receipt.received_at,payment_business_date=receipt.business_date,
    payment_method=receipt.payment_method,payment_other_text=receipt.payment_other_text,
    payment_staff_name=receipt.collecting_staff_name,payment_system_user_id=receipt.collected_by_system_user_id,
    discount_code_id=receipt.voucher_id,discount_code_snapshot=receipt.voucher_code,discount_percentage_snapshot=receipt.voucher_percentage,
    discount_amount_cents=receipt.discount_amount_cents,final_amount_cents=receipt.final_amount_cents,
    discount_reimbursement_cents_snapshot=receipt.reimbursement_cents,
    voucher_terms_snapshot=case when receipt.voucher_terms ? 'extensionMonths' then receipt.voucher_terms else null end,
    voucher_extension_months_snapshot=receipt.extension_months,
    voucher_extension_days_snapshot=receipt.extension_days,
    voucher_base_expiry_date_snapshot=case when receipt.extension_months>0 or receipt.extension_days>0 then receipt.base_expires_on else null end,
    expiry_date=receipt.expires_on,updated_at=clock_timestamp()
  where id=a.id;
  insert into public.bgm_audit_log(system_user_id,context_gym_id,staff_name,action_key,entity_type,entity_id,before_data,after_data)
  values(p_system_user_id,a.enrollment_gym_id,staff,'membership.payment.received','membership_application',a.id::text,
    jsonb_build_object('status',a.status),
    jsonb_build_object('status','paid_pending_signature','receiptId',receipt.id,'paymentMethod',receipt.payment_method,
      'finalAmountCents',receipt.final_amount_cents,'voucherReimbursementCents',receipt.reimbursement_cents,
      'paymentReceivedAt',receipt.received_at,'paymentBusinessDate',receipt.business_date,'expiryDate',receipt.expires_on));
  return jsonb_build_object('receiptId',receipt.id,'applicationId',a.id,'status','paid_pending_signature',
    'paymentReceivedAt',receipt.received_at,'finalAmountCents',receipt.final_amount_cents,
    'expiryDate',receipt.expires_on,'idempotent',false);
end;
$$;
revoke all on function public.bgm_record_membership_payment(uuid,text,text,text,text,uuid,timestamptz,integer,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.bgm_record_membership_payment(uuid,text,text,text,text,uuid,timestamptz,integer,jsonb,jsonb) to service_role;


-- SOURCE: 04-signed-activation-draft.sql
-- DRAFT ONLY. Do not execute separately. The existing three-argument
-- activation body is retained except for explicit paid-path branches.
-- Source TEST definition checksum: 66f06d0472d3b84c04bb72732d66960d. Compare against LIVE
-- before final migration. Existing offline and legacy paths still use the
-- unchanged calculation branch. Receipt, guards and record-payment drafts
-- must be included in the final reviewed transaction.

CREATE OR REPLACE FUNCTION public.bgm_activate_membership_application(p_application_id uuid, p_activation_staff_name text, p_system_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_application public.bgm_membership_applications%rowtype;
  v_participant public.bgm_membership_application_members%rowtype;
  v_system_user record;
  v_card public.bgm_member_card_credentials%rowtype;
  v_current_card public.bgm_member_card_credentials%rowtype;
  v_membership_id uuid;
  v_member_id uuid;
  v_member_number text;
  v_card_barcode text;
  v_existing_photo_path text;
  v_existing_status text;
  v_existing_expiry date;
  v_member_count integer;
  v_expected_count integer;
  v_primary_member_id uuid;
  v_affected_members jsonb := '[]'::jsonb;
  v_discount public.bgm_discount_codes%rowtype;
  v_discount_amount integer := 0;
  v_effective_extension integer := 0;
  v_effective_days integer := 0;
  v_final_amount integer;
  v_today date := (now() at time zone 'Europe/Malta')::date;
  v_paid boolean := false;
  v_receipt public.bgm_membership_payment_receipts%rowtype;
  v_hold public.bgm_paid_membership_holds%rowtype;
begin
  if p_application_id is null then raise exception 'Membership application is required.'; end if;
  if nullif(btrim(coalesce(p_activation_staff_name,'')), '') is null then raise exception 'Activation Staff Name is required.'; end if;
  if p_system_user_id is null then raise exception 'Activating system user is required.'; end if;
  select id,gym_id,is_super_admin,active into v_system_user from public.bgm_system_users where id=p_system_user_id and active=true;
  if not found then raise exception 'Activating system user is not active.'; end if;
  select * into v_application from public.bgm_membership_applications where id=p_application_id for update;
  if not found then raise exception 'Membership application was not found.'; end if;
  if not v_system_user.is_super_admin and v_system_user.gym_id is distinct from v_application.enrollment_gym_id then raise exception 'This application belongs to another gym.'; end if;

  if v_application.status='activated' then
    select ms.id into v_membership_id from public.bgm_memberships ms where ms.application_id=p_application_id order by ms.created_at desc limit 1;
    select coalesce(jsonb_agg(jsonb_build_object('memberId',m.id,'memberNumber',m.member_number,'cardBarcode',c.barcode_value,'role',mm.member_role) order by case mm.member_role when 'primary' then 1 else 2 end),'[]'::jsonb) into v_affected_members from public.bgm_membership_members mm join public.bgm_members m on m.id=mm.member_id left join public.bgm_member_card_credentials c on c.member_id=m.id and c.status='active' where mm.membership_id=v_membership_id;
    return jsonb_build_object('applicationId',p_application_id,'membershipId',v_membership_id,'applicationKind',v_application.application_kind,'members',v_affected_members,'idempotent',true,'expiryDate',v_application.expiry_date,'voucherExtensionMonths',v_application.voucher_extension_months_snapshot,'voucherExtensionDays',v_application.voucher_extension_days_snapshot);
  end if;

  if v_application.status not in ('submitted','awaiting_payment','paid_pending_signature') then raise exception 'Membership application is not awaiting activation.'; end if;
  v_paid := v_application.status='paid_pending_signature';
  if v_paid then
    select * into v_receipt from public.bgm_membership_payment_receipts where application_id=p_application_id for update;
    if not found or v_receipt.printed_at is null or v_receipt.signed_at is null or v_receipt.activated_at is not null
      or v_receipt.signed_by_system_user_id is distinct from p_system_user_id then
      raise exception 'Signed paid form is required before activation.';
    end if;
  end if;
  if v_application.start_date is null or v_application.expiry_date is null then raise exception 'Membership start date and expiry date are required before activation.'; end if;
  if v_application.expiry_date < v_application.start_date then raise exception 'Membership expiry date cannot be before the start date.'; end if;
  if v_application.base_price_cents is null then raise exception 'Application base price snapshot is required before activation.'; end if;
  if v_application.payment_method is null or v_application.payment_method not in ('cash','card','other') then raise exception 'A valid payment method is required before activation.'; end if;
  if v_application.payment_method='other' and nullif(btrim(coalesce(v_application.payment_other_text,'')), '') is null then raise exception 'Other payment description is required before activation.'; end if;
  if nullif(btrim(coalesce(v_application.payment_staff_name,'')), '') is null then raise exception 'Payment Staff Name is required before activation.'; end if;
  if v_application.payment_system_user_id is null then raise exception 'Payment system user is required before activation.'; end if;

  select count(*) into v_member_count from public.bgm_membership_application_members where application_id=p_application_id;
  v_expected_count := case when v_application.membership_type='couples' then 2 else 1 end;
  if v_member_count <> v_expected_count then raise exception 'Membership application has an invalid participant count.'; end if;
  if v_application.membership_type='couples' and v_application.same_address_verified_at is null then raise exception 'Same-address verification is required before activation.'; end if;

  for v_participant in select * from public.bgm_membership_application_members where application_id=p_application_id order by participant_order for update loop
    if v_participant.id_verified_at is null then raise exception 'ID / passport verification is required before activation.'; end if;
    if v_application.membership_type='student' and v_participant.student_eligibility_verified_at is null then raise exception 'Student eligibility verification is required before activation.'; end if;
    if v_participant.under_18_at_submission then
      if v_participant.guardian_present_verified_at is null then raise exception 'Guardian presence verification is required before activation.'; end if;
      if v_participant.guardian_cosign_verified_at is null then raise exception 'Guardian co-sign verification is required before activation.'; end if;
    end if;

    if v_paid then
      select * into v_hold from public.bgm_paid_membership_holds where receipt_id=v_receipt.id and participant_id=v_participant.id and released_at is null for update;
      if not found or v_hold.existing_member_id is distinct from v_participant.existing_member_id then
        raise exception 'Paid membership participant hold is missing or changed.';
      end if;
    end if;
    if v_participant.existing_member_id is not null then
      select id,member_number,official_photo_path,status,membership_expiry into v_member_id,v_member_number,v_existing_photo_path,v_existing_status,v_existing_expiry from public.bgm_members where id=v_participant.existing_member_id for update;
      if not found then raise exception 'Existing renewal member was not found.'; end if;
      if v_paid and v_existing_expiry is distinct from v_hold.existing_expiry then raise exception 'Existing membership changed after payment. Contact Super Admin.'; end if;
      if not v_paid and exists(select 1 from public.bgm_paid_membership_holds where existing_member_id=v_participant.existing_member_id and released_at is null) then raise exception 'This member has a paid renewal awaiting signature.'; end if;
      if lower(coalesce(v_existing_status,''))='active' and (v_existing_expiry is null or v_existing_expiry >= v_today) and v_participant.identity_match_state='expired_inactive' then raise exception 'Existing matched member is active and must be reviewed again.'; end if;
      if v_participant.renewal_card_action not in ('keep','replace') or nullif(btrim(coalesce(v_participant.renewal_scanned_barcode,'')), '') is null or v_participant.renewal_card_verified_at is null then raise exception 'Renewal membership card must be scanned and verified before activation.'; end if;
      select * into v_current_card from public.bgm_member_card_credentials where member_id=v_participant.existing_member_id and status='active' for update;
      if v_paid and (v_current_card.id is distinct from v_hold.existing_active_card_id or v_participant.renewal_scanned_barcode is distinct from v_hold.barcode) then raise exception 'Verified renewal card changed after payment. Contact Super Admin.'; end if;
      if v_participant.renewal_card_action='keep' then
        if found then
          if v_current_card.barcode_value <> v_participant.renewal_scanned_barcode then raise exception 'Verified renewal card no longer matches the active member card.'; end if;
        else
          if exists(select 1 from public.bgm_member_card_credentials where barcode_value=v_participant.renewal_scanned_barcode) then raise exception 'Verified renewal card is already registered to another credential.'; end if;
        end if;
      else
        select * into v_card from public.bgm_member_card_credentials where application_member_id=v_participant.id and status='reserved' and barcode_value=v_participant.renewal_scanned_barcode for update;
        if not found then raise exception 'Reserved renewal replacement card is required before activation.'; end if;
      end if;
    else
      select * into v_card from public.bgm_member_card_credentials where application_member_id=v_participant.id and status='reserved' for update;
      if not found then raise exception 'Reserved membership card is required before activation.'; end if;
      if v_paid and v_card.barcode_value is distinct from v_hold.barcode then raise exception 'Reserved paid membership card changed.'; end if;
    end if;
  end loop;

  if v_paid then
    -- Payment already froze price, voucher and final expiry. Never reprice or
    -- extend the form again at signing, even if a promotion expired meanwhile.
    v_discount_amount:=v_receipt.discount_amount_cents;
    v_final_amount:=v_receipt.final_amount_cents;
    if v_receipt.voucher_id is not null then
      perform 1 from public.bgm_discount_codes where id=v_receipt.voucher_id for update;
      if not found then raise exception 'Paid voucher reservation was not found.'; end if;
    end if;
  elsif v_application.discount_code_id is not null then
    select * into v_discount from public.bgm_discount_codes where id=v_application.discount_code_id for update;
    if not found or not v_discount.active or (v_discount.valid_from is not null and v_today<v_discount.valid_from) or (v_discount.valid_until is not null and v_today>v_discount.valid_until) or (v_discount.max_uses is not null and v_discount.successful_uses>=v_discount.max_uses) then raise exception 'Discount code is unavailable.'; end if;
    if not public.bgm_voucher_is_eligible(v_discount,v_application) then
      raise exception 'Discount code is not eligible for this membership.';
    end if;
    v_effective_extension := public.bgm_voucher_effective_extension(v_discount,v_today);
    v_effective_days := public.bgm_voucher_effective_days(v_discount,v_today);
    if public.bgm_voucher_has_advanced_terms(v_discount) or v_effective_extension>0 or v_effective_days>0 then
      if v_application.voucher_terms_snapshot is distinct from public.bgm_voucher_approval_terms(v_discount)
         or v_application.voucher_extension_months_snapshot <> 0
         or v_application.voucher_extension_days_snapshot <> 0
         or v_application.voucher_base_expiry_date_snapshot is not null then
        raise exception 'Discount code terms changed or were not confirmed. Apply the voucher again.';
      end if;
    elsif v_application.voucher_terms_snapshot is not null then
      raise exception 'Discount code terms changed. Apply the voucher again.';
    end if;
    v_discount_amount := round(v_application.base_price_cents * v_discount.percentage / 100.0)::integer;
    v_final_amount := greatest(v_application.base_price_cents-v_discount_amount,0);
    if v_application.discount_code_snapshot is distinct from v_discount.code or v_application.discount_percentage_snapshot is distinct from v_discount.percentage or v_application.discount_amount_cents is distinct from v_discount_amount or v_application.final_amount_cents is distinct from v_final_amount then raise exception 'Discount snapshot is no longer valid.'; end if;
  else
    v_discount_amount := 0;
    v_final_amount := v_application.base_price_cents;
    if coalesce(v_application.discount_amount_cents,0)<>0 or coalesce(v_application.final_amount_cents,v_application.base_price_cents)<>v_application.base_price_cents then raise exception 'Application price snapshot is invalid.'; end if;
  end if;

  -- Persist the promotion and expiry before the normal member/card writes.
  -- The existing activated-status early return makes retries idempotent.
  if not v_paid and v_application.discount_code_id is not null and (v_effective_extension > 0 or v_effective_days > 0) and v_application.duration_key <> '1_session' then
    update public.bgm_membership_applications
       set voucher_extension_months_snapshot=v_effective_extension,
            voucher_extension_days_snapshot=v_effective_days,
           voucher_base_expiry_date_snapshot=v_application.expiry_date,
           expiry_date=public.bgm_add_voucher_months(v_application.expiry_date,v_effective_extension)+v_effective_days
     where id=v_application.id returning * into v_application;
  end if;
  insert into public.bgm_memberships(application_id,membership_type,duration_key,start_date,expiry_date,enrollment_gym_id,status,activation_staff_name,activated_by_system_user_id,updated_at,voucher_extension_months_snapshot,voucher_extension_days_snapshot,voucher_base_expiry_date_snapshot,voucher_terms_snapshot) values(v_application.id,v_application.membership_type,v_application.duration_key,v_application.start_date,v_application.expiry_date,v_application.enrollment_gym_id,'active',btrim(p_activation_staff_name),p_system_user_id,now(),v_application.voucher_extension_months_snapshot,v_application.voucher_extension_days_snapshot,v_application.voucher_base_expiry_date_snapshot,v_application.voucher_terms_snapshot) returning id into v_membership_id;

  for v_participant in select * from public.bgm_membership_application_members where application_id=p_application_id order by participant_order for update loop
    if v_participant.existing_member_id is null then
      select * into v_card from public.bgm_member_card_credentials where application_member_id=v_participant.id and status='reserved' for update;
      -- Reuse the number previously printed and reserved for this application.
      -- Older/unprinted applications still allocate at activation as before.
      v_member_number := coalesce(v_participant.reserved_member_number, public.bgm_next_member_number());
      v_card_barcode := v_card.barcode_value;
      insert into public.bgm_members(member_number,full_name,first_name,last_name,email,phone,status,enrollment_date,membership_period,membership_expiry,address_line_1,address_line_2,town,postcode,id_number,date_of_birth,next_of_kin,enrollment_gym_id,official_photo_path,updated_at) values(v_member_number,btrim(v_participant.first_name||' '||v_participant.last_name),btrim(v_participant.first_name),btrim(v_participant.last_name),nullif(lower(btrim(v_participant.email)),''),nullif(btrim(v_participant.phone),''),'active',v_application.start_date,v_application.duration_key,v_application.expiry_date,nullif(btrim(v_participant.address_line_1),''),nullif(btrim(v_participant.address_line_2),''),nullif(btrim(v_participant.town),''),nullif(btrim(v_participant.postcode),''),nullif(btrim(v_participant.id_number),''),v_participant.date_of_birth,nullif(btrim(v_participant.next_of_kin),''),v_application.enrollment_gym_id,nullif(btrim(v_participant.official_photo_path),''),now()) returning id into v_member_id;
      update public.bgm_member_card_credentials set member_id=v_member_id,application_member_id=null,status='active',activated_at=now(),updated_at=now() where id=v_card.id and status='reserved';
      if not found then raise exception 'Reserved membership card could not be activated.'; end if;
      update public.bgm_member_official_photos set member_id=v_member_id,application_member_id=null where application_member_id=v_participant.id;
    else
      select id,member_number,official_photo_path into v_member_id,v_member_number,v_existing_photo_path from public.bgm_members where id=v_participant.existing_member_id for update;
      select * into v_current_card from public.bgm_member_card_credentials where member_id=v_member_id and status='active' for update;
      if v_participant.renewal_card_action='keep' then
        v_card_barcode := v_participant.renewal_scanned_barcode;
        if not found then insert into public.bgm_member_card_credentials(barcode_value,member_id,application_member_id,status,reserved_at,activated_at,created_by_system_user_id,updated_at) values(v_card_barcode,v_member_id,null,'active',now(),now(),p_system_user_id,now()); end if;
      else
        select * into v_card from public.bgm_member_card_credentials where application_member_id=v_participant.id and status='reserved' and barcode_value=v_participant.renewal_scanned_barcode for update;
        v_card_barcode := v_card.barcode_value;
        if v_current_card.id is not null then update public.bgm_member_card_credentials set status='retired',retired_at=now(),retired_reason='renewal_replacement',updated_at=now() where id=v_current_card.id and status='active'; end if;
        update public.bgm_member_card_credentials set member_id=v_member_id,application_member_id=null,status='active',activated_at=now(),updated_at=now() where id=v_card.id and status='reserved';
        if not found then raise exception 'Reserved renewal replacement card could not be activated.'; end if;
      end if;
      update public.bgm_members set first_name=btrim(v_participant.first_name),last_name=btrim(v_participant.last_name),full_name=btrim(v_participant.first_name||' '||v_participant.last_name),email=coalesce(nullif(lower(btrim(v_participant.email)),''),email),phone=coalesce(nullif(btrim(v_participant.phone),''),phone),address_line_1=coalesce(nullif(btrim(v_participant.address_line_1),''),address_line_1),address_line_2=coalesce(nullif(btrim(v_participant.address_line_2),''),address_line_2),town=coalesce(nullif(btrim(v_participant.town),''),town),postcode=coalesce(nullif(btrim(v_participant.postcode),''),postcode),id_number=coalesce(nullif(btrim(v_participant.id_number),''),id_number),date_of_birth=coalesce(v_participant.date_of_birth,date_of_birth),next_of_kin=coalesce(nullif(btrim(v_participant.next_of_kin),''),next_of_kin),official_photo_path=coalesce(nullif(btrim(v_participant.official_photo_path),''),official_photo_path),status='active',enrollment_date=v_application.start_date,membership_period=v_application.duration_key,membership_expiry=v_application.expiry_date,enrollment_gym_id=v_application.enrollment_gym_id,updated_at=now() where id=v_member_id;
      update public.bgm_member_official_photos set member_id=v_member_id,application_member_id=null where application_member_id=v_participant.id;
    end if;
    insert into public.bgm_membership_members(membership_id,member_id,member_role) values(v_membership_id,v_member_id,case when v_participant.participant_order=1 then 'primary' else 'partner' end);
    if v_participant.participant_order=1 then v_primary_member_id:=v_member_id; end if;
    v_affected_members := v_affected_members || jsonb_build_array(jsonb_build_object('memberId',v_member_id,'memberNumber',v_member_number,'cardBarcode',v_card_barcode,'role',case when v_participant.participant_order=1 then 'primary' else 'partner' end));
  end loop;

  if v_paid then
    update public.bgm_membership_payment_receipts set activated_at=clock_timestamp() where id=v_receipt.id returning * into v_receipt;
  end if;
  if v_application.discount_code_id is not null then update public.bgm_discount_codes set successful_uses=successful_uses+1,updated_at=now() where id=v_application.discount_code_id; end if;
  update public.bgm_membership_applications set discount_amount_cents=v_discount_amount,final_amount_cents=v_final_amount,status='activated',reviewed_by_system_user_id=p_system_user_id,payment_received_at=case when v_paid then v_receipt.received_at else now() end,activated_at=case when v_paid then v_receipt.activated_at else now() end,updated_at=now() where id=v_application.id;
  if v_paid then
    update public.bgm_paid_membership_holds set released_at=v_receipt.activated_at where receipt_id=v_receipt.id and released_at is null;
  end if;
  insert into public.bgm_audit_log(system_user_id,context_gym_id,staff_name,action_key,entity_type,entity_id,member_id,before_data,after_data) values(p_system_user_id,v_application.enrollment_gym_id,btrim(p_activation_staff_name),'membership.activate','membership_application',v_application.id::text,v_primary_member_id,jsonb_build_object('status',v_application.status,'applicationKind',v_application.application_kind,'basePriceCents',v_application.base_price_cents),jsonb_build_object('status','activated','applicationKind',v_application.application_kind,'membershipId',v_membership_id,'basePriceCents',v_application.base_price_cents,'discountAmountCents',v_discount_amount,'finalAmountCents',v_final_amount,'paymentMethod',v_application.payment_method,'members',v_affected_members,'voucherExtensionMonths',v_application.voucher_extension_months_snapshot,'voucherExtensionDays',v_application.voucher_extension_days_snapshot,'voucherBaseExpiryDate',v_application.voucher_base_expiry_date_snapshot,'expiryDate',v_application.expiry_date,'voucherTerms',v_application.voucher_terms_snapshot));
  return jsonb_build_object('applicationId',v_application.id,'membershipId',v_membership_id,'applicationKind',v_application.application_kind,'members',v_affected_members,'idempotent',false,'expiryDate',v_application.expiry_date,'voucherExtensionMonths',v_application.voucher_extension_months_snapshot,'voucherExtensionDays',v_application.voucher_extension_days_snapshot);
end;
$function$;

CREATE OR REPLACE FUNCTION public.bgm_guard_membership_voucher_approval()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_voucher public.bgm_discount_codes%rowtype;
begin
  if new.status='activated' and old.status is distinct from 'activated'
     and new.discount_code_id is not null
     and not (old.status='paid_pending_signature' and exists (
       select 1 from public.bgm_membership_payment_receipts r where r.application_id=new.id
         and r.voucher_id=new.discount_code_id and r.signed_at is not null and r.activated_at is not null
     )) then
    select * into v_voucher from public.bgm_discount_codes where id=new.discount_code_id;
    if found and v_voucher.requires_verification
       and not exists (
         select 1 from public.bgm_voucher_approval_requests r
         where r.application_id=new.id and r.voucher_id=v_voucher.id
           and r.status='approved'
           and r.voucher_terms=public.bgm_voucher_approval_terms(v_voucher)
       ) then
      raise exception 'Voucher requires Super Admin approval before activation.';
    end if;
  end if;

  if new.status in ('activated','cancelled')
     and old.status is distinct from new.status then
    update public.bgm_voucher_approval_requests
       set status='cancelled',updated_at=now()
     where application_id=new.id and status='pending';
  end if;
  return new;
end;
$function$;

-- Record confirmation of the exact paid copy, not the prepayment print audit.
create function public.bgm_confirm_paid_membership_print(p_application_id uuid,p_receipt_id uuid,p_system_user_id uuid)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare a public.bgm_membership_applications%rowtype; r public.bgm_membership_payment_receipts%rowtype; u record;
begin
  select id,gym_id,is_super_admin into u from public.bgm_system_users where id=p_system_user_id and active=true;
  if not found then raise exception 'Staff account is not active.'; end if;
  select * into a from public.bgm_membership_applications where id=p_application_id for update;
  if not found then raise exception 'Membership application was not found.'; end if;
  if not u.is_super_admin and u.gym_id is distinct from a.enrollment_gym_id then raise exception 'This application belongs to another gym.'; end if;
  select * into r from public.bgm_membership_payment_receipts where application_id=a.id and id=p_receipt_id for update;
  if not found then raise exception 'Paid receipt is required.'; end if;
  if r.printed_at is not null then return jsonb_build_object('receiptId',r.id,'confirmedAt',r.printed_at,'idempotent',true); end if;
  if a.status<>'paid_pending_signature' then raise exception 'Application is not awaiting paid print confirmation.'; end if;
  update public.bgm_membership_payment_receipts set printed_at=clock_timestamp(),printed_by_system_user_id=p_system_user_id where id=r.id returning * into r;
  insert into public.bgm_audit_log(system_user_id,context_gym_id,action_key,entity_type,entity_id,after_data)
    values(p_system_user_id,a.enrollment_gym_id,'membership.payment.print_confirmed','membership_application',a.id::text,
    jsonb_build_object('receiptId',r.id,'confirmedAt',r.printed_at));
  return jsonb_build_object('receiptId',r.id,'confirmedAt',r.printed_at,'idempotent',false);
end;
$$;
revoke all on function public.bgm_confirm_paid_membership_print(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.bgm_confirm_paid_membership_print(uuid,uuid,uuid) to service_role;

-- Signature confirmation and activation must commit or roll back together.
create function public.bgm_activate_paid_membership(
  p_application_id uuid,p_receipt_id uuid,p_activation_staff_name text,p_system_user_id uuid,
  p_signed_form_confirmed boolean,p_guardian_signed_participant_ids uuid[]
) returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  a public.bgm_membership_applications%rowtype;
  r public.bgm_membership_payment_receipts%rowtype;
  u record;
  part public.bgm_membership_application_members%rowtype;
  v_required_guardians uuid[];
  v_confirmed_guardians uuid[];
  staff text:=nullif(btrim(coalesce(p_activation_staff_name,'')),'');
  result jsonb;
begin
  if staff is null or length(staff)>120 or p_signed_form_confirmed is not true then
    raise exception 'Confirm that the paid membership form has been signed by all required parties.';
  end if;
  select id,gym_id,is_super_admin into u from public.bgm_system_users where id=p_system_user_id and active=true;
  if not found then raise exception 'Staff account is not active.'; end if;
  select * into a from public.bgm_membership_applications where id=p_application_id for update;
  if not found then raise exception 'Membership application was not found.'; end if;
  if not u.is_super_admin and u.gym_id is distinct from a.enrollment_gym_id then raise exception 'This application belongs to another gym.'; end if;
  select * into r from public.bgm_membership_payment_receipts where application_id=a.id and id=p_receipt_id for update;
  if not found then raise exception 'Paid receipt is required.'; end if;
  if a.status='activated' and r.activated_at is not null then
    return public.bgm_activate_membership_application(a.id,staff,p_system_user_id);
  end if;
  if a.status<>'paid_pending_signature' or r.printed_at is null or r.signed_at is not null or r.activated_at is not null then
    raise exception 'Paid copy must be printed and confirmed before signing and activation.';
  end if;
  -- The paid form's age/guardian requirement is frozen at collection, not
  -- weakened because the applicant has a birthday before final activation.
  select coalesce(array_agg(id order by id),'{}'::uuid[]) into v_required_guardians
    from public.bgm_membership_application_members where application_id=a.id
      and (under_18_at_submission or date_of_birth>(r.business_date-interval '18 years')::date);
  select coalesce(array_agg(distinct x order by x),'{}'::uuid[]) into v_confirmed_guardians
    from unnest(coalesce(p_guardian_signed_participant_ids,'{}'::uuid[])) x;
  if v_required_guardians is distinct from v_confirmed_guardians then raise exception 'Confirm every required guardian co-signature.'; end if;
  for part in select * from public.bgm_membership_application_members where application_id=a.id order by participant_order for update loop
    if part.id=any(v_required_guardians) and (
      part.guardian_present_verified_at is null or a.declaration_snapshot->'guardian' is null
      or nullif(btrim(coalesce(part.guardian_name,'')),'') is null
      or nullif(btrim(coalesce(part.guardian_id_number,'')),'') is null
      or nullif(btrim(coalesce(part.guardian_relationship,'')),'') is null
      or nullif(btrim(coalesce(part.guardian_phone,'')),'') is null
      or nullif(btrim(coalesce(part.guardian_address,'')),'') is null) then
      raise exception 'Complete guardian presence and consent details are required.';
    end if;
  end loop;
  update public.bgm_membership_payment_receipts set signed_at=clock_timestamp(),signed_by_system_user_id=p_system_user_id where id=r.id returning * into r;
  update public.bgm_membership_application_members set guardian_cosign_verified_at=r.signed_at,
    guardian_cosign_verified_by_system_user_id=p_system_user_id,updated_at=clock_timestamp()
    where application_id=a.id and id=any(v_required_guardians);
  insert into public.bgm_audit_log(system_user_id,context_gym_id,staff_name,action_key,entity_type,entity_id,after_data)
    values(p_system_user_id,a.enrollment_gym_id,staff,'membership.payment.signed_form_confirmed','membership_application',a.id::text,
    jsonb_build_object('receiptId',r.id,'signedAt',r.signed_at,'guardianParticipantIds',v_required_guardians));
  result:=public.bgm_activate_membership_application(a.id,staff,p_system_user_id);
  return result||jsonb_build_object('receiptId',r.id,'paymentReceivedAt',r.received_at);
end;
$$;
revoke all on function public.bgm_activate_paid_membership(uuid,uuid,text,uuid,boolean,uuid[]) from public,anon,authenticated;
grant execute on function public.bgm_activate_paid_membership(uuid,uuid,text,uuid,boolean,uuid[]) to service_role;


-- SOURCE: 05-end-of-day-paid-receipts-draft.sql
-- DRAFT ONLY. Depends on payment receipt schema and signed activation guards.
-- Existing combined End of Day reconciliation RPC continues to call this
-- unchanged atomic close, but payment eligibility now comes from one common
-- receipt-backed view for both preview and saved report.
-- Source TEST EOD definition checksum: 5d75da5f08a779e59ca0bca161e2e26e.

-- No duplicate rows: receipt application_id is unique. An application is a
-- recorded payment at receipt time, not signature/activation time. Historical
-- activated rows without a receipt retain exactly their prior accounting.
-- Preserve the existing authorised post-activation voucher/payment correction
-- semantics through the application's financial snapshots; the original
-- receipt remains an immutable record of what was actually collected.
create view public.bgm_end_of_day_paid_applications with (security_invoker=true) as
select a.id,a.enrollment_gym_id,a.application_kind,a.membership_type,a.duration_key,
  a.payment_method,a.final_amount_cents,a.discount_code_snapshot,a.discount_reimbursement_cents_snapshot,
  coalesce(r.received_at,a.payment_received_at) as payment_received_at,
  coalesce(r.business_date,a.payment_business_date) as payment_business_date,
  a.activated_at,a.submitted_at
from public.bgm_membership_applications a
left join public.bgm_membership_payment_receipts r on r.application_id=a.id
where a.status='activated'
  or (a.status='paid_pending_signature' and r.id is not null and r.activated_at is null);
revoke all on public.bgm_end_of_day_paid_applications from public,anon,authenticated;
grant select on public.bgm_end_of_day_paid_applications to service_role;

CREATE OR REPLACE FUNCTION public.bgm_submit_end_of_day(p_gym_id text, p_system_user_id uuid, p_staff_name text, p_business_date date, p_expenses jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_user record;
  v_report_id uuid;
  v_bar_order_id uuid;
  v_memberships_cash bigint := 0;
  v_memberships_card bigint := 0;
  v_memberships_other bigint := 0;
  v_renewals_cash bigint := 0;
  v_renewals_card bigint := 0;
  v_renewals_other bigint := 0;
  v_voucher_reimbursement bigint := 0;
  v_student_voucher_review_count integer := 0;
  v_bar_sales bigint := 0;
  v_gross bigint := 0;
  v_expenses_total bigint := 0;
  v_daily_total bigint := 0;
  v_expense jsonb;
  v_expense_description text;
  v_expense_amount integer;
  v_previous_sequence integer := 0;
  v_shift_sequence integer;
  v_shift_start timestamptz;
  v_shift_end timestamptz;
  v_has_previous_shift boolean := false;
begin
  if p_gym_id is null or btrim(p_gym_id) = '' or p_system_user_id is null or p_business_date is null then
    raise exception 'End of Day context is incomplete.';
  end if;
  if p_staff_name is null or btrim(p_staff_name) = '' or length(btrim(p_staff_name)) > 120 then
    raise exception 'Staff Name is required.';
  end if;
  if p_expenses is null or jsonb_typeof(p_expenses) <> 'array' then
    raise exception 'Expenses must be a list.';
  end if;
  if jsonb_array_length(p_expenses) > 50 then
    raise exception 'A maximum of 50 expense rows is allowed.';
  end if;

  select id, gym_id, is_super_admin, active
  into v_user
  from public.bgm_system_users
  where id = p_system_user_id and active = true;
  if not found then raise exception 'Submitting system user is not active.'; end if;
  if not v_user.is_super_admin and v_user.gym_id is distinct from p_gym_id then
    raise exception 'This Staff account belongs to another gym.';
  end if;
  if not exists (select 1 from public.bgm_gyms where id = p_gym_id) then
    raise exception 'Gym not found.';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('bgm-eod:' || p_gym_id, 0));
  v_shift_end := clock_timestamp();

  select shift_ended_at
  into v_shift_start
  from public.bgm_end_of_day_reports
  where gym_id = p_gym_id
  order by shift_ended_at desc
  limit 1;
  v_has_previous_shift := found;

  select coalesce(max(shift_sequence), 0)
  into v_previous_sequence
  from public.bgm_end_of_day_reports
  where gym_id = p_gym_id
    and business_date = p_business_date;
  v_shift_sequence := v_previous_sequence + 1;

  if not v_has_previous_shift then
    v_shift_start := p_business_date::timestamp at time zone 'Europe/Malta';
  end if;

  for v_expense in select value from jsonb_array_elements(p_expenses)
  loop
    v_expense_description := btrim(coalesce(v_expense->>'description', ''));
    begin
      v_expense_amount := (v_expense->>'amountCents')::integer;
    exception when others then
      raise exception 'Every expense must have a valid amount.';
    end;
    if v_expense_description = '' or length(v_expense_description) > 250 then
      raise exception 'Every expense requires a description of 250 characters or less.';
    end if;
    if v_expense_amount <= 0 or v_expense_amount > 100000000 then
      raise exception 'Every expense must have a positive valid amount.';
    end if;
    v_expenses_total := v_expenses_total + v_expense_amount;
  end loop;

  select
    coalesce(sum(case when application_kind = 'new' and payment_method = 'cash' then coalesce(final_amount_cents, 0) else 0 end), 0),
    coalesce(sum(case when application_kind = 'new' and payment_method = 'card' then coalesce(final_amount_cents, 0) else 0 end), 0)
      + coalesce(sum(case when application_kind = 'new' then coalesce(discount_reimbursement_cents_snapshot, 0) else 0 end), 0),
    coalesce(sum(case when application_kind = 'new' and coalesce(payment_method, 'other') not in ('cash', 'card') then coalesce(final_amount_cents, 0) else 0 end), 0),
    coalesce(sum(case when application_kind = 'renewal' and payment_method = 'cash' then coalesce(final_amount_cents, 0) else 0 end), 0),
    coalesce(sum(case when application_kind = 'renewal' and payment_method = 'card' then coalesce(final_amount_cents, 0) else 0 end), 0)
      + coalesce(sum(case when application_kind = 'renewal' then coalesce(discount_reimbursement_cents_snapshot, 0) else 0 end), 0),
    coalesce(sum(case when application_kind = 'renewal' and coalesce(payment_method, 'other') not in ('cash', 'card') then coalesce(final_amount_cents, 0) else 0 end), 0),
    coalesce(sum(case when application_kind in ('new','renewal') then coalesce(discount_reimbursement_cents_snapshot, 0) else 0 end), 0),
    count(*) filter (where upper(btrim(discount_code_snapshot)) = 'STUDENT VOUCHER' and (membership_type is distinct from 'student' or duration_key is distinct from '6_months'))::integer
  into
    v_memberships_cash, v_memberships_card, v_memberships_other,
    v_renewals_cash, v_renewals_card, v_renewals_other,
    v_voucher_reimbursement, v_student_voucher_review_count
  from public.bgm_end_of_day_paid_applications
  where enrollment_gym_id = p_gym_id
    and coalesce(payment_received_at, activated_at, submitted_at) <= v_shift_end
    and (
      (not v_has_previous_shift and coalesce(payment_received_at, activated_at, submitted_at) >= v_shift_start)
      or
      (v_has_previous_shift and coalesce(payment_received_at, activated_at, submitted_at) > v_shift_start)
    );

  select id into v_bar_order_id
  from public.bgm_operational_orders
  where order_type = 'bar'
    and is_daily_sheet = true
    and gym_id = p_gym_id
    and (not v_has_previous_shift or updated_at >= v_shift_start)
  order by updated_at desc
  limit 1
  for update;

  if v_bar_order_id is not null then
    select coalesce(sum(coalesce(line_total_cents, 0)), 0)
    into v_bar_sales
    from public.bgm_operational_order_items
    where order_id = v_bar_order_id;
  end if;

  v_gross := v_memberships_cash + v_memberships_card + v_memberships_other
    + v_renewals_cash + v_renewals_card + v_renewals_other + v_bar_sales;
  v_daily_total := v_gross - v_expenses_total;

  if greatest(
    v_memberships_cash, v_memberships_card, v_memberships_other,
    v_renewals_cash, v_renewals_card, v_renewals_other,
    v_voucher_reimbursement, v_bar_sales, v_gross, v_expenses_total
  ) > 2000000000 then raise exception 'End of Day totals exceed the supported amount.'; end if;
  if v_daily_total < -2000000000 or v_daily_total > 2000000000 then
    raise exception 'End of Day final total exceeds the supported amount.';
  end if;

  insert into public.bgm_end_of_day_reports (
    gym_id, business_date, submitted_by_system_user_id, staff_name,
    memberships_cash_cents, memberships_card_cents, memberships_other_cents,
    renewals_cash_cents, renewals_card_cents, renewals_other_cents,
    voucher_reimbursement_cents, student_voucher_review_count, bar_sales_cents,
    gross_cents, expenses_total_cents, daily_total_cents,
    shift_sequence, shift_started_at, shift_ended_at
  ) values (
    p_gym_id, p_business_date, p_system_user_id, btrim(p_staff_name),
    v_memberships_cash::integer, v_memberships_card::integer, v_memberships_other::integer,
    v_renewals_cash::integer, v_renewals_card::integer, v_renewals_other::integer,
    v_voucher_reimbursement::integer, v_student_voucher_review_count, v_bar_sales::integer,
    v_gross::integer, v_expenses_total::integer, v_daily_total::integer,
    v_shift_sequence, v_shift_start, v_shift_end
  ) returning id into v_report_id;

  insert into public.bgm_end_of_day_expenses (report_id, description, amount_cents, sort_order)
  select v_report_id, btrim(entry->>'description'), (entry->>'amountCents')::integer, ordinality - 1
  from jsonb_array_elements(p_expenses) with ordinality as rows(entry, ordinality);

  if v_bar_order_id is not null then
    insert into public.bgm_end_of_day_bar_items (
      report_id, item_name, quantity, unit_price_cents, line_total_cents, sort_order
    )
    select v_report_id, item_name, quantity, coalesce(unit_price_cents, 0), coalesce(line_total_cents, 0), sort_order
    from public.bgm_operational_order_items
    where order_id = v_bar_order_id and quantity > 0
    order by sort_order, created_at;
  end if;

  insert into public.bgm_end_of_day_vouchers (
    report_id, voucher_code, quantity, reimbursement_total_cents, sort_order
  )
  select
    v_report_id,
    coalesce(nullif(btrim(discount_code_snapshot), ''), 'VOUCHER'),
    count(*)::integer,
    sum(discount_reimbursement_cents_snapshot)::integer,
    (row_number() over (order by coalesce(nullif(btrim(discount_code_snapshot), ''), 'VOUCHER')) - 1)::integer
  from public.bgm_end_of_day_paid_applications
  where enrollment_gym_id = p_gym_id
    and application_kind in ('new','renewal')
    and coalesce(discount_reimbursement_cents_snapshot, 0) > 0
    and coalesce(payment_received_at, activated_at, submitted_at) <= v_shift_end
    and (
      (not v_has_previous_shift and coalesce(payment_received_at, activated_at, submitted_at) >= v_shift_start)
      or
      (v_has_previous_shift and coalesce(payment_received_at, activated_at, submitted_at) > v_shift_start)
    )
  group by coalesce(nullif(btrim(discount_code_snapshot), ''), 'VOUCHER');

  if v_bar_order_id is not null then
    delete from public.bgm_operational_order_items where order_id = v_bar_order_id;
    update public.bgm_operational_orders
    set total_cents = 0,
        cash_found_cents = null,
        locked_at = null,
        updated_at = now()
    where id = v_bar_order_id;
  end if;

  insert into public.bgm_audit_log (
    system_user_id, context_gym_id, staff_name, action_key,
    entity_type, entity_id, before_data, after_data
  ) values (
    p_system_user_id, p_gym_id, btrim(p_staff_name), 'end_of_day.submitted',
    'end_of_day_report', v_report_id::text, null,
    jsonb_build_object(
      'businessDate', p_business_date,
      'shiftSequence', v_shift_sequence,
      'shiftStartedAt', v_shift_start,
      'shiftEndedAt', v_shift_end,
      'membershipsCashCents', v_memberships_cash,
      'membershipsCardCents', v_memberships_card,
      'membershipsOtherCents', v_memberships_other,
      'renewalsCashCents', v_renewals_cash,
      'renewalsCardCents', v_renewals_card,
      'renewalsOtherCents', v_renewals_other,
      'voucherReimbursementCents', v_voucher_reimbursement,
      'studentVoucherReviewCount', v_student_voucher_review_count,
      'barSalesCents', v_bar_sales,
      'grossCents', v_gross,
      'expensesTotalCents', v_expenses_total,
      'dailyTotalCents', v_daily_total
    )
  );

  return jsonb_build_object(
    'reportId', v_report_id,
    'gymId', p_gym_id,
    'businessDate', p_business_date,
    'staffName', btrim(p_staff_name),
    'shiftSequence', v_shift_sequence,
    'shiftStartedAt', v_shift_start,
    'shiftEndedAt', v_shift_end,
    'memberships', jsonb_build_object('cashCents', v_memberships_cash, 'cardCents', v_memberships_card, 'otherCents', v_memberships_other),
    'renewals', jsonb_build_object('cashCents', v_renewals_cash, 'cardCents', v_renewals_card, 'otherCents', v_renewals_other),
    'voucherReimbursementCents', v_voucher_reimbursement,
      'studentVoucherReviewCount', v_student_voucher_review_count,
    'barSalesCents', v_bar_sales,
    'grossCents', v_gross,
    'expensesTotalCents', v_expenses_total,
    'dailyTotalCents', v_daily_total
  );
end;
$function$;

-- API preview must select from this same view, with the same timestamp
-- boundaries and no activated-only filter. The just-released combined-close
-- RPC and its stale sales/shift checks are otherwise unchanged.


-- SOURCE: 06-paid-reprint-and-capacity-draft.sql
-- DRAFT ONLY. Extend existing print reservation RPC with a read-only paid path.
CREATE OR REPLACE FUNCTION public.bgm_reserve_membership_application_numbers(p_application_id uuid, p_system_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user record;
  v_app record;
  v_participant record;
  v_number text;
  v_new_count integer := 0;
  v_total_count integer := 0;
begin
  if p_application_id is null or p_system_user_id is null then
    raise exception 'A membership application and an authorised staff user are required.';
  end if;
  select id, gym_id, is_super_admin
    into v_user
    from public.bgm_system_users
   where id=p_system_user_id and active=true;
  if not found then raise exception 'Staff account is not active.'; end if;

  -- The application lock serialises print preparations with activation and
  -- prevents two print tabs from reserving different numbers.
  select id, application_kind, application_source, enrollment_gym_id,
         status, reviewed_by_system_user_id
    into v_app
    from public.bgm_membership_applications
   where id=p_application_id
     for update;
  if not found then raise exception 'Membership application was not found.'; end if;
  if not v_user.is_super_admin and v_user.gym_id is distinct from v_app.enrollment_gym_id then
    raise exception 'This application belongs to another gym.';
  end if;

  -- Payment already reserved every new participant's number. Paid print is
  -- read-only, including manual reprints after returning to the staff queue.
  if v_app.status='paid_pending_signature' then
    if not exists(select 1 from public.bgm_membership_payment_receipts where application_id=p_application_id)
      or exists(select 1 from public.bgm_membership_application_members where application_id=p_application_id and existing_member_id is null and reserved_member_number is null) then
      raise exception 'Paid application receipt or member number is missing.';
    end if;
    return jsonb_build_object('newReservations',0,'alreadyFinal',false,'paid',true);
  end if;

  -- Activated forms already have permanent numbers in bgm_members; renewals
  -- reuse the existing identity. Neither should consume another number.
  if v_app.status = 'activated' or v_app.application_kind <> 'new' then
    return jsonb_build_object('newReservations',0,'alreadyFinal',v_app.status='activated');
  end if;
  if v_app.status not in ('submitted','awaiting_payment') then
    raise exception 'Only pending applications can reserve a member number.';
  end if;
  if v_app.application_source='tablet' and v_app.reviewed_by_system_user_id is null then
    raise exception 'Review the online application before reserving member numbers.';
  end if;

  for v_participant in
    select id, participant_order, existing_member_id, reserved_member_number
      from public.bgm_membership_application_members
     where application_id=p_application_id
     order by participant_order
       for update
  loop
    v_total_count := v_total_count+1;
    -- Couples reserve once per newly enrolled person, not once per form.
    -- If an application links an existing member, their real number is used.
    if v_participant.existing_member_id is null and
       v_participant.reserved_member_number is null then
      v_number := public.bgm_next_member_number();
      update public.bgm_membership_application_members
         set reserved_member_number=v_number, updated_at=now()
       where id=v_participant.id and reserved_member_number is null;
      if not found then raise exception 'BGM number reservation could not be saved.'; end if;
      v_new_count := v_new_count+1;
      insert into public.bgm_audit_log(
        system_user_id, context_gym_id, action_key, entity_type, entity_id,
        after_data)
      values(p_system_user_id,v_app.enrollment_gym_id,
        'membership.application.member_number_reserved','membership_application',
        p_application_id::text,
        jsonb_build_object('participantId',v_participant.id,
          'participantOrder',v_participant.participant_order,
          'reservedMemberNumber',v_number));
    end if;
  end loop;
  if v_total_count=0 then raise exception 'Membership application has no participants.'; end if;

  return jsonb_build_object('newReservations',v_new_count,'alreadyFinal',false);
end;
$function$;


-- Only aggregate counts, never member or payment details, are used by the voucher picker.
create or replace view public.bgm_pending_voucher_reservations with (security_invoker = true) as
select voucher_id, count(*)::integer as reserved_uses
from public.bgm_membership_payment_receipts
where voucher_id is not null and activated_at is null
group by voucher_id;
revoke all on public.bgm_pending_voucher_reservations from public, anon, authenticated;
grant select on public.bgm_pending_voucher_reservations to service_role;

do $verify$
declare fn regprocedure; t regclass;
begin
 foreach fn in array array['public.bgm_record_membership_payment(uuid,text,text,text,text,uuid,timestamptz,integer,jsonb,jsonb)'::regprocedure,'public.bgm_confirm_paid_membership_print(uuid,uuid,uuid)'::regprocedure,'public.bgm_activate_paid_membership(uuid,uuid,text,uuid,boolean,uuid[])'::regprocedure] loop
 if has_function_privilege('anon',fn,'execute') or has_function_privilege('authenticated',fn,'execute') or not has_function_privilege('service_role',fn,'execute') then raise exception 'Invalid function grants: %',fn; end if;
 end loop;
 foreach t in array array['public.bgm_membership_payment_receipts'::regclass,'public.bgm_paid_membership_holds'::regclass] loop
 if not exists(select 1 from pg_class where oid=t and relrowsecurity) or has_table_privilege('anon',t,'select,insert,update,delete') or has_table_privilege('authenticated',t,'select,insert,update,delete') then raise exception 'Invalid table protection: %',t; end if;
 end loop;
 foreach t in array array['public.bgm_end_of_day_paid_applications'::regclass,'public.bgm_pending_voucher_reservations'::regclass] loop
 if has_table_privilege('anon',t,'select') or has_table_privilege('authenticated',t,'select') or not has_table_privilege('service_role',t,'select') then raise exception 'Invalid view grants: %',t; end if;
 end loop;
 if exists(select 1 from public.bgm_membership_payment_receipts) or exists(select 1 from public.bgm_paid_membership_holds) then raise exception 'Unexpected payment data'; end if;
 if not exists(select 1 from information_schema.columns where table_schema='public' and table_name='bgm_membership_payment_receipts' and column_name='voucher_percentage' and data_type='numeric') then raise exception 'Receipt decimal percentage missing'; end if;
 if md5(pg_get_functiondef('public.bgm_submit_combined_end_of_day(text,uuid,text,date,jsonb,integer,integer,text,integer,timestamptz,integer,integer,integer)'::regprocedure))<>'d6307bc202ff2728ebc4540392966ce8' then raise exception 'Combined EOD changed unexpectedly'; end if;
end;
$verify$;
select 'LIVE payment schema validation passed; rolling back' as result;
rollback;
