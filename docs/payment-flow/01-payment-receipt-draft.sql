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
  collected_by_system_user_id uuid not null references public.bgm_system_users(id) on delete restrict,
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
  voucher_percentage integer,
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
  printed_by_system_user_id uuid references public.bgm_system_users(id) on delete restrict,
  signed_at timestamptz,
  signed_by_system_user_id uuid references public.bgm_system_users(id) on delete restrict,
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
