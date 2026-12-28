-- Member ban: private, audited operator decisions. No existing records are modified
-- by installing this migration. An administrator must explicitly ban a member.
create table public.bgm_member_bans (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.bgm_members(id) on delete restrict,
  member_number text not null,
  full_name text not null,
  name_key text not null,
  date_of_birth date,
  reason text not null check (length(btrim(reason)) between 1 and 500),
  banned_at timestamptz not null default clock_timestamp(),
  banned_by uuid not null references public.bgm_system_users(id) on delete restrict,
  lifted_at timestamptz,
  lifted_by uuid references public.bgm_system_users(id) on delete restrict,
  lift_reason text,
  check ((lifted_at is null and lifted_by is null and lift_reason is null) or
         (lifted_at is not null and lifted_by is not null and length(btrim(lift_reason)) between 1 and 500))
);
create unique index bgm_member_bans_one_active on public.bgm_member_bans(member_id) where lifted_at is null;
create index bgm_member_bans_identity on public.bgm_member_bans(date_of_birth,name_key) where lifted_at is null;
create index bgm_member_bans_number on public.bgm_member_bans(upper(member_number)) where lifted_at is null;

create table public.bgm_member_ban_reviews (
  id uuid primary key default gen_random_uuid(),
  ban_id uuid not null references public.bgm_member_bans(id) on delete restrict,
  application_id uuid not null references public.bgm_membership_applications(id) on delete restrict,
  participant_id uuid not null references public.bgm_membership_application_members(id) on delete restrict,
  identity_revision text not null,
  decision text not null check (decision in ('different_person','same_person')),
  decided_by uuid not null references public.bgm_system_users(id) on delete restrict,
  gym_id text not null references public.bgm_gyms(id) on delete restrict,
  decided_at timestamptz not null default clock_timestamp(),
  unique(ban_id,participant_id,identity_revision)
);
alter table public.bgm_member_bans enable row level security;
alter table public.bgm_member_ban_reviews enable row level security;
revoke all on public.bgm_member_bans,public.bgm_member_ban_reviews from public,anon,authenticated,service_role;
grant select on public.bgm_member_bans,public.bgm_member_ban_reviews to service_role;

-- Complete token multiset, not fuzzy/prefix matching. Spaces, case and order
-- differences (including legacy surname-first names) do not change a match.
create or replace function public.bgm_ban_name_key(p_name text)
returns text language sql immutable set search_path='' as $$
  select coalesce(string_agg(token,' ' order by token collate "C"),'')
  from regexp_split_to_table(lower(btrim(coalesce(p_name,''))), '[[:space:]]+') as token
  where token <> ''
$$;

create or replace function public.bgm_set_member_ban(
  p_system_user_id uuid, p_member_id uuid, p_expected_updated_at timestamptz,
  p_action text, p_reason text
) returns jsonb language plpgsql security definer set search_path='' as $$
declare m public.bgm_members%rowtype; b public.bgm_member_bans%rowtype;
        v_reason text := btrim(coalesce(p_reason,''));
        v_name text;
begin
  if not exists(select 1 from public.bgm_system_users where id=p_system_user_id and active and is_super_admin) then
    raise exception 'Super Admin access required.';
  end if;
  if p_action not in ('ban','lift') or p_action is null or length(v_reason) not between 1 and 500 then
    raise exception 'A valid action and reason are required.';
  end if;
  select * into m from public.bgm_members where id=p_member_id for update;
  if not found then raise exception 'Member not found.'; end if;
  perform pg_advisory_xact_lock(28401,781);
  if m.updated_at is distinct from p_expected_updated_at then raise exception 'Member record changed. Reload before continuing.'; end if;
  select * into b from public.bgm_member_bans where member_id=m.id and lifted_at is null for update;
  if p_action='ban' then
    if b.id is not null then raise exception 'Member is already banned.'; end if;
    v_name:=case when nullif(btrim(m.first_name),'') is not null and nullif(btrim(m.last_name),'') is not null then btrim(concat_ws(' ',m.first_name,m.last_name)) else coalesce(nullif(btrim(m.full_name),''),btrim(concat_ws(' ',m.first_name,m.last_name)),'Member name unavailable') end;
    -- Reuse the canonical archive path, including intentionally protecting an
    -- active Couples contract from implicit partner cancellation.
    if m.status<>'archived' or m.archived_at is null then
      perform public.bgm_super_admin_member_archive_restore(p_system_user_id,m.id,m.updated_at,'archive','Member banned by Super Admin');
    end if;
    insert into public.bgm_member_bans(member_id,member_number,full_name,name_key,date_of_birth,reason,banned_by)
    values(m.id,m.member_number,v_name,public.bgm_ban_name_key(v_name),m.date_of_birth,v_reason,p_system_user_id)
    returning * into b;
  else
    if b.id is null then raise exception 'Member has no active ban.'; end if;
    update public.bgm_member_bans set lifted_at=clock_timestamp(),lifted_by=p_system_user_id,lift_reason=v_reason
    where id=b.id returning * into b;
    -- The record remains archived. Restoration is a separate, deliberate action.
    update public.bgm_members set updated_at=clock_timestamp() where id=m.id;
  end if;
  insert into public.bgm_audit_log(system_user_id,context_gym_id,action_key,entity_type,entity_id,member_id,after_data)
  values(p_system_user_id,m.enrollment_gym_id,case when p_action='ban' then 'member.ban.imposed' else 'member.ban.lifted' end,
    'member_ban',b.id::text,m.id,jsonb_build_object('memberNumber',m.member_number,'action',p_action,'reason',v_reason));
  return jsonb_build_object('banId',b.id,'active',b.lifted_at is null);
end $$;

create or replace function public.bgm_member_ban_lookup(p_number text)
returns jsonb language sql stable security definer set search_path='' as $$
  select jsonb_build_object('banId',b.id,'memberId',m.id,'memberNumber',m.member_number,
    'fullName',b.full_name,'dateOfBirth',b.date_of_birth,'reason',b.reason,
    'hasPhoto',m.official_photo_path is not null,'hardMatch',true)
  from public.bgm_member_bans b join public.bgm_members m on m.id=b.member_id
  where b.lifted_at is null and upper(m.member_number)=upper(btrim(coalesce(p_number,'')))
  limit 1
$$;

-- The normalized revision binds a different-person decision to the exact
-- application participant and all identity inputs; changing them requires
-- a fresh decision. An existing or positively matched banned UUID is never
-- overridable. Compare both entered and authoritative selected-member identity.
create or replace function public.bgm_member_ban_candidates(p_application_id uuid)
returns table (ban_id uuid, participant_id uuid, participant_order smallint,
  member_id uuid, member_number text, full_name text,date_of_birth date,
  reason text,has_photo boolean,hard_match boolean,identity_revision text)
language sql stable security definer set search_path='' as $$
  select b.id,p.id,p.participant_order,m.id,m.member_number,b.full_name,b.date_of_birth,
    b.reason,m.official_photo_path is not null,
    (coalesce(p.existing_member_id=b.member_id,false) or coalesce(p.matched_member_id=b.member_id,false)),
    jsonb_build_array(public.bgm_ban_name_key(concat_ws(' ',p.first_name,p.last_name)),p.date_of_birth,
      upper(regexp_replace(coalesce(p.id_number,''),'[^[:alnum:]]','','g')),
      p.existing_member_id,p.matched_member_id)::text
  from public.bgm_membership_application_members p
  left join public.bgm_members chosen on chosen.id=p.existing_member_id
  join public.bgm_member_bans b on b.lifted_at is null and (
    p.existing_member_id=b.member_id or p.matched_member_id=b.member_id or
    (b.date_of_birth is not null and b.name_key <> '' and (
      (p.date_of_birth=b.date_of_birth and public.bgm_ban_name_key(concat_ws(' ',p.first_name,p.last_name))=b.name_key) or
      (chosen.date_of_birth=b.date_of_birth and
        public.bgm_ban_name_key(case when nullif(btrim(chosen.first_name),'') is not null and nullif(btrim(chosen.last_name),'') is not null then concat_ws(' ',chosen.first_name,chosen.last_name) else coalesce(nullif(btrim(chosen.full_name),''),concat_ws(' ',chosen.first_name,chosen.last_name)) end)=b.name_key)
    )))
  join public.bgm_members m on m.id=b.member_id
  where p.application_id=p_application_id
$$;

create or replace function public.bgm_get_pending_ban_matches(p_application_id uuid)
returns jsonb language sql stable security definer set search_path='' as $$
  -- A confirmed decline is an application-level hold, even if the participant
  -- is subsequently edited or the ban is lifted. Management must resolve paid
  -- applications through the existing cancellation/payment correction process.
  with holds as (
    select r.ban_id,r.participant_id,p.participant_order,m.id member_id,
      m.member_number,b.full_name,b.date_of_birth,b.reason,
      m.official_photo_path is not null has_photo,
      (coalesce(p.existing_member_id=b.member_id,false) or coalesce(p.matched_member_id=b.member_id,false)) hard_match,
      true declined,b.lifted_at is null ban_active,null::text revision
    from public.bgm_member_ban_reviews r
    join public.bgm_member_bans b on b.id=r.ban_id
    join public.bgm_members m on m.id=b.member_id
    join public.bgm_membership_application_members p on p.id=r.participant_id
    where r.application_id=p_application_id and r.decision='same_person'
  ), pending as (
    select c.ban_id,c.participant_id,c.participant_order,c.member_id,c.member_number,
      c.full_name,c.date_of_birth,c.reason,c.has_photo,c.hard_match,
      false declined,true ban_active,md5(c.identity_revision) revision
    from public.bgm_member_ban_candidates(p_application_id) c
    left join public.bgm_member_ban_reviews r on r.ban_id=c.ban_id and r.participant_id=c.participant_id
      and r.identity_revision=c.identity_revision
    where (c.hard_match or r.decision is distinct from 'different_person')
      and not exists(select 1 from holds h where h.ban_id=c.ban_id and h.participant_id=c.participant_id)
    union all select * from holds
  )
  select coalesce(jsonb_agg(jsonb_build_object('banId',c.ban_id,'participantId',c.participant_id,
    'participantOrder',c.participant_order,'memberId',c.member_id,'memberNumber',c.member_number,
    'fullName',c.full_name,'dateOfBirth',c.date_of_birth,'reason',c.reason,'hasPhoto',c.has_photo,
    'hardMatch',c.hard_match,'declined',c.declined,'banActive',c.ban_active,'revision',c.revision)
    order by c.declined desc,c.participant_order,c.ban_id),'[]'::jsonb)
  from pending c
$$;

create or replace function public.bgm_review_member_ban(
  p_system_user_id uuid,p_application_id uuid,p_participant_id uuid,p_ban_id uuid,p_decision text,p_expected_revision text
) returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.bgm_membership_applications%rowtype; actor public.bgm_system_users%rowtype;
        c record; existing_decision text;
begin
  if p_decision is null or p_decision not in ('different_person','same_person') then raise exception 'Invalid decision.'; end if;
  select * into actor from public.bgm_system_users where id=p_system_user_id and active;
  if not found then raise exception 'Active staff account required.'; end if;
  select * into a from public.bgm_membership_applications where id=p_application_id for update;
  if not found then raise exception 'Application not found.'; end if;
  if not actor.is_super_admin and (actor.role<>'gym_staff' or actor.gym_id is distinct from a.enrollment_gym_id) then
    raise exception 'Application belongs to another gym.';
  end if;
  if a.status not in ('submitted','awaiting_payment','paid_pending_signature','draft') then raise exception 'Application is no longer reviewable.'; end if;
  perform 1 from public.bgm_membership_application_members where id=p_participant_id and application_id=a.id for update;
  perform pg_advisory_xact_lock(28401,781);
  select * into c from public.bgm_member_ban_candidates(a.id)
  where ban_id=p_ban_id and participant_id=p_participant_id;
  if not found or md5(c.identity_revision) is distinct from p_expected_revision then raise exception 'Ban match changed. Reload before continuing.'; end if;
  if exists(select 1 from public.bgm_member_ban_reviews where application_id=a.id and decision='same_person') then raise exception 'This application was declined. Contact Super Admin.'; end if;
  if c.hard_match and p_decision='different_person' then raise exception 'Exact banned account cannot be overridden.'; end if;
  select decision into existing_decision from public.bgm_member_ban_reviews
  where ban_id=p_ban_id and participant_id=p_participant_id and identity_revision=c.identity_revision;
  if existing_decision='same_person' then raise exception 'This identity was declined. Contact Super Admin.'; end if;
  insert into public.bgm_member_ban_reviews(ban_id,application_id,participant_id,identity_revision,decision,decided_by,gym_id)
  values(p_ban_id,a.id,p_participant_id,c.identity_revision,p_decision,p_system_user_id,a.enrollment_gym_id)
  on conflict(ban_id,participant_id,identity_revision) do update
    set decision=excluded.decision,decided_by=excluded.decided_by,decided_at=clock_timestamp();
  insert into public.bgm_audit_log(system_user_id,context_gym_id,action_key,entity_type,entity_id,member_id,after_data)
  values(p_system_user_id,a.enrollment_gym_id,'member.ban.review','membership_application',a.id::text,c.member_id,
    jsonb_build_object('banId',p_ban_id,'participantId',p_participant_id,'decision',p_decision,'hardMatch',c.hard_match));
  if p_decision='same_person' then
    if a.status='paid_pending_signature' or a.payment_received_at is not null or a.application_source='offline_staff' then
      -- Offline cash may already have been collected; preserve payment evidence.
      return jsonb_build_object('declined',true,'paymentReviewRequired',true);
    end if;
    perform public.bgm_reject_membership_application(a.id,p_system_user_id,'Declined after confirmed member ban match');
    return jsonb_build_object('declined',true,'paymentReviewRequired',false);
  end if;
  return jsonb_build_object('declined',false,'paymentReviewRequired',false);
end $$;

create or replace function public.bgm_member_ban_restore_guard()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if (new.status<>'archived' or new.archived_at is null)
    and exists(select 1 from public.bgm_member_bans where member_id=old.id and lifted_at is null) then
    raise exception 'Member is permanently banned. Super Admin must lift the ban before restoring.';
  end if;
  return new;
end $$;
create trigger bgm_member_ban_restore_guard before update on public.bgm_members
  for each row execute function public.bgm_member_ban_restore_guard();

create or replace function public.bgm_assert_member_ban_clear(p_application_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
  if p_application_id is null then return; end if;
  -- Payment/activation gates read shared ban state concurrently across gyms.
  -- Ban and review mutations take the exclusive lock on the same key.
  perform pg_advisory_xact_lock_shared(28401,781);
  if jsonb_array_length(public.bgm_get_pending_ban_matches(p_application_id)) > 0 then
    raise exception 'Member ban review required. Do not collect payment or activate; open the staff review.';
  end if;
end $$;

create or replace function public.bgm_member_ban_payment_guard()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if (new.status in ('paid_pending_signature','activated') and new.status is distinct from old.status)
     or (new.payment_received_at is not null and new.payment_received_at is distinct from old.payment_received_at)
     or (new.activated_at is not null and new.activated_at is distinct from old.activated_at) then
    perform public.bgm_assert_member_ban_clear(new.id);
  end if;
  return new;
end $$;
create trigger bgm_member_ban_payment_guard before update on public.bgm_membership_applications
  for each row execute function public.bgm_member_ban_payment_guard();

create or replace function public.bgm_member_ban_membership_guard()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform public.bgm_assert_member_ban_clear(new.application_id);
  return new;
end $$;
create trigger bgm_member_ban_membership_guard before insert on public.bgm_memberships
  for each row execute function public.bgm_member_ban_membership_guard();
-- Payment receipts share the application_id column. Block the receipt transaction too.
create trigger bgm_member_ban_receipt_guard before insert on public.bgm_membership_payment_receipts
  for each row execute function public.bgm_member_ban_membership_guard();

-- RPCs are callable exclusively through authenticated server handlers, never by
-- browser anon/authenticated clients. Trigger helpers are not public RPCs.
revoke all on function public.bgm_ban_name_key(text),public.bgm_set_member_ban(uuid,uuid,timestamptz,text,text),
  public.bgm_member_ban_lookup(text),public.bgm_member_ban_candidates(uuid),
  public.bgm_get_pending_ban_matches(uuid),public.bgm_review_member_ban(uuid,uuid,uuid,uuid,text,text),
  public.bgm_member_ban_restore_guard(),public.bgm_assert_member_ban_clear(uuid),
  public.bgm_member_ban_payment_guard(),public.bgm_member_ban_membership_guard()
  from public,anon,authenticated,service_role;
grant execute on function public.bgm_set_member_ban(uuid,uuid,timestamptz,text,text),
  public.bgm_member_ban_lookup(text),public.bgm_get_pending_ban_matches(uuid),
  public.bgm_review_member_ban(uuid,uuid,uuid,uuid,text,text) to service_role;
