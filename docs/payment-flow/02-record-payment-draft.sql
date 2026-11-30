-- DRAFT ONLY; not a runnable standalone migration.
-- Depends on 01 receipt schema and pending-state/freeze/capacity guards.
-- New online staff path only. Legacy/offline activation remains unchanged
-- until the complete migration, APIs and staff UI are tested together.

create function public.bgm_record_membership_payment(
  p_application_id uuid,
  p_payment_method text,
  p_payment_other_text text,
  p_payment_staff_name text,
  p_discount_code text,
  p_system_user_id uuid,
  p_expected_application_updated_at timestamptz,
  p_expected_final_amount_cents integer,
  p_voucher_quote jsonb,
  p_expected_participant_revisions jsonb
) returns jsonb language plpgsql security invoker set search_path = '' as $$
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
    discount_cents:=round(a.base_price_cents*v.percentage/100.0)::integer;
    final_cents:=greatest(a.base_price_cents-discount_cents,0);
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
$$;
revoke all on function public.bgm_record_membership_payment(uuid,text,text,text,text,uuid,timestamptz,integer,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.bgm_record_membership_payment(uuid,text,text,text,text,uuid,timestamptz,integer,jsonb,jsonb) to service_role;
