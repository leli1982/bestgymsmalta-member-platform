-- Expected reimbursement for every accepted new or renewal voucher activation.
-- This is not a record of funds received from government.
alter table public.bgm_end_of_day_reports add column student_voucher_review_count integer not null default 0 check (student_voucher_review_count >= 0);
CREATE OR REPLACE FUNCTION public.bgm_snapshot_membership_payment_business_data()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_reimbursement integer;
  v_new_activation boolean := false;
begin
  if tg_op = 'INSERT' then
    v_new_activation := new.status = 'activated';
  else
    v_new_activation := new.status = 'activated' and old.status is distinct from 'activated';
  end if;

  if not v_new_activation then
    return new;
  end if;

  if new.payment_business_date is null then
    if new.application_source = 'offline_staff' and new.submitted_on_malta is not null then
      new.payment_business_date := new.submitted_on_malta;
    elsif new.payment_received_at is not null then
      new.payment_business_date := (new.payment_received_at at time zone 'Europe/Malta')::date;
    else
      new.payment_business_date := (now() at time zone 'Europe/Malta')::date;
    end if;
  end if;

  if new.application_kind in ('new', 'renewal')
     and new.discount_code_id is not null
     and new.discount_reimbursement_cents_snapshot is null then
    select reimbursement_value_cents into v_reimbursement
    from public.bgm_discount_codes
    where id = new.discount_code_id;
    new.discount_reimbursement_cents_snapshot := v_reimbursement;
  end if;

  return new;
end;
$function$;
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
  v_shift_end timestamptz := now();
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
  from public.bgm_membership_applications
  where status = 'activated'
    and enrollment_gym_id = p_gym_id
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
  from public.bgm_membership_applications
  where status = 'activated'
    and enrollment_gym_id = p_gym_id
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
