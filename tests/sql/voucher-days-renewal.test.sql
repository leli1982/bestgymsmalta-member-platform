begin;
do $test$
declare u uuid; v public.bgm_discount_codes%rowtype; app public.bgm_membership_applications%rowtype; a uuid; p uuid; m uuid; res jsonb; tag text:=replace(gen_random_uuid()::text,'-',''); today date:=(now() at time zone 'Europe/Malta')::date; initial_expiry date; renewal_expiry date;
begin
 select id into u from public.bgm_system_users where active and is_super_admin limit 1;
 insert into public.bgm_discount_codes(code,percentage,active,reimbursement_value_cents,extension_days,bonus_months,bonus_days,bonus_valid_from,bonus_valid_until)
 values('QA-'||tag,0,true,null,7,0,0,null,null) returning * into v;
 insert into public.bgm_membership_applications(application_reference,membership_type,duration_key,enrollment_gym_id,staff_name,status,application_kind,start_date,expiry_date,access_scope)
 values('QA-NEW-'||tag,'single','1_month','bgm-talqroqq','QA only','submitted','new',today,public.bgm_add_voucher_months(today,1),'network') returning * into app;
 a:=app.id;
 insert into public.bgm_membership_application_members(application_id,participant_order,first_name,last_name,date_of_birth,id_verified_at)
 values(a,1,'QA','Renewal '||tag,'1990-01-01',now()) returning id into p;
 insert into public.bgm_member_card_credentials(barcode_value,application_member_id,status) values('QA-'||tag,p,'reserved');
 res:=public.bgm_activate_membership_with_voucher_quote(a,'cash',null,'QA only',v.code,u,public.bgm_membership_voucher_quote(v,app));
 m:=(res->'members'->0->>'memberId')::uuid;
 initial_expiry:=app.expiry_date+7;
 if not exists(select 1 from public.bgm_members where id=m and membership_expiry=initial_expiry) then raise exception 'new membership wrong expiry'; end if;
 if not exists(select 1 from public.bgm_membership_applications where id=a and coalesce(discount_reimbursement_cents_snapshot,0)=0 and final_amount_cents=base_price_cents and voucher_extension_months_snapshot=0 and voucher_extension_days_snapshot=7) then raise exception 'new reimbursement or extension incorrect'; end if;
 update public.bgm_discount_codes set bonus_months=1, bonus_days=3, bonus_valid_from=today, bonus_valid_until=today where id=v.id returning * into v;
 if public.bgm_voucher_effective_days(v,today)<>10 or public.bgm_voucher_effective_days(v,today+1)<>7 or public.bgm_voucher_effective_extension(v,today)<>1 or public.bgm_voucher_effective_extension(v,today+1)<>0 then raise exception 'timed bonus boundaries incorrect'; end if;
 insert into public.bgm_membership_applications(application_reference,membership_type,duration_key,enrollment_gym_id,staff_name,status,application_kind,start_date,expiry_date,access_scope)
 values('QA-RENEW-'||tag,'single','1_month','bgm-talqroqq','QA only','submitted','renewal',initial_expiry+1,public.bgm_add_voucher_months(initial_expiry+1,1),'network') returning * into app;
 a:=app.id;
 insert into public.bgm_membership_application_members(application_id,participant_order,first_name,last_name,date_of_birth,id_verified_at,existing_member_id,identity_match_state,renewal_card_action,renewal_scanned_barcode,renewal_card_verified_at)
 values(a,1,'QA','Renewal '||tag,'1990-01-01',now(),m,'active','keep','QA-'||tag,now());
 res:=public.bgm_activate_membership_with_voucher_quote(a,'cash',null,'QA only',v.code,u,public.bgm_membership_voucher_quote(v,app));
 renewal_expiry:=public.bgm_add_voucher_months(app.expiry_date,1)+10;
 if not exists(select 1 from public.bgm_members where id=m and membership_expiry=renewal_expiry) then raise exception 'renewal wrong expiry'; end if;
 -- Day-only and mixed extensions do not alter price or create reimbursement.
 if not exists(select 1 from public.bgm_membership_applications where id=a and coalesce(discount_reimbursement_cents_snapshot,0)=0 and final_amount_cents=base_price_cents and voucher_extension_months_snapshot=1 and voucher_extension_days_snapshot=10) then raise exception 'renewal accounting or extension incorrect'; end if;
 if not exists(select 1 from public.bgm_memberships where application_id=a and expiry_date=renewal_expiry and voucher_extension_months_snapshot=1 and voucher_extension_days_snapshot=10) then raise exception 'renewal membership snapshot incorrect'; end if;
 res:=public.bgm_activate_membership_with_voucher_quote(a,'cash',null,'QA only',v.code,u,public.bgm_membership_voucher_quote(v,app));
 if coalesce((res->>'idempotent')::boolean,false) is not true then raise exception 'activation retry was not idempotent'; end if;
 if (select successful_uses from public.bgm_discount_codes where id=v.id)<>2 then raise exception 'incorrect uses'; end if;
 if not exists(select 1 from public.bgm_member_card_credentials where member_id=m and barcode_value='QA-'||tag and status='active') then raise exception 'renewal card changed'; end if;
end $test$;
select 'PASS: day-only new, mixed renewal, bonus boundaries, same card and unchanged price' result;
rollback;