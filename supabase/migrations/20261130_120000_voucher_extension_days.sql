-- Backward-compatible day extension; existing months and historical snapshots unchanged.
alter table public.bgm_discount_codes add column extension_days integer not null default 0,
  add column bonus_days integer not null default 0;
alter table public.bgm_discount_codes drop constraint bgm_discount_codes_promotion_check,
  add constraint bgm_discount_codes_promotion_check check (
    extension_months between 0 and 120 and extension_days between 0 and 365
    and (percentage>0 or extension_months>0 or extension_days>0)
    and ((extension_months=0 and extension_days=0) or coalesce(reimbursement_value_cents,0)=0)
    and (eligible_duration_keys is null or (cardinality(eligible_duration_keys)>0 and array_position(eligible_duration_keys,null::text) is null and eligible_duration_keys <@ array['1_session','1_week','2_weeks','1_month','3_months','6_months','1_year']))
    and ((extension_months=0 and extension_days=0) or eligible_duration_keys is null or not ('1_session'=any(eligible_duration_keys)))
    and (eligible_membership_types is null or (cardinality(eligible_membership_types)>0 and array_position(eligible_membership_types,null::text) is null and eligible_membership_types <@ array['single','student','couples']))
    and (eligible_application_kinds is null or (cardinality(eligible_application_kinds)>0 and array_position(eligible_application_kinds,null::text) is null and eligible_application_kinds <@ array['new','renewal']))
    and (eligible_gym_ids is null or (cardinality(eligible_gym_ids)>0 and array_position(eligible_gym_ids,null::text) is null))
  );
alter table public.bgm_discount_codes drop constraint bgm_discount_codes_timed_bonus_check,
  add constraint bgm_discount_codes_timed_bonus_check check (
    bonus_months between 0 and 120 and bonus_days between 0 and 365
    and extension_months+bonus_months<=120 and extension_days+bonus_days<=365
    and ((bonus_months=0 and bonus_days=0 and bonus_valid_from is null and bonus_valid_until is null)
      or ((bonus_months>0 or bonus_days>0) and bonus_valid_from is not null and bonus_valid_until is not null and bonus_valid_from<=bonus_valid_until))
  );
alter table public.bgm_membership_applications add column voucher_extension_days_snapshot integer not null default 0,
  drop constraint bgm_app_voucher_extension_snapshot_check,
  add constraint bgm_app_voucher_extension_snapshot_check check (
    voucher_extension_months_snapshot between 0 and 120 and voucher_extension_days_snapshot between 0 and 365
    and (((voucher_extension_months_snapshot=0 and voucher_extension_days_snapshot=0) and voucher_base_expiry_date_snapshot is null)
      or ((voucher_extension_months_snapshot>0 or voucher_extension_days_snapshot>0) and voucher_base_expiry_date_snapshot is not null and voucher_terms_snapshot is not null)));
alter table public.bgm_memberships add column voucher_extension_days_snapshot integer not null default 0,
  drop constraint bgm_membership_voucher_extension_snapshot_check,
  add constraint bgm_membership_voucher_extension_snapshot_check check (
    voucher_extension_months_snapshot between 0 and 120 and voucher_extension_days_snapshot between 0 and 365
    and (((voucher_extension_months_snapshot=0 and voucher_extension_days_snapshot=0) and voucher_base_expiry_date_snapshot is null)
      or ((voucher_extension_months_snapshot>0 or voucher_extension_days_snapshot>0) and voucher_base_expiry_date_snapshot is not null and voucher_terms_snapshot is not null)));
create function public.bgm_voucher_effective_days(p_voucher public.bgm_discount_codes,p_today date)
returns integer language sql immutable strict set search_path='' as $$
 select p_voucher.extension_days + case when p_today between p_voucher.bonus_valid_from and p_voucher.bonus_valid_until then p_voucher.bonus_days else 0 end;
$$;
revoke all on function public.bgm_voucher_effective_days(public.bgm_discount_codes,date) from public,anon,authenticated;
grant execute on function public.bgm_voucher_effective_days(public.bgm_discount_codes,date) to service_role;
CREATE OR REPLACE FUNCTION public.bgm_voucher_has_advanced_terms(p_voucher bgm_discount_codes)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE STRICT
 SET search_path TO ''
AS $function$
  select p_voucher.extension_months>0 or p_voucher.extension_days>0 or p_voucher.eligible_duration_keys is not null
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
    and (p_voucher.eligible_duration_keys is null or p_application.duration_key=any(p_voucher.eligible_duration_keys))
    and (p_voucher.eligible_membership_types is null or p_application.membership_type=any(p_voucher.eligible_membership_types))
    and (p_voucher.eligible_application_kinds is null or p_application.application_kind=any(p_voucher.eligible_application_kinds))
    and (p_voucher.eligible_gym_ids is null or p_application.enrollment_gym_id=any(p_voucher.eligible_gym_ids));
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
  ) else '{}'::jsonb end || case when public.bgm_voucher_effective_days(p_voucher,(now() at time zone 'Europe/Malta')::date)>0 then jsonb_build_object('extensionDays',public.bgm_voucher_effective_days(p_voucher,(now() at time zone 'Europe/Malta')::date)) else '{}'::jsonb end;
$function$;
CREATE OR REPLACE FUNCTION public.bgm_activate_membership_with_voucher_quote(p_application_id uuid, p_payment_method text, p_payment_other_text text, p_payment_staff_name text, p_discount_code text, p_system_user_id uuid, p_voucher_quote jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_application public.bgm_membership_applications%rowtype;
  v_voucher public.bgm_discount_codes%rowtype;
  v_user record;
  v_today date := (now() at time zone 'Europe/Malta')::date;
begin
  select id,gym_id,is_super_admin into v_user from public.bgm_system_users
    where id=p_system_user_id and active=true;
  if not found then raise exception 'Activating system user is not active.'; end if;
  select * into v_application from public.bgm_membership_applications where id=p_application_id for update;
  if not found then raise exception 'Membership application was not found.'; end if;
  if not v_user.is_super_admin and v_user.gym_id is distinct from v_application.enrollment_gym_id then
    raise exception 'This application belongs to another gym.';
  end if;
  if v_application.status='activated' then
    return public.bgm_activate_membership_application(p_application_id,p_payment_method,p_payment_other_text,p_payment_staff_name,p_discount_code,p_system_user_id);
  end if;
  if v_application.status not in ('submitted','awaiting_payment') then
    raise exception 'Membership application is not awaiting activation.';
  end if;
  select * into v_voucher from public.bgm_discount_codes
    where upper(btrim(code))=upper(btrim(coalesce(p_discount_code,''))) for update;
  if not found or not v_voucher.active
     or (v_voucher.valid_from is not null and v_today<v_voucher.valid_from)
     or (v_voucher.valid_until is not null and v_today>v_voucher.valid_until)
     or (v_voucher.max_uses is not null and v_voucher.successful_uses>=v_voucher.max_uses) then
    raise exception 'Discount code is unavailable.';
  end if;
  if not public.bgm_voucher_is_eligible(v_voucher,v_application) then
    raise exception 'Discount code is not eligible for this membership.';
  end if;
  if p_voucher_quote is distinct from public.bgm_membership_voucher_quote(v_voucher,v_application) then
    raise exception 'Discount code terms or membership details changed. Apply the voucher again.';
  end if;
  if public.bgm_voucher_has_advanced_terms(v_voucher) or public.bgm_voucher_effective_extension(v_voucher,v_today)>0 or public.bgm_voucher_effective_days(v_voucher,v_today)>0 then
    update public.bgm_membership_applications set voucher_terms_snapshot=public.bgm_voucher_approval_terms(v_voucher)
      where id=p_application_id;
  end if;
  return public.bgm_activate_membership_application(p_application_id,p_payment_method,p_payment_other_text,p_payment_staff_name,p_discount_code,p_system_user_id);
end;
$function$;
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
begin
  if p_application_id is null then raise exception 'Membership application is required.'; end if;
  if nullif(btrim(coalesce(p_activation_staff_name,'')), '') is null then raise exception 'Activation Staff Name is required.'; end if;
  if p_system_user_id is null then raise exception 'Activating system user is required.'; end if;
  select id,gym_id,is_super_admin,active into v_system_user from public.bgm_system_users where id=p_system_user_id and active=true;
  if not found then raise exception 'Activating system user is not active.'; end if;
  select * into v_application from public.bgm_membership_applications where id=p_application_id for update;
  if not found then raise exception 'Membership application was not found.'; end if;

  if v_application.status='activated' then
    select ms.id into v_membership_id from public.bgm_memberships ms where ms.application_id=p_application_id order by ms.created_at desc limit 1;
    select coalesce(jsonb_agg(jsonb_build_object('memberId',m.id,'memberNumber',m.member_number,'cardBarcode',c.barcode_value,'role',mm.member_role) order by case mm.member_role when 'primary' then 1 else 2 end),'[]'::jsonb) into v_affected_members from public.bgm_membership_members mm join public.bgm_members m on m.id=mm.member_id left join public.bgm_member_card_credentials c on c.member_id=m.id and c.status='active' where mm.membership_id=v_membership_id;
    return jsonb_build_object('applicationId',p_application_id,'membershipId',v_membership_id,'applicationKind',v_application.application_kind,'members',v_affected_members,'idempotent',true,'expiryDate',v_application.expiry_date,'voucherExtensionMonths',v_application.voucher_extension_months_snapshot,'voucherExtensionDays',v_application.voucher_extension_days_snapshot);
  end if;

  if v_application.status not in ('submitted','awaiting_payment') then raise exception 'Membership application is not awaiting activation.'; end if;
  if not v_system_user.is_super_admin and v_system_user.gym_id is distinct from v_application.enrollment_gym_id then raise exception 'This application belongs to another gym.'; end if;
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

    if v_participant.existing_member_id is not null then
      select id,member_number,official_photo_path,status,membership_expiry into v_member_id,v_member_number,v_existing_photo_path,v_existing_status,v_existing_expiry from public.bgm_members where id=v_participant.existing_member_id for update;
      if not found then raise exception 'Existing renewal member was not found.'; end if;
      if lower(coalesce(v_existing_status,''))='active' and (v_existing_expiry is null or v_existing_expiry >= v_today) and v_participant.identity_match_state='expired_inactive' then raise exception 'Existing matched member is active and must be reviewed again.'; end if;
      if v_participant.renewal_card_action not in ('keep','replace') or nullif(btrim(coalesce(v_participant.renewal_scanned_barcode,'')), '') is null or v_participant.renewal_card_verified_at is null then raise exception 'Renewal membership card must be scanned and verified before activation.'; end if;
      select * into v_current_card from public.bgm_member_card_credentials where member_id=v_participant.existing_member_id and status='active' for update;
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
    end if;
  end loop;

  if v_application.discount_code_id is not null then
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
  if v_application.discount_code_id is not null and (v_effective_extension > 0 or v_effective_days > 0) and v_application.duration_key <> '1_session' then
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

  if v_application.discount_code_id is not null then update public.bgm_discount_codes set successful_uses=successful_uses+1,updated_at=now() where id=v_application.discount_code_id; end if;
  update public.bgm_membership_applications set discount_amount_cents=v_discount_amount,final_amount_cents=v_final_amount,status='activated',reviewed_by_system_user_id=p_system_user_id,payment_received_at=now(),activated_at=now(),updated_at=now() where id=v_application.id;
  insert into public.bgm_audit_log(system_user_id,context_gym_id,staff_name,action_key,entity_type,entity_id,member_id,before_data,after_data) values(p_system_user_id,v_application.enrollment_gym_id,btrim(p_activation_staff_name),'membership.activate','membership_application',v_application.id::text,v_primary_member_id,jsonb_build_object('status',v_application.status,'applicationKind',v_application.application_kind,'basePriceCents',v_application.base_price_cents),jsonb_build_object('status','activated','applicationKind',v_application.application_kind,'membershipId',v_membership_id,'basePriceCents',v_application.base_price_cents,'discountAmountCents',v_discount_amount,'finalAmountCents',v_final_amount,'paymentMethod',v_application.payment_method,'members',v_affected_members,'voucherExtensionMonths',v_application.voucher_extension_months_snapshot,'voucherExtensionDays',v_application.voucher_extension_days_snapshot,'voucherBaseExpiryDate',v_application.voucher_base_expiry_date_snapshot,'expiryDate',v_application.expiry_date,'voucherTerms',v_application.voucher_terms_snapshot));
  return jsonb_build_object('applicationId',v_application.id,'membershipId',v_membership_id,'applicationKind',v_application.application_kind,'members',v_affected_members,'idempotent',false,'expiryDate',v_application.expiry_date,'voucherExtensionMonths',v_application.voucher_extension_months_snapshot,'voucherExtensionDays',v_application.voucher_extension_days_snapshot);
end;
$function$;
