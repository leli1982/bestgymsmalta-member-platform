-- BGM R17 TEST-only persistent handoff authorization. No attendance, enrollment, roster or capture.
-- Apply only to vlvyqdjhzdcxatilbdiv. All existing operational gates and registrations are untouched.
create schema bgm_r17_handoff;
revoke all on schema bgm_r17_handoff from public, anon, authenticated;
grant usage on schema bgm_r17_handoff to service_role;
create table bgm_r17_handoff.scope (
 singleton boolean primary key default true check(singleton),
 scope_id uuid, terminal_id uuid, origin text, expires_at timestamptz, opened_by uuid,
 issued_count integer not null default 0 check(issued_count between 0 and 4),
 consumed_count integer not null default 0 check(consumed_count between 0 and issued_count),
 ticket_hash text check(ticket_hash is null or ticket_hash ~ '^[0-9a-f]{64}$'),
 ticket_actor uuid, ticket_expires_at timestamptz, last_receipt uuid, last_consumed_at timestamptz
);
alter table bgm_r17_handoff.scope enable row level security;
revoke all on bgm_r17_handoff.scope from public, anon, authenticated;
grant select, update on bgm_r17_handoff.scope to service_role;
insert into bgm_r17_handoff.scope(singleton) values(true);

create function public.bgm_r17_handoff_admin(p_actor uuid,p_action text,p_terminal uuid,p_origin text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare s bgm_r17_handoff.scope%rowtype; now_at timestamptz;
begin
 perform 1 from public.bgm_system_users u where u.id=p_actor and u.active and u.role='super_admin' and u.is_super_admin for share;
 if not found then raise exception 'Unauthorized'; end if;
 if p_origin is null or p_origin !~ '^https://[a-z0-9-]+\.vercel\.app$' then raise exception 'Invalid origin'; end if;
 -- Opening is allowed ONLY while the actual R17 global gate is stopped.
 if p_action='arm' then
  perform 1 from public.bgm_hu20_live_control c where c.singleton and not c.enabled for share;
  if not found then raise exception 'Operational gate must remain stopped'; end if;
 end if;
 select * into strict s from bgm_r17_handoff.scope where singleton for update;
 now_at:=clock_timestamp();
 if p_action='close' then
  if s.scope_id is null or s.origin is distinct from p_origin or s.terminal_id is distinct from p_terminal then raise exception 'Scope unavailable'; end if;
  update bgm_r17_handoff.scope set scope_id=null,terminal_id=null,origin=null,expires_at=null,opened_by=null,issued_count=0,consumed_count=0,ticket_hash=null,ticket_actor=null,ticket_expires_at=null,last_receipt=null,last_consumed_at=null where singleton;
  return jsonb_build_object('closed',true,'attendancePersisted',false,'physicalCapture',false,'productionRelease',false);
 elsif p_action='arm' then
  if s.scope_id is not null and s.expires_at>now_at then raise exception 'Scope already open'; end if;
  perform 1 from public.bgm_staff_terminals t join public.bgm_hu20_live_terminals l on l.terminal_id=t.id
   where t.id=p_terminal and t.gym_id='bgm-talqroqq' and not t.active and not l.enabled and l.revoked_at is null and l.verified_at is not null and t.metadata->>'connection_protocol'='hu20-live-v1' for share of t,l;
  if not found then raise exception 'Stopped verified terminal required'; end if;
  update bgm_r17_handoff.scope set scope_id=gen_random_uuid(),terminal_id=p_terminal,origin=p_origin,expires_at=now_at+interval '15 minutes',opened_by=p_actor,issued_count=0,consumed_count=0,ticket_hash=null,ticket_actor=null,ticket_expires_at=null,last_receipt=null,last_consumed_at=null where singleton returning * into s;
  return jsonb_build_object('scopeId',s.scope_id,'terminalId',s.terminal_id,'expiresAt',s.expires_at,'armed',true,'attendancePersisted',false,'physicalCapture',false,'productionRelease',false);
 else raise exception 'Invalid operation'; end if;
end $$;

create function public.bgm_r17_handoff_issue(p_actor uuid,p_origin text,p_ticket_hash text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare s bgm_r17_handoff.scope%rowtype; now_at timestamptz;
begin
 if p_ticket_hash is null or p_ticket_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid ticket'; end if;
 perform 1 from public.bgm_hu20_live_control c where c.singleton and not c.enabled for share;
 if not found then raise exception 'Operational gate must remain stopped'; end if;
 perform 1 from public.bgm_system_users u where u.id=p_actor and u.active and u.role='gym_staff' and not u.is_super_admin and u.gym_id='bgm-talqroqq' for share;
 if not found then raise exception 'Unauthorized'; end if;
 select * into strict s from bgm_r17_handoff.scope where singleton for update;
 now_at:=clock_timestamp();
 if s.scope_id is null or s.expires_at<=now_at or s.origin is distinct from p_origin or s.issued_count>=4 or (s.ticket_hash is not null and s.ticket_expires_at>now_at) then raise exception 'Scope or ticket unavailable'; end if;
 perform 1 from public.bgm_staff_terminals t join public.bgm_hu20_live_terminals l on l.terminal_id=t.id where t.id=s.terminal_id and t.gym_id='bgm-talqroqq' and not t.active and not l.enabled and l.revoked_at is null and l.verified_at is not null and t.metadata->>'connection_protocol'='hu20-live-v1' for share of t,l;
 if not found then raise exception 'Stopped verified terminal required'; end if;
 update bgm_r17_handoff.scope set ticket_hash=p_ticket_hash,ticket_actor=p_actor,ticket_expires_at=least(now_at+interval '90 seconds',s.expires_at),issued_count=s.issued_count+1 where singleton returning * into s;
 return jsonb_build_object('issued',true,'scopeId',s.scope_id,'terminalId',s.terminal_id,'expiresAt',s.ticket_expires_at,'attendancePersisted',false,'physicalCapture',false,'productionRelease',false);
end $$;

create function public.bgm_r17_handoff_consume(p_terminal uuid,p_credential_hash text,p_origin text,p_ticket_hash text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare s bgm_r17_handoff.scope%rowtype; now_at timestamptz;
begin
 if p_credential_hash is null or p_credential_hash !~ '^sha256:v1:[0-9a-f]{64}$' or p_ticket_hash is null or p_ticket_hash !~ '^[0-9a-f]{64}$' then raise exception 'Invalid request'; end if;
 perform 1 from public.bgm_hu20_live_control c where c.singleton and not c.enabled for share;
 if not found then raise exception 'Operational gate must remain stopped'; end if;
 select * into strict s from bgm_r17_handoff.scope where singleton for update;
 now_at:=clock_timestamp();
 if s.scope_id is null or s.expires_at<=now_at or s.terminal_id is distinct from p_terminal or s.origin is distinct from p_origin or s.ticket_hash is distinct from p_ticket_hash or s.ticket_expires_at<=now_at or s.consumed_count>=s.issued_count then raise exception 'Ticket expired or unavailable'; end if;
 perform 1 from public.bgm_staff_terminals t join public.bgm_hu20_live_terminals l on l.terminal_id=t.id where t.id=p_terminal and t.gym_id='bgm-talqroqq' and not t.active and not l.enabled and l.revoked_at is null and l.verified_at is not null and t.metadata->>'connection_protocol'='hu20-live-v1' and t.credential_hash=p_credential_hash for share of t,l;
 if not found then raise exception 'Terminal not authorized'; end if;
 perform 1 from public.bgm_system_users u where u.id=s.ticket_actor and u.active and u.role='gym_staff' and not u.is_super_admin and u.gym_id='bgm-talqroqq' for share;
 if not found then raise exception 'Staff authorization changed'; end if;
 -- Only this isolated synthetic scope is updated. No attendance or recognition function is invoked.
 update bgm_r17_handoff.scope set ticket_hash=null,ticket_actor=null,ticket_expires_at=null,consumed_count=s.consumed_count+1,last_receipt=gen_random_uuid(),last_consumed_at=now_at where singleton returning * into s;
 return jsonb_build_object('consumed',true,'scopeId',s.scope_id,'terminalId',s.terminal_id,'receiptId',s.last_receipt,'syntheticOnly',true,'attendancePersisted',false,'physicalCapture',false,'productionRelease',false);
end $$;
revoke all on function public.bgm_r17_handoff_admin(uuid,text,uuid,text) from public,anon,authenticated;
revoke all on function public.bgm_r17_handoff_issue(uuid,text,text) from public,anon,authenticated;
revoke all on function public.bgm_r17_handoff_consume(uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.bgm_r17_handoff_admin(uuid,text,uuid,text) to service_role;
grant execute on function public.bgm_r17_handoff_issue(uuid,text,text) to service_role;
grant execute on function public.bgm_r17_handoff_consume(uuid,text,text,text) to service_role;
