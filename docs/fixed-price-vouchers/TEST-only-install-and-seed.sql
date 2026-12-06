-- TEST ONLY: vlvyqdjhzdcxatilbdiv. Never run this script in LIVE.
-- No data insertion or changes to existing vouchers. All prior functions checked.
begin;
set local search_path=public,extensions;
set local lock_timeout='3s';
set local statement_timeout='120s';
do $preflight$
begin
  if not exists(select 1 from public.bgm_end_of_day_reports where id='0589be1b-0dc8-4e3a-adae-b51b7ab29177')
    or exists(select 1 from public.bgm_end_of_day_reports where id='4482386d-2dad-488f-8b11-28b85c6ed8e5')
  then raise exception 'Wrong environment: this script is for the verified BGM TEST database only'; end if;
  if exists(select 1 from public.bgm_discount_codes where upper(btrim(code))='SPRACHCAFE') then raise exception 'SPRACHCAFE already exists'; end if;
  if exists(select 1 from information_schema.columns where table_schema='public' and table_name='bgm_discount_codes' and column_name='fixed_prices_cents') then raise exception 'Fixed price schema already exists; abort'; end if;
  if (select md5(pg_get_functiondef(to_regprocedure('bgm_activate_membership_application(uuid,text,uuid)')))) is distinct from '6fcd2396e60cf4dcac77d9b62601de0b' then raise exception 'Function mismatch: bgm_activate_membership_application(uuid,text,uuid)'; end if;
  if (select md5(pg_get_functiondef(to_regprocedure('bgm_activate_membership_application(uuid,text,text,text,text,uuid)')))) is distinct from 'a0e14200c5d2deb3e7762b78cffd7ff7' then raise exception 'Function mismatch: bgm_activate_membership_application(uuid,text,text,text,text,uuid)'; end if;
  if (select md5(pg_get_functiondef(to_regprocedure('bgm_record_membership_payment(uuid,text,text,text,text,uuid,timestamp with time zone,integer,jsonb,jsonb)')))) is distinct from '04189e863ba79dfe9ab8e4136ae68c02' then raise exception 'Function mismatch: bgm_record_membership_payment(uuid,text,text,text,text,uuid,timestamp with time zone,integer,jsonb,jsonb)'; end if;
  if (select md5(pg_get_functiondef(to_regprocedure('bgm_voucher_approval_terms(bgm_discount_codes)')))) is distinct from '5a6e910bd6d8826d3a61f0f1ca2d1202' then raise exception 'Function mismatch: bgm_voucher_approval_terms(bgm_discount_codes)'; end if;
  if (select md5(pg_get_functiondef(to_regprocedure('bgm_voucher_has_advanced_terms(bgm_discount_codes)')))) is distinct from '626d88446d99f4b05e22ff3d8508da42' then raise exception 'Function mismatch: bgm_voucher_has_advanced_terms(bgm_discount_codes)'; end if;
  if (select md5(pg_get_functiondef(to_regprocedure('bgm_voucher_is_eligible(bgm_discount_codes,bgm_membership_applications)')))) is distinct from 'f28928f34e41af0935a9f9f2e563780c' then raise exception 'Function mismatch: bgm_voucher_is_eligible(bgm_discount_codes,bgm_membership_applications)'; end if;
  if (select pg_get_constraintdef(oid) from pg_constraint where conrelid='public.bgm_discount_codes'::regclass and conname='bgm_discount_codes_promotion_check') is distinct from $oldcheck$CHECK (((extension_months >= 0) AND (extension_months <= 120) AND ((extension_days >= 0) AND (extension_days <= 365)) AND ((percentage > (0)::numeric) OR (extension_months > 0) OR (extension_days > 0)) AND (((extension_months = 0) AND (extension_days = 0)) OR (COALESCE(reimbursement_value_cents, 0) = 0)) AND ((eligible_duration_keys IS NULL) OR ((cardinality(eligible_duration_keys) > 0) AND (array_position(eligible_duration_keys, NULL::text) IS NULL) AND (eligible_duration_keys <@ ARRAY['1_session'::text, '1_week'::text, '2_weeks'::text, '1_month'::text, '3_months'::text, '6_months'::text, '1_year'::text]))) AND (((extension_months = 0) AND (extension_days = 0)) OR (eligible_duration_keys IS NULL) OR (NOT ('1_session'::text = ANY (eligible_duration_keys)))) AND ((eligible_membership_types IS NULL) OR ((cardinality(eligible_membership_types) > 0) AND (array_position(eligible_membership_types, NULL::text) IS NULL) AND (eligible_membership_types <@ ARRAY['single'::text, 'student'::text, 'couples'::text]))) AND ((eligible_application_kinds IS NULL) OR ((cardinality(eligible_application_kinds) > 0) AND (array_position(eligible_application_kinds, NULL::text) IS NULL) AND (eligible_application_kinds <@ ARRAY['new'::text, 'renewal'::text]))) AND ((eligible_gym_ids IS NULL) OR ((cardinality(eligible_gym_ids) > 0) AND (array_position(eligible_gym_ids, NULL::text) IS NULL)))))$oldcheck$ then raise exception 'Promotion constraint mismatch'; end if;
end
$preflight$;
alter table public.bgm_discount_codes add column fixed_prices_cents jsonb;
-- Restrict maps to positive integer cents and supported membership durations.
-- Single sessions are intentionally excluded: these are bar sales.
create function public.bgm_valid_fixed_voucher_prices(p_prices jsonb)
returns boolean language sql immutable strict set search_path to '' as $function$
select case when jsonb_typeof(p_prices)='object' then
  p_prices<>'{}'::jsonb and not exists (
    select 1 from jsonb_each(p_prices) e
    where e.key not in ('1_week','2_weeks','1_month','3_months','6_months','1_year')
       or jsonb_typeof(e.value)<>'number' or e.value::text !~ '^[1-9][0-9]{0,7}$'
  )
else false end;
$function$;
revoke all on function public.bgm_valid_fixed_voucher_prices(jsonb) from public,anon,authenticated;
grant execute on function public.bgm_valid_fixed_voucher_prices(jsonb) to service_role;
alter table public.bgm_discount_codes drop constraint bgm_discount_codes_promotion_check;
alter table public.bgm_discount_codes add constraint bgm_discount_codes_promotion_check CHECK (((extension_months >= 0) AND (extension_months <= 120) AND ((extension_days >= 0) AND (extension_days <= 365)) AND ((percentage > (0)::numeric) OR (extension_months > 0) OR (extension_days > 0) OR (fixed_prices_cents IS NOT NULL)) AND (((extension_months = 0) AND (extension_days = 0)) OR (COALESCE(reimbursement_value_cents, 0) = 0)) AND ((eligible_duration_keys IS NULL) OR ((cardinality(eligible_duration_keys) > 0) AND (array_position(eligible_duration_keys, NULL::text) IS NULL) AND (eligible_duration_keys <@ ARRAY['1_session'::text, '1_week'::text, '2_weeks'::text, '1_month'::text, '3_months'::text, '6_months'::text, '1_year'::text]))) AND (((extension_months = 0) AND (extension_days = 0)) OR (eligible_duration_keys IS NULL) OR (NOT ('1_session'::text = ANY (eligible_duration_keys)))) AND ((eligible_membership_types IS NULL) OR ((cardinality(eligible_membership_types) > 0) AND (array_position(eligible_membership_types, NULL::text) IS NULL) AND (eligible_membership_types <@ ARRAY['single'::text, 'student'::text, 'couples'::text]))) AND ((eligible_application_kinds IS NULL) OR ((cardinality(eligible_application_kinds) > 0) AND (array_position(eligible_application_kinds, NULL::text) IS NULL) AND (eligible_application_kinds <@ ARRAY['new'::text, 'renewal'::text]))) AND ((eligible_gym_ids IS NULL) OR ((cardinality(eligible_gym_ids) > 0) AND (array_position(eligible_gym_ids, NULL::text) IS NULL)))));
alter table public.bgm_discount_codes add constraint bgm_discount_codes_fixed_prices_check check (
  fixed_prices_cents is null or (
    public.bgm_valid_fixed_voucher_prices(fixed_prices_cents)
    and percentage=0 and extension_months=0 and extension_days=0 and bonus_months=0 and bonus_days=0
    and coalesce(reimbursement_value_cents,0)=0
    and (eligible_duration_keys is null or fixed_prices_cents ?& eligible_duration_keys)
  )
);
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
    if v_discount.fixed_prices_cents is not null then
      raise exception 'Fixed-price vouchers require the current payment and signature workflow.';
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

CREATE OR REPLACE FUNCTION public.bgm_activate_membership_application(p_application_id uuid, p_payment_method text, p_payment_other_text text, p_payment_staff_name text, p_discount_code text, p_system_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_application public.bgm_membership_applications%rowtype;
  v_system_user record;
  v_payment_method text := lower(btrim(coalesce(p_payment_method, '')));
  v_payment_other_text text := nullif(btrim(coalesce(p_payment_other_text, '')), '');
  v_payment_staff_name text := nullif(btrim(coalesce(p_payment_staff_name, '')), '');
  v_discount_code text := upper(btrim(coalesce(p_discount_code, '')));
  v_discount public.bgm_discount_codes%rowtype;
  v_catalog_status text;
  v_catalog_amount integer;
  v_catalog_currency text;
  v_catalog_version_id uuid;
  v_discount_amount integer := 0;
  v_final_amount integer;
  v_today date := (now() at time zone 'Europe/Malta')::date;
begin
  if p_application_id is null then raise exception 'Membership application is required.'; end if;
  if p_system_user_id is null then raise exception 'Activating system user is required.'; end if;
  if v_payment_staff_name is null then raise exception 'Payment Staff Name is required.'; end if;
  if v_payment_method not in ('cash', 'card', 'other') then raise exception 'A valid payment method is required.'; end if;
  if v_payment_method = 'other' and v_payment_other_text is null then
    raise exception 'Other payment description is required.';
  end if;

  select id, gym_id, is_super_admin, active
  into v_system_user
  from public.bgm_system_users
  where id = p_system_user_id
    and active = true;

  if not found then raise exception 'Activating system user is not active.'; end if;

  select *
  into v_application
  from public.bgm_membership_applications
  where id = p_application_id
  for update;

  if not found then raise exception 'Membership application was not found.'; end if;

  if not v_system_user.is_super_admin
    and v_system_user.gym_id is distinct from v_application.enrollment_gym_id then
    raise exception 'This application belongs to another gym.';
  end if;

  if v_application.status = 'activated' then
    return public.bgm_activate_membership_application(
      p_application_id,
      v_payment_staff_name,
      p_system_user_id
    );
  end if;

  if v_application.status not in ('submitted', 'awaiting_payment') then
    raise exception 'Membership application is not awaiting activation.';
  end if;

  if v_application.price_catalog_version_id is null then
    select c.id, c.status, e.amount_cents, e.currency
    into v_catalog_version_id, v_catalog_status, v_catalog_amount, v_catalog_currency
    from public.bgm_membership_price_catalog_versions c
    join public.bgm_membership_price_entries e
      on e.catalog_version_id = c.id
     and e.membership_type = v_application.membership_type
     and e.duration_key = v_application.duration_key
    where c.status = 'published'
    order by c.version_no desc
    limit 1;

    if v_catalog_version_id is null or v_catalog_amount is null then
      raise exception 'Published Super Admin membership rate was not found.';
    end if;

    update public.bgm_membership_applications
    set base_price_cents = v_catalog_amount,
        price_catalog_version_id = v_catalog_version_id,
        currency = coalesce(v_catalog_currency, 'EUR'),
        discount_code_id = null,
        discount_code_snapshot = null,
        discount_percentage_snapshot = null,
        discount_amount_cents = 0,
        final_amount_cents = v_catalog_amount,
        updated_at = now()
    where id = p_application_id;

    select * into v_application
    from public.bgm_membership_applications
    where id = p_application_id
    for update;
  else
    select c.status, e.amount_cents, e.currency
    into v_catalog_status, v_catalog_amount, v_catalog_currency
    from public.bgm_membership_price_catalog_versions c
    join public.bgm_membership_price_entries e
      on e.catalog_version_id = c.id
    where c.id = v_application.price_catalog_version_id
      and e.membership_type = v_application.membership_type
      and e.duration_key = v_application.duration_key;

    if v_catalog_amount is null
      or v_catalog_status not in ('published', 'retired')
      or v_application.base_price_cents is distinct from v_catalog_amount
      or v_application.currency is distinct from v_catalog_currency then
      raise exception 'Application Super Admin price snapshot is invalid.';
    end if;
  end if;

  if v_discount_code = '' then
    v_discount_amount := 0;
    v_final_amount := v_application.base_price_cents;

    update public.bgm_membership_applications
    set discount_code_id = null,
        discount_code_snapshot = null,
        discount_percentage_snapshot = null,
        discount_amount_cents = 0,
        final_amount_cents = v_final_amount
    where id = p_application_id;
  else
    select *
    into v_discount
    from public.bgm_discount_codes
    where upper(btrim(code)) = v_discount_code
    for update;

    if not found
      or not v_discount.active
      or (v_discount.valid_from is not null and v_today < v_discount.valid_from)
      or (v_discount.valid_until is not null and v_today > v_discount.valid_until)
      or (v_discount.max_uses is not null and v_discount.successful_uses >= v_discount.max_uses) then
      raise exception 'Discount code is unavailable.';
    end if;

    if v_discount.fixed_prices_cents is not null then
      raise exception 'Fixed-price vouchers require the current payment and signature workflow.';
    end if;
    v_discount_amount := round(v_application.base_price_cents * v_discount.percentage / 100.0)::integer;
    v_final_amount := greatest(v_application.base_price_cents - v_discount_amount, 0);

    update public.bgm_membership_applications
    set discount_code_id = v_discount.id,
        discount_code_snapshot = v_discount.code,
        discount_percentage_snapshot = v_discount.percentage,
        discount_amount_cents = v_discount_amount,
        final_amount_cents = v_final_amount
    where id = p_application_id;
  end if;

  update public.bgm_membership_applications
  set payment_method = v_payment_method,
      payment_other_text = case when v_payment_method = 'other' then v_payment_other_text else null end,
      payment_staff_name = v_payment_staff_name,
      payment_system_user_id = p_system_user_id,
      updated_at = now()
  where id = p_application_id;

  -- The existing 3-argument activation function performs all verification,
  -- member/card writes, discount-use consumption and activation audit in this same transaction.
  return public.bgm_activate_membership_application(
    p_application_id,
    v_payment_staff_name,
    p_system_user_id
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.bgm_record_membership_payment(p_application_id uuid, p_payment_method text, p_payment_other_text text, p_payment_staff_name text, p_discount_code text, p_system_user_id uuid, p_expected_application_updated_at timestamp with time zone, p_expected_final_amount_cents integer, p_voucher_quote jsonb, p_expected_participant_revisions jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
    if v.fixed_prices_cents is not null then
      final_cents:=(v.fixed_prices_cents->>a.duration_key)::integer;
      if final_cents is null or final_cents<=0 or final_cents>a.base_price_cents then
        raise exception 'Fixed voucher price is unavailable or above the membership base price.';
      end if;
      discount_cents:=a.base_price_cents-final_cents;
    else
      discount_cents:=round(a.base_price_cents*v.percentage/100.0)::integer;
      final_cents:=greatest(a.base_price_cents-discount_cents,0);
    end if;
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
$function$;

CREATE OR REPLACE FUNCTION public.bgm_voucher_approval_terms(p_voucher bgm_discount_codes)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select pg_catalog.jsonb_build_object(
    'code',p_voucher.code,
    'percentage',p_voucher.percentage,
    'active',p_voucher.active,
    'validFrom',p_voucher.valid_from,
    'validUntil',p_voucher.valid_until,
    'maxUses',p_voucher.max_uses,
    'reimbursementCents',p_voucher.reimbursement_value_cents,
    'requiresVerification',p_voucher.requires_verification
  ) || case when public.bgm_voucher_has_advanced_terms(p_voucher) or public.bgm_voucher_effective_extension(p_voucher,(now() at time zone 'Europe/Malta')::date)>0 or public.bgm_voucher_effective_days(p_voucher,(now() at time zone 'Europe/Malta')::date)>0 then pg_catalog.jsonb_build_object(
    'extensionMonths',public.bgm_voucher_effective_extension(p_voucher,(now() at time zone 'Europe/Malta')::date),
    'eligibleDurationKeys',p_voucher.eligible_duration_keys,
    'eligibleMembershipTypes',p_voucher.eligible_membership_types,
    'eligibleApplicationKinds',p_voucher.eligible_application_kinds,
    'eligibleGymIds',p_voucher.eligible_gym_ids
  ) else '{}'::jsonb end || case when public.bgm_voucher_effective_days(p_voucher,(now() at time zone 'Europe/Malta')::date)>0 then jsonb_build_object('extensionDays',public.bgm_voucher_effective_days(p_voucher,(now() at time zone 'Europe/Malta')::date)) else '{}'::jsonb end || case when p_voucher.fixed_prices_cents is not null then jsonb_build_object('fixedPricesCents',p_voucher.fixed_prices_cents) else '{}'::jsonb end;
$function$;

CREATE OR REPLACE FUNCTION public.bgm_voucher_has_advanced_terms(p_voucher bgm_discount_codes)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE STRICT
 SET search_path TO ''
AS $function$
  select p_voucher.fixed_prices_cents is not null or p_voucher.extension_months>0 or p_voucher.extension_days>0 or p_voucher.eligible_duration_keys is not null
    or p_voucher.eligible_membership_types is not null or p_voucher.eligible_application_kinds is not null
    or p_voucher.eligible_gym_ids is not null;
$function$;

CREATE OR REPLACE FUNCTION public.bgm_voucher_is_eligible(p_voucher bgm_discount_codes, p_application bgm_membership_applications)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE STRICT
 SET search_path TO ''
AS $function$
  select ((p_voucher.extension_months=0 and p_voucher.extension_days=0) or p_application.duration_key<>'1_session')
    and (p_voucher.fixed_prices_cents is null or p_voucher.fixed_prices_cents ? p_application.duration_key)
    and (p_voucher.eligible_duration_keys is null or p_application.duration_key=any(p_voucher.eligible_duration_keys))
    and (p_voucher.eligible_membership_types is null or p_application.membership_type=any(p_voucher.eligible_membership_types))
    and (p_voucher.eligible_application_kinds is null or p_application.application_kind=any(p_voucher.eligible_application_kinds))
    and (p_voucher.eligible_gym_ids is null or p_application.enrollment_gym_id=any(p_voucher.eligible_gym_ids));
$function$;

-- Preserve existing voucher rows and privileges on replaced functions.
do $verify$
begin
 if exists(select 1 from public.bgm_discount_codes where fixed_prices_cents is not null) then raise exception 'Unexpected fixed price data'; end if;
 if not public.bgm_valid_fixed_voucher_prices('{"1_week":2700,"1_month":5900,"3_months":14800,"6_months":23800,"1_year":36500}'::jsonb)
 or public.bgm_valid_fixed_voucher_prices('{"1_session":900}'::jsonb)
 or public.bgm_valid_fixed_voucher_prices('{"1_month":59.50}'::jsonb)
 or public.bgm_valid_fixed_voucher_prices('{"1_month":0}'::jsonb)
 then raise exception 'Fixed-price validation smoke check failed'; end if;
 raise notice 'Fixed-price schema installed; no vouchers activated by this script';
end
$verify$;
-- Create the voucher in TEST ONLY, not in production.
insert into public.bgm_discount_codes(
  code,percentage,fixed_prices_cents,active,requires_verification,
  eligible_duration_keys,eligible_membership_types,eligible_application_kinds,eligible_gym_ids,
  reimbursement_value_cents,extension_months,extension_days,bonus_months,bonus_days
) values (
  'SPRACHCAFE',0,'{"1_week":2700,"1_month":5900,"3_months":14800,"6_months":23800,"1_year":36500}'::jsonb,true,false,
  array['1_week','1_month','3_months','6_months','1_year'],
  array['single','student'],array['new','renewal'],null,
  null,0,0,0,0
);
do $test_verify$
declare
  v public.bgm_discount_codes%rowtype;
  a public.bgm_membership_applications%rowtype;
  p record;
  n integer:=0;
begin
  select * into strict v from public.bgm_discount_codes where code='SPRACHCAFE';
  for p in select e.membership_type,e.duration_key,e.amount_cents,c.access_scope,c.gym_id
    from public.bgm_membership_price_catalog_versions c
    join public.bgm_membership_price_entries e on c.id=e.catalog_version_id
    where c.status='published' and e.is_active and e.membership_type in ('single','student')
      and e.duration_key=any(v.eligible_duration_keys)
  loop
    a.membership_type:=p.membership_type;
    a.duration_key:=p.duration_key;
    a.enrollment_gym_id:=coalesce(p.gym_id,'bgm-kirkop');
    a.access_scope:=p.access_scope;
    a.base_price_cents:=p.amount_cents;
    a.application_kind:='new';
    if not public.bgm_voucher_is_eligible(v,a) then raise exception 'New membership eligibility failed'; end if;
    a.application_kind:='renewal';
    if not public.bgm_voucher_is_eligible(v,a) then raise exception 'Renewal eligibility failed'; end if;
    if (v.fixed_prices_cents->>p.duration_key)::integer>p.amount_cents then raise exception 'Price exceeds catalogue'; end if;
    if public.bgm_membership_voucher_quote(v,a)->'voucherTerms'->'fixedPricesCents' is distinct from v.fixed_prices_cents then raise exception 'Fixed prices absent from voucher quote'; end if;
    n:=n+1;
  end loop;
  if n<>20 then raise exception 'Expected 20 published single/student scope combinations, found %',n; end if;
  a.membership_type:='couples'; a.duration_key:='6_months';
  if public.bgm_voucher_is_eligible(v,a) then raise exception 'Couples must be excluded'; end if;
  a.membership_type:='student'; a.duration_key:='1_session';
  if public.bgm_voucher_is_eligible(v,a) then raise exception 'Single sessions must be excluded'; end if;
  a.duration_key:='2_weeks';
  if public.bgm_voucher_is_eligible(v,a) then raise exception 'Two weeks must be excluded'; end if;
  raise notice 'SPRACHCAFE TEST configuration verified for 20 catalogue combinations, new and renewal; committing';
end
$test_verify$;
commit;
