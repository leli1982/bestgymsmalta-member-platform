-- DRAFT ONLY: read-only shift report integration; no modification to EOD totals.
-- Final activation acquires existing per-gym EOD advisory lock before assigning
-- completion timestamp. Existing closure writes immutable shift end timestamps.
begin;
set local lock_timeout='3s';
create function public.bgm_online_eod_items(p_actor uuid,p_report_id uuid)
returns table(entitlement_id uuid,order_reference text,slot_number integer,gym_id text,
 membership_type text,duration_key text,participant_count integer,historical_paid_cents bigint,completed_at timestamptz)
language plpgsql stable security invoker set search_path=''
as $$
declare u public.bgm_system_users%rowtype;r public.bgm_end_of_day_reports%rowtype;
begin
 select * into u from public.bgm_system_users where id=p_actor and active=true;
 if not found then raise exception 'Staff login required.'; end if;
 select * into r from public.bgm_end_of_day_reports where id=p_report_id;
 if not found or (not (u.is_super_admin or u.role='super_admin') and (u.role<>'gym_staff' or u.gym_id is distinct from r.gym_id))
 then raise exception 'Report unavailable.'; end if;
 -- A completion is associated with the first persisted closing in that gym
 -- whose end is at or after completion, even if a first-ever close was delayed
 -- across midnight. This avoids dropping a completion on an unclosed day.
 -- No money totals from any other table are selected or recalculated.
 return query
 select c.entitlement_id,c.order_reference,c.slot_number,c.gym_id,c.membership_type,c.duration_key,
 c.participant_count,c.historical_paid_cents,c.completed_at
 from public.bgm_online_completions c
 where c.gym_id=r.gym_id and c.completed_at<=r.shift_ended_at
 and not exists(select 1 from public.bgm_end_of_day_reports older where older.gym_id=c.gym_id
   and older.shift_ended_at>=c.completed_at
   and (older.shift_ended_at,older.id)<(r.shift_ended_at,r.id))
 order by c.completed_at,c.id;
end;
$$;
revoke all on function public.bgm_online_eod_items(uuid,uuid) from public,anon,authenticated;
grant execute on function public.bgm_online_eod_items(uuid,uuid) to service_role;
commit;
