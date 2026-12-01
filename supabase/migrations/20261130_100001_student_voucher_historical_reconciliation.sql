-- Historical internal reconciliation of accepted Student Voucher applications.
-- Preserve original figures in audit; historical exceptions require evidence review.
-- Never change membership dates, price paid, eligibility settings or successful_uses.
do $reconcile$
declare g text; app_rec record; s record; v record; delta integer; n integer;
begin
  if not exists(select 1 from public.bgm_discount_codes where upper(btrim(code))='STUDENT VOUCHER' and reimbursement_value_cents=30000) then
    raise exception 'Student Voucher reimbursement configuration differs';
  end if;
  for g in select distinct enrollment_gym_id from public.bgm_membership_applications
    where status='activated' and upper(btrim(discount_code_snapshot))='STUDENT VOUCHER' order by 1
  loop
    perform pg_advisory_xact_lock(hashtextextended('bgm-eod:'||g,0));
  end loop;
  create temporary table bgm_student_reconcile_20261130 on commit drop as
    select a.id application_id,a.enrollment_gym_id gym_id,a.application_reference,a.application_kind,a.membership_type,a.duration_key,
      a.discount_reimbursement_cents_snapshot old_cents,
      (a.membership_type is distinct from 'student' or a.duration_key is distinct from '6_months') review_needed,
      r.id report_id
    from public.bgm_membership_applications a
    left join lateral (select e.id from public.bgm_end_of_day_reports e
      where e.gym_id=a.enrollment_gym_id
        and coalesce(a.payment_received_at,a.activated_at,a.submitted_at)<=e.shift_ended_at
        and (coalesce(a.payment_received_at,a.activated_at,a.submitted_at)>e.shift_started_at or
          (coalesce(a.payment_received_at,a.activated_at,a.submitted_at)=e.shift_started_at
           and not exists(select 1 from public.bgm_end_of_day_reports prior where prior.gym_id=e.gym_id and prior.shift_ended_at<=e.shift_started_at and prior.id<>e.id)))
      order by e.shift_ended_at limit 1) r on true
    where a.status='activated' and upper(btrim(a.discount_code_snapshot))='STUDENT VOUCHER'
      and a.application_kind in ('new','renewal');
  if exists(select 1 from pg_temp.bgm_student_reconcile_20261130 where coalesce(old_cents,0) not in (0,30000)) then
    raise exception 'Unexpected historical reimbursement; review before correcting';
  end if;
  -- Before changing a closed shift ensure its existing voucher line matches already recorded amounts.
  if exists(
    select 1 from (select report_id,count(*) filter(where old_cents=30000) expected_count
      from pg_temp.bgm_student_reconcile_20261130 where report_id is not null group by report_id) x
      left join lateral(select count(*) lines,coalesce(sum(quantity),0) quantity,coalesce(sum(reimbursement_total_cents),0) cents
        from public.bgm_end_of_day_vouchers where report_id=x.report_id and upper(btrim(voucher_code))='STUDENT VOUCHER') y on true
    where y.lines>1 or y.quantity<>x.expected_count or y.cents<>x.expected_count*30000
  ) then raise exception 'Historical Student Voucher line differs from recorded snapshots'; end if;
  for app_rec in select * from pg_temp.bgm_student_reconcile_20261130 where coalesce(old_cents,0)=0 loop
    update public.bgm_membership_applications set discount_reimbursement_cents_snapshot=30000
      where id=app_rec.application_id and status='activated' and discount_reimbursement_cents_snapshot is not distinct from app_rec.old_cents;
    if not found then raise exception 'Application changed during voucher reconciliation'; end if;
    insert into public.bgm_audit_log(context_gym_id,staff_name,action_key,entity_type,entity_id,before_data,after_data)
      values(app_rec.gym_id,'System correction','student_voucher.reimbursement_corrected','membership_application',app_rec.application_id::text,
        jsonb_build_object('reimbursementCents',app_rec.old_cents),
        jsonb_build_object('expectedReimbursementCents',30000,'fundsReceivedConfirmed',false,'eligibilityReviewRequired',app_rec.review_needed,
          'applicationReference',app_rec.application_reference,'applicationKind',app_rec.application_kind,'membershipType',app_rec.membership_type,'durationKey',app_rec.duration_key,'reportId',app_rec.report_id));
  end loop;
  for s in select report_id,
      count(*) filter(where coalesce(old_cents,0)=0 and application_kind='new')::integer new_missing,
      count(*) filter(where coalesce(old_cents,0)=0 and application_kind='renewal')::integer renewal_missing,
      count(*) filter(where review_needed)::integer review_count
    from pg_temp.bgm_student_reconcile_20261130 where report_id is not null group by report_id
  loop
    n:=s.new_missing+s.renewal_missing; delta:=n*30000;
    select * into v from public.bgm_end_of_day_reports where id=s.report_id for update;
    if n>0 or v.student_voucher_review_count<>s.review_count then
      insert into public.bgm_audit_log(context_gym_id,staff_name,action_key,entity_type,entity_id,before_data,after_data)
        values(v.gym_id,'System correction','end_of_day.student_voucher_reconciled','end_of_day_report',s.report_id::text,
          jsonb_build_object('membershipsCardCents',v.memberships_card_cents,'renewalsCardCents',v.renewals_card_cents,'voucherReimbursementCents',v.voucher_reimbursement_cents,'grossCents',v.gross_cents,'dailyTotalCents',v.daily_total_cents,'studentVoucherReviewCount',v.student_voucher_review_count),
          jsonb_build_object('membershipsCardCents',v.memberships_card_cents+s.new_missing*30000,'renewalsCardCents',v.renewals_card_cents+s.renewal_missing*30000,'voucherReimbursementCents',v.voucher_reimbursement_cents+delta,'grossCents',v.gross_cents+delta,'dailyTotalCents',v.daily_total_cents+delta,'studentVoucherReviewCount',s.review_count,'addedExpectedReimbursementCents',delta,'fundsReceivedConfirmed',false));
      update public.bgm_end_of_day_reports set
        memberships_card_cents=memberships_card_cents+s.new_missing*30000,
        renewals_card_cents=renewals_card_cents+s.renewal_missing*30000,
        voucher_reimbursement_cents=voucher_reimbursement_cents+delta,
        gross_cents=gross_cents+delta,daily_total_cents=daily_total_cents+delta,
        student_voucher_review_count=s.review_count where id=s.report_id;
      if n>0 then
        update public.bgm_end_of_day_vouchers set quantity=quantity+n,reimbursement_total_cents=reimbursement_total_cents+delta
          where report_id=s.report_id and upper(btrim(voucher_code))='STUDENT VOUCHER';
        if not found then
          insert into public.bgm_end_of_day_vouchers(report_id,voucher_code,quantity,reimbursement_total_cents,sort_order)
            select s.report_id,'STUDENT VOUCHER',n,delta,coalesce(max(sort_order),-1)+1 from public.bgm_end_of_day_vouchers where report_id=s.report_id;
        end if;
      end if;
    end if;
  end loop;
end $reconcile$;
