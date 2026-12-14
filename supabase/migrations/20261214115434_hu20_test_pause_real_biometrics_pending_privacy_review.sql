-- TEST ONLY: do not merge/apply to LIVE without an explicit review.
-- Isolated HU20 TEST privacy pause. Do not apply to production.
-- Re-enable legacy real-staff pilot only after approved DPIA and security review.
-- No stored templates, existing pilot permissions or attendance records are altered.
do $guard$
begin
  if exists(select 1 from public.bgm_hu20_test_kiosk_windows where status='active' and expires_at>now() and scans_used<max_scans) then
    raise exception 'Stop temporary TEST kiosk before privacy pause';
  end if;
  if exists(select 1 from public.bgm_hu20_enrollment_requests r join public.bgm_staff_employees e on e.id=r.employee_id where r.status='pending' and r.expires_at>now() and e.id_number not like 'HU20-TEST-%') then
    raise exception 'Close real-staff enrollment before privacy pause';
  end if;
end $guard$;
create function public.bgm_hu20_test_privacy_pause_guard()
returns trigger language plpgsql security invoker set search_path='' as $fn$
begin
  if tg_table_name='bgm_hu20_test_kiosk_windows' then
    -- Legacy temporary window can distribute a real staff roster from older previews.
    if new.status='active' and new.expires_at>now() and new.scans_used<new.max_scans then
      raise exception 'Legacy temporary HU20 TEST paused pending privacy review' using errcode='P0001';
    end if;
  elsif tg_table_name='bgm_hu20_enrollment_requests' then
    if new.status in ('pending','completed') and not exists(select 1 from public.bgm_staff_employees e where e.id=new.employee_id and e.id_number like 'HU20-TEST-%') then
      raise exception 'Real staff biometric enrollment paused pending privacy review' using errcode='P0001';
    end if;
  elsif tg_table_name='bgm_hu20_real_staff_pilot' then
    if new.enabled is true then
      raise exception 'Real staff biometric pilot paused pending privacy review' using errcode='P0001';
    end if;
  elsif tg_table_name='bgm_staff_biometrics' then
    if new.adapter_key='secugen-hu20-ansi378-v1' and new.active is true and new.status='enrolled' and not exists(select 1 from public.bgm_staff_employees e where e.id=new.employee_id and e.id_number like 'HU20-TEST-%') then
      raise exception 'Real staff biometric enrollment paused pending privacy review' using errcode='P0001';
    end if;
  elsif tg_table_name='bgm_hu20_recognition_tests' then
    if new.matched_biometric_id is not null and not exists(select 1 from public.bgm_staff_biometrics b join public.bgm_staff_employees e on e.id=b.employee_id where b.id=new.matched_biometric_id and e.id_number like 'HU20-TEST-%') then
      raise exception 'Real staff biometric recognition paused pending privacy review' using errcode='P0001';
    end if;
  else
    raise exception 'Unknown HU20 privacy guard table';
  end if;
  return new;
end $fn$;
revoke all on function public.bgm_hu20_test_privacy_pause_guard() from public,anon,authenticated;
grant execute on function public.bgm_hu20_test_privacy_pause_guard() to service_role;
create trigger bgm_hu20_privacy_pause_legacy_window before insert or update on public.bgm_hu20_test_kiosk_windows for each row execute function public.bgm_hu20_test_privacy_pause_guard();
create trigger bgm_hu20_privacy_pause_enrollment before insert or update on public.bgm_hu20_enrollment_requests for each row execute function public.bgm_hu20_test_privacy_pause_guard();
create trigger bgm_hu20_privacy_pause_pilot_enable before insert or update on public.bgm_hu20_real_staff_pilot for each row execute function public.bgm_hu20_test_privacy_pause_guard();
create trigger bgm_hu20_privacy_pause_real_templates before insert or update on public.bgm_staff_biometrics for each row execute function public.bgm_hu20_test_privacy_pause_guard();
create trigger bgm_hu20_privacy_pause_real_match before insert or update on public.bgm_hu20_recognition_tests for each row execute function public.bgm_hu20_test_privacy_pause_guard();
