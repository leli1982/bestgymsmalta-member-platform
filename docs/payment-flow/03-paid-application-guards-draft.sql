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
  existing_member_id uuid references public.bgm_members(id) on delete restrict,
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
    if new.successful_uses::bigint+reservations>new.max_uses then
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
      or new.voucher_terms_snapshot is distinct from r.voucher_terms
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
      new.date_of_birth,new.member_number,new.access_scope,new.access_gym_id,
      new.pending_access_scope,new.pending_access_gym_id,new.pending_access_effective_date)
      is distinct from row(old.membership_expiry,old.membership_period,old.enrollment_date,old.enrollment_gym_id,
      old.date_of_birth,old.member_number,old.access_scope,old.access_gym_id,
      old.pending_access_scope,old.pending_access_gym_id,old.pending_access_effective_date) then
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

-- The final payment RPC must populate holds in the same transaction before
-- changing application status; the final activation must verify/release them.
-- Review performance and lock ordering in TEST before enabling any new route.
