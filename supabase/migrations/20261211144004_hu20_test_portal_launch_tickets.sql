create table public.bgm_hu20_test_portal_launch_tickets (
 token_hash text primary key check (token_hash ~ '^[0-9a-f]{64}$'),
 system_user_id uuid not null references public.bgm_system_users(id) on delete restrict,
 gym_id text not null references public.bgm_gyms(id) on delete restrict,
 created_at timestamptz not null default now(),
 expires_at timestamptz not null default (now()+interval '90 seconds'),
 consumed_at timestamptz,
 terminal_id uuid references public.bgm_staff_terminals(id) on delete restrict,
 check ((consumed_at is null and terminal_id is null) or (consumed_at is not null and terminal_id is not null))
);
alter table public.bgm_hu20_test_portal_launch_tickets enable row level security;
revoke all on public.bgm_hu20_test_portal_launch_tickets from public,anon,authenticated;
grant select,insert,update,delete on public.bgm_hu20_test_portal_launch_tickets to service_role;
create index bgm_hu20_test_portal_tickets_expiry on public.bgm_hu20_test_portal_launch_tickets(expires_at);
create function public.bgm_hu20_test_issue_portal_launch(p_user_id uuid,p_token_hash text)
returns void language plpgsql security invoker set search_path='' as $fn$
declare v_gym text;
begin
 select u.gym_id into v_gym from public.bgm_system_users u where u.id=p_user_id and u.active and u.role='gym_staff' and not u.is_super_admin for update;
 if not found or v_gym is null then raise exception 'Gym staff login required' using errcode='42501'; end if;
 if not exists(select 1 from public.bgm_gyms g where g.id=v_gym and g.status='active' and g.hu20_punch_clock_enabled is true) then raise exception 'Punch Clock disabled for this gym' using errcode='P0001'; end if;
 if (select count(*) from public.bgm_hu20_test_portal_launch_tickets where system_user_id=p_user_id and created_at>now()-interval '60 seconds') >= 10 then raise exception 'Too many launch requests' using errcode='P0002'; end if;
 delete from public.bgm_hu20_test_portal_launch_tickets where expires_at<now()-interval '1 day';
 insert into public.bgm_hu20_test_portal_launch_tickets(token_hash,system_user_id,gym_id) values(p_token_hash,p_user_id,v_gym);
end $fn$;
create function public.bgm_hu20_test_consume_portal_launch(p_terminal_id uuid,p_token_hash text)
returns table(authorization_id uuid, gym_id text) language plpgsql security invoker set search_path='' as $fn$
declare v_ticket public.bgm_hu20_test_portal_launch_tickets%rowtype; v_auth uuid; v_gym text;
begin
 select * into v_ticket from public.bgm_hu20_test_portal_launch_tickets where token_hash=p_token_hash for update;
 if not found or v_ticket.consumed_at is not null or v_ticket.expires_at<=clock_timestamp() then raise exception 'Launch request expired or already used' using errcode='P0001'; end if;
 select t.gym_id into v_gym from public.bgm_staff_terminals t join public.bgm_gyms g on g.id=t.gym_id where t.id=p_terminal_id and t.active and g.status='active' and g.hu20_punch_clock_enabled is true for share of t,g;
 if not found or v_gym is distinct from v_ticket.gym_id then raise exception 'Terminal does not match the logged-in gym' using errcode='P0003'; end if;
 if not exists(select 1 from public.bgm_system_users u where u.id=v_ticket.system_user_id and u.active and u.role='gym_staff' and not u.is_super_admin and u.gym_id=v_gym for share) then raise exception 'Staff authorization changed' using errcode='42501'; end if;
 select a.id into v_auth from public.bgm_hu20_test_continuous_authorizations a where a.terminal_id=p_terminal_id and a.revoked_at is null for share;
 if not found then raise exception 'Terminal not authorized by Super Admin' using errcode='P0004'; end if;
 if v_ticket.expires_at<=clock_timestamp() then raise exception 'Launch request expired' using errcode='P0001'; end if;
 update public.bgm_hu20_test_portal_launch_tickets set consumed_at=clock_timestamp(),terminal_id=p_terminal_id where token_hash=p_token_hash;
 insert into public.bgm_audit_log(system_user_id,action_key,entity_type,entity_id,after_data) values(v_ticket.system_user_id,'staff.hu20.portal.launch.test','staff_terminal',p_terminal_id::text,pg_catalog.jsonb_build_object('gymId',v_gym,'authorizationId',v_auth,'fictionalTestOnly',true));
 return query select v_auth,v_gym;
end $fn$;
revoke all on function public.bgm_hu20_test_issue_portal_launch(uuid,text) from public,anon,authenticated;
revoke all on function public.bgm_hu20_test_consume_portal_launch(uuid,text) from public,anon,authenticated;
grant execute on function public.bgm_hu20_test_issue_portal_launch(uuid,text), public.bgm_hu20_test_consume_portal_launch(uuid,text) to service_role;
