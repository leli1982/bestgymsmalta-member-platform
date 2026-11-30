-- New staff closures record the actual combined till and card-terminal counts.
-- Existing reports, original submit RPCs and official revenue totals are preserved.
alter table public.bgm_end_of_day_reports
  add column counted_cash_cents integer,
  add column counted_card_cents integer;

alter table public.bgm_end_of_day_reports
  drop constraint bgm_eod_bar_reconciliation_check,
  add constraint bgm_eod_bar_reconciliation_check check (
    (counted_cash_cents is null and counted_card_cents is null and (
      (bar_cash_cents is null and bar_card_cents is null and bar_discrepancy_reason is null)
      or (bar_cash_cents is not null and bar_card_cents is not null
        and bar_cash_cents between 0 and 100000000
        and bar_card_cents between 0 and 100000000
        and (bar_cash_cents::bigint + bar_card_cents = bar_sales_cents
          or (bar_discrepancy_reason is not null and length(btrim(bar_discrepancy_reason)) between 1 and 250)))
    ))
    or (
      counted_cash_cents is not null and counted_card_cents is not null
      and counted_cash_cents between 0 and 100000000 and counted_card_cents between 0 and 100000000
      and bar_cash_cents is not null and bar_card_cents is not null
      and bar_cash_cents::bigint = counted_cash_cents::bigint - memberships_cash_cents - renewals_cash_cents
      and bar_card_cents::bigint = counted_card_cents::bigint - memberships_card_cents - renewals_card_cents + voucher_reimbursement_cents
      and ( (bar_cash_cents >= 0 and bar_card_cents >= 0 and bar_cash_cents::bigint + bar_card_cents = bar_sales_cents)
         or (bar_discrepancy_reason is not null and length(btrim(bar_discrepancy_reason)) between 1 and 250))
    )
  );

-- Use the existing authoritative atomic shift-close transaction and verify the
-- exact saved membership totals before accepting closing counts. Any stale
-- preview or invalid reconciliation rolls back the report, audit and Bar reset.
create function public.bgm_submit_combined_end_of_day(
  p_gym_id text, p_system_user_id uuid, p_staff_name text, p_business_date date,
  p_expenses jsonb, p_counted_cash_cents integer, p_counted_card_cents integer,
  p_bar_discrepancy_reason text, p_expected_bar_cents integer,
  p_expected_shift_start timestamptz, p_expected_membership_cash_cents integer,
  p_expected_membership_card_cents integer, p_expected_voucher_cents integer
) returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  v_latest_shift timestamptz;
  v_result jsonb;
  v_report public.bgm_end_of_day_reports%rowtype;
  v_report_id uuid;
  v_membership_cash bigint;
  v_membership_card bigint;
  v_bar_cash bigint;
  v_bar_card bigint;
  v_difference bigint;
  v_reason text := nullif(btrim(coalesce(p_bar_discrepancy_reason,'')), '');
begin
  if p_counted_cash_cents is null or p_counted_card_cents is null
    or p_counted_cash_cents not between 0 and 100000000
    or p_counted_card_cents not between 0 and 100000000
    or p_expected_bar_cents is null or p_expected_bar_cents < 0
    or p_expected_membership_cash_cents is null or p_expected_membership_cash_cents < 0
    or p_expected_membership_card_cents is null or p_expected_membership_card_cents < 0
    or p_expected_voucher_cents is null or p_expected_voucher_cents < 0
    or p_expected_voucher_cents > p_expected_membership_card_cents
    or length(coalesce(v_reason,'')) > 250 then
    raise exception 'Invalid closing reconciliation amounts or reason.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('bgm-eod:' || p_gym_id, 0));
  select shift_ended_at into v_latest_shift from public.bgm_end_of_day_reports
    where gym_id=p_gym_id order by shift_ended_at desc limit 1;
  if v_latest_shift is distinct from p_expected_shift_start then
    raise exception 'End of Day has changed. Refresh and review the current shift.';
  end if;

  v_result := public.bgm_submit_end_of_day(p_gym_id,p_system_user_id,p_staff_name,p_business_date,p_expenses);
  v_report_id := (v_result->>'reportId')::uuid;
  select * into strict v_report from public.bgm_end_of_day_reports where id=v_report_id;
  v_membership_cash := v_report.memberships_cash_cents::bigint + v_report.renewals_cash_cents;
  v_membership_card := v_report.memberships_card_cents::bigint + v_report.renewals_card_cents;
  if v_report.bar_sales_cents is distinct from p_expected_bar_cents
     or v_membership_cash is distinct from p_expected_membership_cash_cents::bigint
     or v_membership_card is distinct from p_expected_membership_card_cents::bigint
     or v_report.voucher_reimbursement_cents is distinct from p_expected_voucher_cents then
    raise exception 'Sales total has changed. Refresh End of Day and review the amounts.';
  end if;
  v_bar_cash := p_counted_cash_cents::bigint - v_membership_cash;
  v_bar_card := p_counted_card_cents::bigint - (v_membership_card - v_report.voucher_reimbursement_cents);
  v_difference := v_bar_cash + v_bar_card - v_report.bar_sales_cents;
  if (v_difference <> 0 or v_bar_cash < 0 or v_bar_card < 0) and v_reason is null then
    raise exception 'A reason is required for the closing discrepancy.';
  end if;
  if v_difference = 0 and v_bar_cash >= 0 and v_bar_card >= 0 then v_reason := null; end if;
  update public.bgm_end_of_day_reports set
    counted_cash_cents=p_counted_cash_cents, counted_card_cents=p_counted_card_cents,
    bar_cash_cents=v_bar_cash::integer, bar_card_cents=v_bar_card::integer,
    bar_discrepancy_reason=v_reason where id=v_report_id;
  update public.bgm_audit_log set after_data=coalesce(after_data,'{}'::jsonb) || jsonb_build_object(
    'closingMode','combined','countedCashCents',p_counted_cash_cents,'countedCardCents',p_counted_card_cents,
    'barCashCents',v_bar_cash,'barCardCents',v_bar_card,
    'barDiscrepancyCents',v_difference,'barDiscrepancyReason',v_reason)
    where action_key='end_of_day.submitted' and entity_type='end_of_day_report' and entity_id=v_report_id::text;
  return v_result;
end;
$$;
revoke all on function public.bgm_submit_combined_end_of_day(text,uuid,text,date,jsonb,integer,integer,text,integer,timestamptz,integer,integer,integer) from public,anon,authenticated;
grant execute on function public.bgm_submit_combined_end_of_day(text,uuid,text,date,jsonb,integer,integer,text,integer,timestamptz,integer,integer,integer) to service_role;
