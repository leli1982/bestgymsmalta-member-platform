-- Isolated fictional TEST authorization foundation; does not activate a terminal.
create table public.bgm_hu20_test_continuous_authorizations (
 id uuid primary key default gen_random_uuid(),
 terminal_id uuid not null references public.bgm_staff_terminals(id) on delete restrict,
 enabled_by uuid not null references public.bgm_system_users(id) on delete restrict,
 enabled_at timestamptz not null default now(),
 revoked_at timestamptz,
 revoked_by uuid references public.bgm_system_users(id) on delete restrict,
 last_claim_at timestamptz,
 constraint bgm_hu20_continuous_revocation_consistent check (
 (revoked_at is null and revoked_by is null) or
 (revoked_at is not null and revoked_by is not null and revoked_at >= enabled_at))
);
create unique index bgm_hu20_test_continuous_one_active
 on public.bgm_hu20_test_continuous_authorizations(terminal_id) where revoked_at is null;
alter table public.bgm_hu20_test_continuous_authorizations enable row level security;
revoke all on public.bgm_hu20_test_continuous_authorizations from public, anon, authenticated;
grant select,insert,update on public.bgm_hu20_test_continuous_authorizations to service_role;
comment on table public.bgm_hu20_test_continuous_authorizations is
 'Fictional TEST only. Separate centrally revocable authorizations. Existing timed kiosk mode unaffected. No kiosk integration or activation in this migration.';
create function public.bgm_hu20_test_set_continuous_authorization(
 p_terminal_id uuid, p_admin_id uuid, p_enabled boolean
) returns uuid language plpgsql security invoker set search_path = '' as $fn$
declare
 v_gym_id text;
 v_terminal_active boolean;
 v_id uuid;
begin
 if p_terminal_id is null or p_admin_id is null or p_enabled is null then
  raise exception 'Invalid continuous TEST authorization request' using errcode='22023';
 end if;
 if not exists (select 1 from public.bgm_system_users u where u.id=p_admin_id and u.active and u.role='super_admin' for share) then
  raise exception 'Active Super Admin required' using errcode='42501';
 end if;
 select t.gym_id,t.active into v_gym_id,v_terminal_active from public.bgm_staff_terminals t
 where t.id=p_terminal_id for update;
 if not found then raise exception 'Unknown TEST terminal' using errcode='P0001'; end if;
 select a.id into v_id from public.bgm_hu20_test_continuous_authorizations a
 where a.terminal_id=p_terminal_id and a.revoked_at is null for update;
 if p_enabled then
  if not v_terminal_active or not exists (select 1 from public.bgm_gyms g where g.id=v_gym_id and g.status='active' and g.hu20_punch_clock_enabled is true for share) then
   raise exception 'Inactive TEST terminal or gym' using errcode='P0001';
  end if;
  if exists (select 1 from public.bgm_hu20_test_kiosk_windows w where w.terminal_id=p_terminal_id and w.status='active' and w.expires_at>now() and w.scans_used<w.max_scans) then
   raise exception 'Stop temporary TEST approval first' using errcode='P0001';
  end if;
  if v_id is not null then return v_id; end if;
  insert into public.bgm_hu20_test_continuous_authorizations(terminal_id,enabled_by)
  values(p_terminal_id,p_admin_id) returning id into v_id;
 else
  if v_id is null then return null; end if;
  update public.bgm_hu20_test_continuous_authorizations set revoked_at=now(),revoked_by=p_admin_id where id=v_id;
 end if;
 insert into public.bgm_audit_log(system_user_id,action_key,entity_type,entity_id,after_data)
 values(p_admin_id,case when p_enabled then 'staff.hu20.continuous.enabled.test' else 'staff.hu20.continuous.revoked.test' end,
 'staff_hu20_test_continuous_authorization',v_id::text,
 pg_catalog.jsonb_build_object('terminalId',p_terminal_id,'fictionalTestOnly',true,'enabled',p_enabled));
 return v_id;
end;
$fn$;
revoke all on function public.bgm_hu20_test_set_continuous_authorization(uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.bgm_hu20_test_set_continuous_authorization(uuid,uuid,boolean) to service_role;
