create function public.bgm_hu20_test_guard_temporary_start()
returns trigger language plpgsql security invoker set search_path='' as $fn$
begin
 if new.status='active' and new.expires_at>now() and new.scans_used<new.max_scans then
  perform 1 from public.bgm_staff_terminals t where t.id=new.terminal_id for update;
  if exists(select 1 from public.bgm_hu20_test_continuous_authorizations a
    where a.terminal_id=new.terminal_id and a.revoked_at is null) then
    raise exception 'Stop continuous TEST authorization first' using errcode='P0001';
  end if;
 end if;
 return new;
end $fn$;
revoke all on function public.bgm_hu20_test_guard_temporary_start() from public,anon,authenticated;
grant execute on function public.bgm_hu20_test_guard_temporary_start() to service_role;
create trigger bgm_hu20_test_temporary_start_guard
before insert or update of status,terminal_id,expires_at,max_scans,scans_used
on public.bgm_hu20_test_kiosk_windows
for each row execute function public.bgm_hu20_test_guard_temporary_start();
