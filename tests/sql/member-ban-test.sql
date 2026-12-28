-- Synthetic fixture only. Run in TEST and roll back the enclosing transaction.
do $test$
declare
  admin_id uuid:=gen_random_uuid(); staff_id uuid:=gen_random_uuid(); other_staff uuid:=gen_random_uuid();
  m uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); part uuid:=gen_random_uuid();
  rev timestamptz; ban uuid; result jsonb; exact_app uuid:=gen_random_uuid(); exact_part uuid:=gen_random_uuid(); reject_app uuid:=gen_random_uuid(); reject_part uuid:=gen_random_uuid();
  pay_app uuid:=gen_random_uuid(); second_member uuid:=gen_random_uuid(); second_ban uuid; pay_part uuid:=gen_random_uuid(); catalog uuid; cents integer; payment_rev timestamptz; participant_rev timestamptz; receipt_id uuid; barcode text:='BAN-FIXTURE-'||gen_random_uuid();
  blocked boolean; stale_revision text; gym_one text:='ban-test-'||gen_random_uuid(); gym_two text:='ban-test-'||gen_random_uuid();
begin
  if public.bgm_ban_name_key('  McKay   Jane ') <> public.bgm_ban_name_key('JANE mckay') then
    raise exception 'name order/case normalization failed';
  end if;
  insert into public.bgm_system_users(id,username,password_hash,display_name,is_super_admin,active,role)
  values(admin_id,'ban-fixture-admin-'||admin_id,'invalid-test-only','Test Admin',true,true,'super_admin');
  insert into public.bgm_gyms(id,name,short_name) values(gym_one,'Synthetic test gym one','Test One'),(gym_two,'Synthetic test gym two','Test Two');
  insert into public.bgm_system_users(id,username,password_hash,display_name,is_super_admin,active,role,gym_id)
  values(staff_id,'ban-fixture-staff-'||staff_id,'invalid-test-only','Test Staff',false,true,'gym_staff',gym_one),
        (other_staff,'ban-fixture-other-'||other_staff,'invalid-test-only','Test Other',false,true,'gym_staff',gym_two);
  insert into public.bgm_members(id,username,member_number,first_name,last_name,full_name,date_of_birth,status,membership_expiry)
  values(m,'ban-fixture-member-'||m,'BGM9223372036854775019','Fictional','BanExample','BanExample Fictional','1980-03-04','active',current_date+90)
  returning updated_at into rev;
  -- A renewal selected before the account is banned must remain a hard match.
  insert into public.bgm_membership_applications(id,application_reference,membership_type,duration_key,enrollment_gym_id,staff_name,status,application_kind)
  values(exact_app,'BAN-EXACT-'||exact_app,'single','1_month',gym_one,'Test Staff','submitted','renewal');
  insert into public.bgm_membership_application_members(id,application_id,participant_order,first_name,last_name,date_of_birth,existing_member_id)
  values(exact_part,exact_app,1,'Fictional','BanExample','1980-03-04',m);
  blocked:=false;
  begin perform public.bgm_set_member_ban(staff_id,m,rev,'ban','synthetic reason'); exception when others then blocked:=true; end;
  if not blocked then raise exception 'staff imposed a ban'; end if;
  result:=public.bgm_set_member_ban(admin_id,m,rev,'ban','synthetic reason');
  ban:=(result->>'banId')::uuid;
  if not exists(select 1 from public.bgm_members where id=m and status='archived' and archived_at is not null) then raise exception 'ban did not archive member'; end if;
  if public.bgm_member_ban_lookup('bgm9223372036854775019')->>'reason' <> 'synthetic reason' then raise exception 'exact lookup failed'; end if;
  if public.bgm_get_pending_ban_matches(exact_app)->0->>'hardMatch' <> 'true' then raise exception 'preexisting exact renewal was not a hard match'; end if;
  blocked:=false;
  begin perform public.bgm_review_member_ban(staff_id,exact_app,exact_part,ban,'different_person',public.bgm_get_pending_ban_matches(exact_app)->0->>'revision'); exception when others then blocked:=sqlerrm like 'Exact banned account%'; end;
  if not blocked then raise exception 'exact match was overridable'; end if;
  if has_table_privilege('anon','public.bgm_member_bans','select') or has_table_privilege('authenticated','public.bgm_member_bans','select')
    or has_function_privilege('anon','public.bgm_member_ban_lookup(text)','execute')
    or has_function_privilege('authenticated','public.bgm_get_pending_ban_matches(uuid)','execute')
    then raise exception 'ban data exposed to public clients'; end if;
  blocked:=false;
  begin update public.bgm_members set archived_at=null,status='active' where id=m; exception when others then blocked:=true; end;
  if not blocked then raise exception 'ban restore guard failed'; end if;
  insert into public.bgm_membership_applications(id,application_reference,membership_type,duration_key,enrollment_gym_id,staff_name,status,application_kind)
  values(a,'BAN-FIXTURE-'||a,'single','1_month',gym_one,'Test Staff','submitted','new');
  insert into public.bgm_membership_application_members(id,application_id,participant_order,first_name,last_name,date_of_birth)
  values(part,a,1,'  BANEXAMPLE ','fictional','1980-03-04');
  if jsonb_array_length(public.bgm_get_pending_ban_matches(a)) <> 1 then raise exception 'suspected match missing'; end if;
  create temporary table ban_guard_fixture(id uuid, status text, payment_received_at timestamptz, activated_at timestamptz) on commit drop;
  create trigger fixture_payment_guard before update on ban_guard_fixture for each row execute function public.bgm_member_ban_payment_guard();
  insert into ban_guard_fixture(id,status) values(a,'submitted');
  blocked:=false;
  begin update ban_guard_fixture set status='paid_pending_signature' where id=a; exception when others then blocked:=sqlerrm like 'Member ban review required%'; end;
  if not blocked then raise exception 'unreviewed payment was allowed'; end if;
  blocked:=false;
  begin perform public.bgm_review_member_ban(other_staff,a,part,ban,'different_person',public.bgm_get_pending_ban_matches(a)->0->>'revision'); exception when others then blocked:=true; end;
  if not blocked then raise exception 'cross-gym review was allowed'; end if;
  stale_revision:=public.bgm_get_pending_ban_matches(a)->0->>'revision';
  perform public.bgm_review_member_ban(staff_id,a,part,ban,'different_person',public.bgm_get_pending_ban_matches(a)->0->>'revision');
  if jsonb_array_length(public.bgm_get_pending_ban_matches(a)) <> 0 then raise exception 'correctly reviewed match was not cleared'; end if;
  update public.bgm_membership_application_members set id_number='BAN-NEW-IDENTITY' where id=part;
  if jsonb_array_length(public.bgm_get_pending_ban_matches(a)) <> 1 then raise exception 'stale review did not invalidate'; end if;
  blocked:=false;
  begin perform public.bgm_review_member_ban(staff_id,a,part,ban,'different_person',stale_revision); exception when others then blocked:=sqlerrm like 'Ban match changed%'; end;
  if not blocked then raise exception 'stale popup authorised a changed identity'; end if;
  perform public.bgm_review_member_ban(staff_id,a,part,ban,'different_person',public.bgm_get_pending_ban_matches(a)->0->>'revision');
  update ban_guard_fixture set status='paid_pending_signature' where id=a;
  update public.bgm_membership_application_members set date_of_birth='1980-03-05' where id=part;
  if jsonb_array_length(public.bgm_get_pending_ban_matches(a)) <> 0 then raise exception 'different DOB matched incorrectly'; end if;
  update public.bgm_membership_application_members set date_of_birth='1980-03-04' where id=part;
  -- Change identity again to require fresh review after recorded payment.
  update public.bgm_membership_application_members set id_number='BAN-THIRD-IDENTITY' where id=part;
  blocked:=false;
  begin update ban_guard_fixture set status='activated' where id=a; exception when others then blocked:=sqlerrm like 'Member ban review required%'; end;
  if not blocked then raise exception 'unreviewed activation was allowed'; end if;
  update public.bgm_membership_applications set application_source='offline_staff' where id=a;
  result:=public.bgm_review_member_ban(staff_id,a,part,ban,'same_person',public.bgm_get_pending_ban_matches(a)->0->>'revision');
  if result->>'paymentReviewRequired' <> 'true' or not exists(select 1 from public.bgm_membership_applications where id=a and status='submitted') then raise exception 'offline payment evidence was changed by rejection'; end if;
  insert into public.bgm_membership_applications(id,application_reference,membership_type,duration_key,enrollment_gym_id,staff_name,status,application_kind)
  values(reject_app,'BAN-REJECT-'||reject_app,'single','1_month',gym_one,'Test Staff','submitted','new');
  insert into public.bgm_membership_application_members(id,application_id,participant_order,first_name,last_name,date_of_birth)
  values(reject_part,reject_app,1,'Fictional','BanExample','1980-03-04');
  result:=public.bgm_review_member_ban(staff_id,reject_app,reject_part,ban,'same_person',public.bgm_get_pending_ban_matches(reject_app)->0->>'revision');
  if (result->>'declined')::boolean is not true or not exists(select 1 from public.bgm_membership_applications where id=reject_app and status='cancelled') then raise exception 'confirmed unpaid match was not declined'; end if;
  -- Exercise the real record-payment RPC, not only the isolated trigger.
  select c.id,e.amount_cents into catalog,cents
  from public.bgm_membership_price_catalog_versions c
  join public.bgm_membership_price_entries e on e.catalog_version_id=c.id
  where c.status in ('published','retired') and c.access_scope='network' and c.gym_id is null
    and e.membership_type='single' and e.duration_key='1_month' and e.currency='EUR'
  order by c.version_no desc limit 1;
  if catalog is null then raise exception 'TEST network single one-month price missing'; end if;
  insert into public.bgm_membership_applications(id,application_reference,membership_type,duration_key,enrollment_gym_id,staff_name,status,application_kind,start_date,expiry_date,price_catalog_version_id,base_price_cents,final_amount_cents,discount_amount_cents)
  values(pay_app,'BAN-PAY-'||pay_app,'single','1_month',gym_one,'Test Staff','submitted','new',current_date,current_date+30,catalog,cents,cents,0)
  returning updated_at into payment_rev;
  insert into public.bgm_membership_application_members(id,application_id,participant_order,first_name,last_name,date_of_birth,id_verified_at,id_verified_by_system_user_id,id_number,reserved_member_number)
  values(pay_part,pay_app,1,'Fictional','BanExample','1980-03-04',now(),staff_id,'FICTITIOUSBANID','BGM9223372036854775020');
  insert into public.bgm_member_card_credentials(barcode_value,application_member_id,status,created_by_system_user_id)
  values(barcode,pay_part,'reserved',staff_id);
  select updated_at into payment_rev from public.bgm_membership_applications where id=pay_app;
  select updated_at into participant_rev from public.bgm_membership_application_members where id=pay_part;
  blocked:=false;
  begin
    perform public.bgm_record_membership_payment(pay_app,'cash',null,'Test Staff',null,staff_id,payment_rev,cents,null,
      jsonb_build_array(jsonb_build_object('id',pay_part,'updatedAt',participant_rev,'reservedBarcode',barcode,'currentBarcode',null)));
  exception when others then
    if sqlerrm not like 'Member ban review required%' then raise; end if;
    blocked:=true;
  end;
  if not blocked or exists(select 1 from public.bgm_membership_payment_receipts where application_id=pay_app) then raise exception 'real unreviewed payment was allowed'; end if;
  perform public.bgm_review_member_ban(staff_id,pay_app,pay_part,ban,'different_person',public.bgm_get_pending_ban_matches(pay_app)->0->>'revision');
  result:=public.bgm_record_membership_payment(pay_app,'cash',null,'Test Staff',null,staff_id,payment_rev,cents,null,
    jsonb_build_array(jsonb_build_object('id',pay_part,'updatedAt',participant_rev,'reservedBarcode',barcode,'currentBarcode',null)));
  receipt_id:=(result->>'receiptId')::uuid;
  if receipt_id is null or not exists(select 1 from public.bgm_membership_payment_receipts where id=receipt_id and final_amount_cents=cents) then raise exception 'real payment after different-person review failed'; end if;
  -- A newly imposed ban after payment must halt the paid application.
  insert into public.bgm_members(id,username,member_number,first_name,last_name,full_name,date_of_birth,status,membership_expiry)
  values(second_member,'ban-fixture-member-'||second_member,'BGM9223372036854775021','Fictional','BanExample','Fictional BanExample','1980-03-04','active',current_date+90)
  returning updated_at into rev;
  result:=public.bgm_set_member_ban(admin_id,second_member,rev,'ban','synthetic second reason');
  second_ban:=(result->>'banId')::uuid;
  result:=public.bgm_review_member_ban(staff_id,pay_app,pay_part,second_ban,'same_person',public.bgm_get_pending_ban_matches(pay_app)->0->>'revision');
  if result->>'paymentReviewRequired'<>'true' or not exists(select 1 from public.bgm_membership_payment_receipts where id=receipt_id and final_amount_cents=cents) then raise exception 'paid decline altered receipt'; end if;
  -- Use the actual print confirmation RPC and synthetic signature evidence
  -- solely in this rollback fixture. The real activation RPC must reject.
  perform public.bgm_confirm_paid_membership_print(pay_app,receipt_id,staff_id);
  update public.bgm_membership_payment_receipts set signed_at=clock_timestamp(),signed_by_system_user_id=staff_id where id=receipt_id;
  blocked:=false;
  begin perform public.bgm_activate_membership_application(pay_app,'Test Staff',staff_id);
  exception when others then
    if sqlerrm not like 'Member ban review required%' then raise; end if;
    blocked:=true;
  end;
  if not blocked or exists(select 1 from public.bgm_memberships where application_id=pay_app)
    or exists(select 1 from public.bgm_membership_payment_receipts where id=receipt_id and activated_at is not null)
    then raise exception 'actual activation bypassed paid decline'; end if;
  select updated_at into rev from public.bgm_members where id=second_member;
  perform public.bgm_set_member_ban(admin_id,second_member,rev,'lift','synthetic second lift');
  -- Confirmed same-person decisions must survive later identity edits and ban lifting.
  update public.bgm_membership_application_members set date_of_birth='1980-03-05' where id=part;
  if jsonb_array_length(public.bgm_get_pending_ban_matches(a)) <> 1 then raise exception 'confirmed decline hold was bypassed by identity edit'; end if;
  select updated_at into rev from public.bgm_members where id=m;
  perform public.bgm_set_member_ban(admin_id,m,rev,'lift','synthetic lift');
  if not exists(select 1 from public.bgm_members where id=m and status='archived') then raise exception 'lift incorrectly restored account'; end if;
  if jsonb_array_length(public.bgm_get_pending_ban_matches(a)) <> 1 then raise exception 'confirmed decline hold was bypassed by ban lift'; end if;
end
$test$;
