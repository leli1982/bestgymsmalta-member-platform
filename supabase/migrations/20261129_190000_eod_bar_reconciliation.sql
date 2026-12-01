-- Additive, nullable fields preserve historical reports and the old RPC.
alter table public.bgm_end_of_day_reports
  add column bar_cash_cents integer,
  add column bar_card_cents integer,
  add column bar_discrepancy_reason text,
  add constraint bgm_eod_bar_reconciliation_check check (
    (bar_cash_cents is null and bar_card_cents is null and bar_discrepancy_reason is null)
    or (bar_cash_cents is not null and bar_card_cents is not null
      and bar_cash_cents between 0 and 100000000
      and bar_card_cents between 0 and 100000000
      and (bar_cash_cents::bigint + bar_card_cents = bar_sales_cents
        or (bar_discrepancy_reason is not null and length(btrim(bar_discrepancy_reason)) between 1 and 250)))
  );

-- Reuse the existing atomic shift close; any validation failure rolls back
-- the report, audit and Bar reset together. A stale preview cannot close a new shift.
create function public.bgm_submit_reconciled_end_of_day(
  p_gym_id text, p_system_user_id uuid, p_staff_name text, p_business_date date,
  p_expenses jsonb, p_bar_cash_cents integer, p_bar_card_cents integer,
  p_bar_discrepancy_reason text, p_expected_bar_cents integer,
  p_expected_shift_start timestamptz
) returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  v_latest_shift timestamptz;
  v_result jsonb;
  v_report_id uuid;
  v_expected bigint;
  v_difference bigint;
  v_reason text := nullif(btrim(coalesce(p_bar_discrepancy_reason,'')), '');
begin
  if p_bar_cash_cents is null or p_bar_card_cents is null
    or p_bar_cash_cents not between 0 and 100000000
    or p_bar_card_cents not between 0 and 100000000
    or p_expected_bar_cents is null or p_expected_bar_cents < 0
    or length(coalesce(v_reason,'')) > 250 then
    raise exception 'Invalid Bar reconciliation amounts or reason.';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('bgm-eod:' || p_gym_id, 0));
  select shift_ended_at into v_latest_shift from public.bgm_end_of_day_reports
    where gym_id=p_gym_id order by shift_ended_at desc limit 1;
  if v_latest_shift is distinct from p_expected_shift_start then
    raise exception 'End of Day has changed. Refresh and review the current shift.';
  end if;
  v_result := public.bgm_submit_end_of_day(p_gym_id,p_system_user_id,p_staff_name,p_business_date,p_expenses);
  v_report_id := (v_result->>'reportId')::uuid;
  v_expected := (v_result->>'barSalesCents')::bigint;
  if v_expected is distinct from p_expected_bar_cents::bigint then
    raise exception 'Bar total has changed. Refresh End of Day and review the amounts.';
  end if;
  v_difference := p_bar_cash_cents::bigint + p_bar_card_cents - v_expected;
  if v_difference <> 0 and v_reason is null then
    raise exception 'A reason is required for the Bar discrepancy.';
  end if;
  if v_difference = 0 then v_reason := null; end if;
  update public.bgm_end_of_day_reports set bar_cash_cents=p_bar_cash_cents,
    bar_card_cents=p_bar_card_cents, bar_discrepancy_reason=v_reason where id=v_report_id;
  update public.bgm_audit_log set after_data=after_data || jsonb_build_object(
    'barCashCents',p_bar_cash_cents,'barCardCents',p_bar_card_cents,
    'barDiscrepancyCents',v_difference,'barDiscrepancyReason',v_reason)
    where action_key='end_of_day.submitted' and entity_type='end_of_day_report' and entity_id=v_report_id::text;
  return v_result;
end;
$$;
revoke all on function public.bgm_submit_reconciled_end_of_day(text,uuid,text,date,jsonb,integer,integer,text,integer,timestamptz) from public,anon,authenticated;
grant execute on function public.bgm_submit_reconciled_end_of_day(text,uuid,text,date,jsonb,integer,integer,text,integer,timestamptz) to service_role;
