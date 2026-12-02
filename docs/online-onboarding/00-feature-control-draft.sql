-- DRAFT ONLY. Apply to TEST only after complete review of the submission,
-- reservation, signature and activation paths. Never deploy from this file alone.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '30s';

create table public.bgm_online_onboarding_settings (
  singleton boolean primary key default true check(singleton),
  enabled boolean not null default false,
  enabled_gym_ids text[] not null default '{}'::text[],
  revision bigint not null default 0 check(revision>=0),
  updated_at timestamptz not null default clock_timestamp(),
  updated_by uuid references public.bgm_system_users(id),
  check (not enabled or cardinality(enabled_gym_ids)>0)
);
insert into public.bgm_online_onboarding_settings(singleton) values(true);
create table public.bgm_online_settings_events (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid not null references public.bgm_system_users(id),
  occurred_at timestamptz not null default clock_timestamp(),
  before_data jsonb not null,
  after_data jsonb not null
);
alter table public.bgm_online_settings_events enable row level security;
revoke all on public.bgm_online_settings_events from public,anon,authenticated,service_role;
grant select,insert on public.bgm_online_settings_events to service_role;
alter table public.bgm_online_onboarding_settings enable row level security;
revoke all on public.bgm_online_onboarding_settings from public, anon, authenticated, service_role;
grant select,update on public.bgm_online_onboarding_settings to service_role;

-- Server session determines actor, never an actor ID supplied by the browser.
-- Revision prevents two Super Admin sessions overwriting each other's settings.
create function public.bgm_online_set_onboarding(
  p_actor uuid, p_enabled boolean, p_gym_ids text[], p_expected_revision bigint
) returns jsonb language plpgsql security invoker set search_path = ''
as $$
declare
  s public.bgm_online_onboarding_settings%rowtype;
  old_data jsonb;
  ids text[];
begin
  if not exists (
    select 1 from public.bgm_system_users
    where id=p_actor and active=true and is_super_admin=true and role='super_admin'
  ) then raise exception 'Super Admin required.'; end if;
  if p_enabled is null or p_gym_ids is null or p_expected_revision is null then
    raise exception 'Complete online onboarding settings required.';
  end if;
  if exists(select 1 from unnest(p_gym_ids) as x(id) where id is null or btrim(id)='') then
    raise exception 'Invalid enrollment gym.';
  end if;
  select coalesce(array_agg(distinct id order by id),'{}'::text[])
    into ids from unnest(p_gym_ids) as x(id);
  if p_enabled and cardinality(ids)=0 then
    raise exception 'Select at least one pilot gym.';
  end if;
  if exists(select 1 from unnest(ids) as x(id)
      where not exists(select 1 from public.bgm_gyms g where g.id=x.id and g.status='active')) then
    raise exception 'Only active gyms may be enabled.';
  end if;
  select * into strict s from public.bgm_online_onboarding_settings where singleton for update;
  if s.revision<>p_expected_revision then
    raise exception 'Settings changed. Reload before saving.';
  end if;
  old_data:=jsonb_build_object('enabled',s.enabled,'enabledGymIds',s.enabled_gym_ids,'revision',s.revision);
  update public.bgm_online_onboarding_settings set
    enabled=p_enabled, enabled_gym_ids=ids, revision=revision+1,
    updated_at=clock_timestamp(),updated_by=p_actor where singleton returning * into s;
  insert into public.bgm_online_settings_events(actor_id,before_data,after_data)
    values(p_actor,old_data,
      jsonb_build_object('enabled',s.enabled,'enabledGymIds',s.enabled_gym_ids,'revision',s.revision));
  return jsonb_build_object('enabled',s.enabled,'enabledGymIds',s.enabled_gym_ids,'revision',s.revision);
end;
$$;

-- Every new online submission/reservation/print/sign/activation transaction
-- must call this FIRST, before acquiring any application/order/card locks.
-- A shared row lock serializes with the admin setting update: after disable
-- commits, no new online mutation can pass. In-flight transactions already
-- holding the lock finish before disable commits. History remains readable.
create function public.bgm_online_require_enabled(p_gym_id text)
returns void language plpgsql security invoker set search_path = ''
as $$
declare s public.bgm_online_onboarding_settings%rowtype;
begin
  select * into s from public.bgm_online_onboarding_settings where singleton for share;
  if not found or p_gym_id is null or not s.enabled or not (p_gym_id=any(s.enabled_gym_ids)) then
    raise exception 'Online membership onboarding is unavailable at this gym.';
  end if;
  if not exists(select 1 from public.bgm_gyms where id=p_gym_id and status='active') then
    raise exception 'Online membership onboarding is unavailable at this gym.';
  end if;
end;
$$;

revoke all on function public.bgm_online_set_onboarding(uuid,boolean,text[],bigint) from public,anon,authenticated;
revoke all on function public.bgm_online_require_enabled(text) from public,anon,authenticated;
grant execute on function public.bgm_online_set_onboarding(uuid,boolean,text[],bigint) to service_role;
grant execute on function public.bgm_online_require_enabled(text) to service_role;
commit;
