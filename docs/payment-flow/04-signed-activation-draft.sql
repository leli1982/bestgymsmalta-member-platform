-- DRAFT ONLY. Do not execute separately. The existing three-argument
-- activation body is retained except for explicit paid-path branches.
-- Source TEST definition checksum: 66f06d0472d3b84c04bb72732d66960d. Compare against LIVE
-- before final migration. Existing offline and legacy paths still use the
-- unchanged calculation branch. Receipt, guards and record-payment drafts
-- must be included in the final reviewed transaction.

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

CREATE OR REPLACE FUNCTION public.bgm_guard_membership_voucher_approval()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_voucher public.bgm_discount_codes%rowtype;
begin
  if new.status='activated' and old.status is distinct from 'activated'
     and new.discount_code_id is not null
     and not (old.status='paid_pending_signature' and exists (
       select 1 from public.bgm_membership_payment_receipts r where r.application_id=new.id
         and r.voucher_id=new.discount_code_id and r.signed_at is not null and r.activated_at is not null
     )) then
    select * into v_voucher from public.bgm_discount_codes where id=new.discount_code_id;
    if found and v_voucher.requires_verification
       and not exists (
         select 1 from public.bgm_voucher_approval_requests r
         where r.application_id=new.id and r.voucher_id=v_voucher.id
           and r.status='approved'
           and r.voucher_terms=public.bgm_voucher_approval_terms(v_voucher)
       ) then
      raise exception 'Voucher requires Super Admin approval before activation.';
    end if;
  end if;

  if new.status in ('activated','cancelled')
     and old.status is distinct from new.status then
    update public.bgm_voucher_approval_requests
       set status='cancelled',updated_at=now()
     where application_id=new.id and status='pending';
  end if;
  return new;
end;
$function$;

-- Record confirmation of the exact paid copy, not the prepayment print audit.
create function public.bgm_confirm_paid_membership_print(p_application_id uuid,p_receipt_id uuid,p_system_user_id uuid)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare a public.bgm_membership_applications%rowtype; r public.bgm_membership_payment_receipts%rowtype; u record;
begin
  select id,gym_id,is_super_admin into u from public.bgm_system_users where id=p_system_user_id and active=true;
  if not found then raise exception 'Staff account is not active.'; end if;
  select * into a from public.bgm_membership_applications where id=p_application_id for update;
  if not found then raise exception 'Membership application was not found.'; end if;
  if not u.is_super_admin and u.gym_id is distinct from a.enrollment_gym_id then raise exception 'This application belongs to another gym.'; end if;
  select * into r from public.bgm_membership_payment_receipts where application_id=a.id and id=p_receipt_id for update;
  if not found then raise exception 'Paid receipt is required.'; end if;
  if r.printed_at is not null then return jsonb_build_object('receiptId',r.id,'confirmedAt',r.printed_at,'idempotent',true); end if;
  if a.status<>'paid_pending_signature' then raise exception 'Application is not awaiting paid print confirmation.'; end if;
  update public.bgm_membership_payment_receipts set printed_at=clock_timestamp(),printed_by_system_user_id=p_system_user_id where id=r.id returning * into r;
  insert into public.bgm_audit_log(system_user_id,context_gym_id,action_key,entity_type,entity_id,after_data)
    values(p_system_user_id,a.enrollment_gym_id,'membership.payment.print_confirmed','membership_application',a.id::text,
    jsonb_build_object('receiptId',r.id,'confirmedAt',r.printed_at));
  return jsonb_build_object('receiptId',r.id,'confirmedAt',r.printed_at,'idempotent',false);
end;
$$;
revoke all on function public.bgm_confirm_paid_membership_print(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.bgm_confirm_paid_membership_print(uuid,uuid,uuid) to service_role;

-- Signature confirmation and activation must commit or roll back together.
create function public.bgm_activate_paid_membership(
  p_application_id uuid,p_receipt_id uuid,p_activation_staff_name text,p_system_user_id uuid,
  p_signed_form_confirmed boolean,p_guardian_signed_participant_ids uuid[]
) returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  a public.bgm_membership_applications%rowtype;
  r public.bgm_membership_payment_receipts%rowtype;
  u record;
  part public.bgm_membership_application_members%rowtype;
  v_required_guardians uuid[];
  v_confirmed_guardians uuid[];
  staff text:=nullif(btrim(coalesce(p_activation_staff_name,'')),'');
  result jsonb;
begin
  if staff is null or length(staff)>120 or p_signed_form_confirmed is not true then
    raise exception 'Confirm that the paid membership form has been signed by all required parties.';
  end if;
  select id,gym_id,is_super_admin into u from public.bgm_system_users where id=p_system_user_id and active=true;
  if not found then raise exception 'Staff account is not active.'; end if;
  select * into a from public.bgm_membership_applications where id=p_application_id for update;
  if not found then raise exception 'Membership application was not found.'; end if;
  if not u.is_super_admin and u.gym_id is distinct from a.enrollment_gym_id then raise exception 'This application belongs to another gym.'; end if;
  select * into r from public.bgm_membership_payment_receipts where application_id=a.id and id=p_receipt_id for update;
  if not found then raise exception 'Paid receipt is required.'; end if;
  if a.status='activated' and r.activated_at is not null then
    return public.bgm_activate_membership_application(a.id,staff,p_system_user_id);
  end if;
  if a.status<>'paid_pending_signature' or r.printed_at is null or r.signed_at is not null or r.activated_at is not null then
    raise exception 'Paid copy must be printed and confirmed before signing and activation.';
  end if;
  -- The paid form's age/guardian requirement is frozen at collection, not
  -- weakened because the applicant has a birthday before final activation.
  select coalesce(array_agg(id order by id),'{}'::uuid[]) into v_required_guardians
    from public.bgm_membership_application_members where application_id=a.id
      and (under_18_at_submission or date_of_birth>(r.business_date-interval '18 years')::date);
  select coalesce(array_agg(distinct x order by x),'{}'::uuid[]) into v_confirmed_guardians
    from unnest(coalesce(p_guardian_signed_participant_ids,'{}'::uuid[])) x;
  if v_required_guardians is distinct from v_confirmed_guardians then raise exception 'Confirm every required guardian co-signature.'; end if;
  for part in select * from public.bgm_membership_application_members where application_id=a.id order by participant_order for update loop
    if part.id=any(v_required_guardians) and (
      part.guardian_present_verified_at is null or a.declaration_snapshot->'guardian' is null
      or nullif(btrim(coalesce(part.guardian_name,'')),'') is null
      or nullif(btrim(coalesce(part.guardian_id_number,'')),'') is null
      or nullif(btrim(coalesce(part.guardian_relationship,'')),'') is null
      or nullif(btrim(coalesce(part.guardian_phone,'')),'') is null
      or nullif(btrim(coalesce(part.guardian_address,'')),'') is null) then
      raise exception 'Complete guardian presence and consent details are required.';
    end if;
  end loop;
  update public.bgm_membership_payment_receipts set signed_at=clock_timestamp(),signed_by_system_user_id=p_system_user_id where id=r.id returning * into r;
  update public.bgm_membership_application_members set guardian_cosign_verified_at=r.signed_at,
    guardian_cosign_verified_by_system_user_id=p_system_user_id,updated_at=clock_timestamp()
    where application_id=a.id and id=any(v_required_guardians);
  insert into public.bgm_audit_log(system_user_id,context_gym_id,staff_name,action_key,entity_type,entity_id,after_data)
    values(p_system_user_id,a.enrollment_gym_id,staff,'membership.payment.signed_form_confirmed','membership_application',a.id::text,
    jsonb_build_object('receiptId',r.id,'signedAt',r.signed_at,'guardianParticipantIds',v_required_guardians));
  result:=public.bgm_activate_membership_application(a.id,staff,p_system_user_id);
  return result||jsonb_build_object('receiptId',r.id,'paymentReceivedAt',r.received_at);
end;
$$;
revoke all on function public.bgm_activate_paid_membership(uuid,uuid,text,uuid,boolean,uuid[]) from public,anon,authenticated;
grant execute on function public.bgm_activate_paid_membership(uuid,uuid,text,uuid,boolean,uuid[]) to service_role;
