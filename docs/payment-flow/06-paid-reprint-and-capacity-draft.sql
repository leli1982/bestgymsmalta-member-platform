-- DRAFT ONLY. Extend existing print reservation RPC with a read-only paid path.
CREATE OR REPLACE FUNCTION public.bgm_reserve_membership_application_numbers(p_application_id uuid, p_system_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user record;
  v_app record;
  v_participant record;
  v_number text;
  v_new_count integer := 0;
  v_total_count integer := 0;
begin
  if p_application_id is null or p_system_user_id is null then
    raise exception 'A membership application and an authorised staff user are required.';
  end if;
  select id, gym_id, is_super_admin
    into v_user
    from public.bgm_system_users
   where id=p_system_user_id and active=true;
  if not found then raise exception 'Staff account is not active.'; end if;

  -- The application lock serialises print preparations with activation and
  -- prevents two print tabs from reserving different numbers.
  select id, application_kind, application_source, enrollment_gym_id,
         status, reviewed_by_system_user_id
    into v_app
    from public.bgm_membership_applications
   where id=p_application_id
     for update;
  if not found then raise exception 'Membership application was not found.'; end if;
  if not v_user.is_super_admin and v_user.gym_id is distinct from v_app.enrollment_gym_id then
    raise exception 'This application belongs to another gym.';
  end if;

  -- Payment already reserved every new participant's number. Paid print is
  -- read-only, including manual reprints after returning to the staff queue.
  if v_app.status='paid_pending_signature' then
    if not exists(select 1 from public.bgm_membership_payment_receipts where application_id=p_application_id)
      or exists(select 1 from public.bgm_membership_application_members where application_id=p_application_id and existing_member_id is null and reserved_member_number is null) then
      raise exception 'Paid application receipt or member number is missing.';
    end if;
    return jsonb_build_object('newReservations',0,'alreadyFinal',false,'paid',true);
  end if;

  -- Activated forms already have permanent numbers in bgm_members; renewals
  -- reuse the existing identity. Neither should consume another number.
  if v_app.status = 'activated' or v_app.application_kind <> 'new' then
    return jsonb_build_object('newReservations',0,'alreadyFinal',v_app.status='activated');
  end if;
  if v_app.status not in ('submitted','awaiting_payment') then
    raise exception 'Only pending applications can reserve a member number.';
  end if;
  if v_app.application_source='tablet' and v_app.reviewed_by_system_user_id is null then
    raise exception 'Review the online application before reserving member numbers.';
  end if;

  for v_participant in
    select id, participant_order, existing_member_id, reserved_member_number
      from public.bgm_membership_application_members
     where application_id=p_application_id
     order by participant_order
       for update
  loop
    v_total_count := v_total_count+1;
    -- Couples reserve once per newly enrolled person, not once per form.
    -- If an application links an existing member, their real number is used.
    if v_participant.existing_member_id is null and
       v_participant.reserved_member_number is null then
      v_number := public.bgm_next_member_number();
      update public.bgm_membership_application_members
         set reserved_member_number=v_number, updated_at=now()
       where id=v_participant.id and reserved_member_number is null;
      if not found then raise exception 'BGM number reservation could not be saved.'; end if;
      v_new_count := v_new_count+1;
      insert into public.bgm_audit_log(
        system_user_id, context_gym_id, action_key, entity_type, entity_id,
        after_data)
      values(p_system_user_id,v_app.enrollment_gym_id,
        'membership.application.member_number_reserved','membership_application',
        p_application_id::text,
        jsonb_build_object('participantId',v_participant.id,
          'participantOrder',v_participant.participant_order,
          'reservedMemberNumber',v_number));
    end if;
  end loop;
  if v_total_count=0 then raise exception 'Membership application has no participants.'; end if;

  return jsonb_build_object('newReservations',v_new_count,'alreadyFinal',false);
end;
$function$;


-- Only aggregate counts, never member or payment details, are used by the voucher picker.
create or replace view public.bgm_pending_voucher_reservations with (security_invoker = true) as
select voucher_id, count(*)::integer as reserved_uses
from public.bgm_membership_payment_receipts
where voucher_id is not null and activated_at is null
group by voucher_id;
revoke all on public.bgm_pending_voucher_reservations from public, anon, authenticated;
grant select on public.bgm_pending_voucher_reservations to service_role;
