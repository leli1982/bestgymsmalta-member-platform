-- TEST ONLY: manually run in TEST SQL Editor, never in production.
-- Depends on payment receipt schema in PR #148. Commits only after preservation checks pass.
-- Exact numeric storage; reject excess precision instead of silently rounding.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '90s';
do $$
begin
  if not exists (select 1 from public.bgm_end_of_day_reports where id='0589be1b-0dc8-4e3a-adae-b51b7ab29177' and gym_id='bgm-kirkop' and counted_cash_cents=8400 and counted_card_cents=8600) then
    raise exception 'TEST fixture missing; abort';
  end if;
end $$;
create temporary table decimal_before_0 on commit drop as select id, percentage::numeric as pct from public.bgm_discount_codes;
create temporary table decimal_before_1 on commit drop as select id, discount_percentage_snapshot::numeric as pct from public.bgm_membership_applications;
create temporary table decimal_before_2 on commit drop as select id, voucher_percentage::numeric as pct from public.bgm_membership_payment_receipts;
create temporary table decimal_before_3 on commit drop as select id, voucher_percentage::numeric as pct from public.bgm_legacy_member_voucher_corrections;
create temporary table decimal_before_4 on commit drop as select id, voucher_percentage::numeric as pct from public.bgm_member_refund_alerts;
alter table public.bgm_discount_codes alter column percentage type numeric using percentage::numeric;
alter table public.bgm_discount_codes add constraint bgm_discount_codes_decimal_pct_check check (percentage is null or (percentage between 0 and 100 and percentage=trunc(percentage,2)));
alter table public.bgm_membership_applications alter column discount_percentage_snapshot type numeric using discount_percentage_snapshot::numeric;
alter table public.bgm_membership_applications add constraint bgm_membership_applications_decimal_pct_check check (discount_percentage_snapshot is null or (discount_percentage_snapshot between 0 and 100 and discount_percentage_snapshot=trunc(discount_percentage_snapshot,2)));
alter table public.bgm_membership_payment_receipts alter column voucher_percentage type numeric using voucher_percentage::numeric;
alter table public.bgm_membership_payment_receipts add constraint bgm_membership_payment_receipts_decimal_pct_check check (voucher_percentage is null or (voucher_percentage between 0 and 100 and voucher_percentage=trunc(voucher_percentage,2)));
alter table public.bgm_legacy_member_voucher_corrections alter column voucher_percentage type numeric using voucher_percentage::numeric;
alter table public.bgm_legacy_member_voucher_corrections add constraint bgm_legacy_member_voucher_corrections_decimal_pct_check check (voucher_percentage is null or (voucher_percentage between 0 and 100 and voucher_percentage=trunc(voucher_percentage,2)));
alter table public.bgm_member_refund_alerts alter column voucher_percentage type numeric using voucher_percentage::numeric;
alter table public.bgm_member_refund_alerts add constraint bgm_member_refund_alerts_decimal_pct_check check (voucher_percentage is null or (voucher_percentage between 0 and 100 and voucher_percentage=trunc(voucher_percentage,2)));
do $$
begin
  if exists (select id,pct from decimal_before_0 except select id,percentage from public.bgm_discount_codes) or exists (select id,percentage from public.bgm_discount_codes except select id,pct from decimal_before_0) then raise exception 'Historical percentage mismatch: bgm_discount_codes'; end if;
  if exists (select id,pct from decimal_before_1 except select id,discount_percentage_snapshot from public.bgm_membership_applications) or exists (select id,discount_percentage_snapshot from public.bgm_membership_applications except select id,pct from decimal_before_1) then raise exception 'Historical percentage mismatch: bgm_membership_applications'; end if;
  if exists (select id,pct from decimal_before_2 except select id,voucher_percentage from public.bgm_membership_payment_receipts) or exists (select id,voucher_percentage from public.bgm_membership_payment_receipts except select id,pct from decimal_before_2) then raise exception 'Historical percentage mismatch: bgm_membership_payment_receipts'; end if;
  if exists (select id,pct from decimal_before_3 except select id,voucher_percentage from public.bgm_legacy_member_voucher_corrections) or exists (select id,voucher_percentage from public.bgm_legacy_member_voucher_corrections except select id,pct from decimal_before_3) then raise exception 'Historical percentage mismatch: bgm_legacy_member_voucher_corrections'; end if;
  if exists (select id,pct from decimal_before_4 except select id,voucher_percentage from public.bgm_member_refund_alerts) or exists (select id,voucher_percentage from public.bgm_member_refund_alerts except select id,pct from decimal_before_4) then raise exception 'Historical percentage mismatch: bgm_member_refund_alerts'; end if;
  if round(21500*36.7/100.0)<>7891 or round(10000*33.33/100.0)<>3333 or round(1*50/100.0)<>1 or round(250*36.6/100.0)<>92 then raise exception 'Cent rounding mismatch'; end if;
end $$;
select 'Decimal percentage schema and historical preservation verified; committing TEST installation' as result;
commit;
