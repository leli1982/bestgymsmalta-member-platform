-- DRAFT ONLY. Install standalone settings and ledger first; do not apply on LIVE.
begin;
set local lock_timeout='3s';
set local statement_timeout='30s';
create table public.bgm_online_intake_rate (
  rate_key text not null check(rate_key ~ '^[0-9a-f]{64}$'),
  window_start timestamptz not null,
  requests integer not null check(requests between 1 and 10),
  primary key(rate_key,window_start)
);
alter table public.bgm_online_intake_rate enable row level security;
revoke all on public.bgm_online_intake_rate from public,anon,authenticated,service_role;
grant select,insert,update on public.bgm_online_intake_rate to service_role;
-- A separate committed RPC counts attempts even when later application validation fails.
create function public.bgm_online_consume_intake_rate(p_rate_key text)
returns boolean language plpgsql security invoker set search_path=''
as $$
declare n integer;
begin
  insert into public.bgm_online_intake_rate(rate_key,window_start,requests)
  values(p_rate_key,date_trunc('hour',clock_timestamp()),1)
  on conflict(rate_key,window_start) do update set requests=bgm_online_intake_rate.requests+1
  where bgm_online_intake_rate.requests<10 returning requests into n;
  return n is not null;
end;
$$;
-- Only the trusted server passes sanitized participants after shared validation.
-- Re-read published declarations under shared locks: never accept client text.
-- No ordinary application, receipt, member, or card writes.
create function public.bgm_online_submit_request(
 p_order_reference text,p_gym_id text,p_membership_type text,p_duration_key text,
 p_access_scope text,p_participants jsonb,p_versions jsonb
) returns uuid language plpgsql security invoker set search_path=''
as $$
declare
  g public.bgm_gyms%rowtype;
  d public.bgm_membership_declaration_versions%rowtype;
  k text;
  snapshot jsonb:='{}'::jsonb;
  request_id uuid;
begin
  perform public.bgm_online_require_enabled(p_gym_id);
  select * into strict g from public.bgm_gyms where id=p_gym_id and status='active' for share;
  if p_access_scope='single_gym' and not g.single_gym_pricing_enabled then
    raise exception 'Single gym access unavailable.';
  end if;
  if p_access_scope='neptunes_only' and g.id<>'bgm-neptunes' then
    raise exception 'Neptunes access requires Neptunes enrollment.';
  end if;
  foreach k in array array['gym_rules','privacy','health','guardian'] loop
    if k='guardian' and not (p_versions ? k) then continue; end if;
    select * into d from public.bgm_membership_declaration_versions
      where content_key=k and status='published' and id::text=p_versions->>k for share;
    if not found then raise exception 'Declaration version changed. Reload the application.'; end if;
    snapshot:=snapshot||jsonb_build_object(k,jsonb_build_object('id',d.id,'body',d.body,
      'versionNo',d.version_no,'contentSha256',d.content_sha256));
  end loop;
  insert into public.bgm_online_application_requests(order_reference,enrollment_gym_id,membership_type,
    duration_key,access_scope,access_gym_id,participant_payload,declaration_snapshot)
  values(public.bgm_online_order_reference(p_order_reference),p_gym_id,p_membership_type,p_duration_key,
    p_access_scope,case when p_access_scope='network' then null else p_gym_id end,p_participants,snapshot)
  returning application_id into request_id;
  return request_id;
end;
$$;
revoke all on function public.bgm_online_consume_intake_rate(text) from public,anon,authenticated;
revoke all on function public.bgm_online_submit_request(text,text,text,text,text,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.bgm_online_consume_intake_rate(text) to service_role;
grant execute on function public.bgm_online_submit_request(text,text,text,text,text,jsonb,jsonb) to service_role;
commit;
