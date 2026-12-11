create function public.bgm_hu20_test_release_portal_recognition(p_terminal_id uuid,p_authorization_id uuid,p_test_id uuid)
returns boolean language plpgsql security invoker set search_path='' as $fn$
declare r public.bgm_hu20_recognition_tests%rowtype;
begin
 select * into r from public.bgm_hu20_recognition_tests where id=p_test_id for update;
 if not found or r.terminal_id is distinct from p_terminal_id or r.continuous_authorization_id is distinct from p_authorization_id or p_authorization_id is null or r.kiosk_window_id is not null then return false; end if;
 if r.status='cancelled' and r.result is null and r.attendance_consumed_at is null then return true; end if;
 if r.status<>'claimed' or r.result is not null or r.matched_biometric_id is not null or r.attendance_consumed_at is not null or r.attendance_outcome is not null or r.attendance_punch_event_id is not null then return false; end if;
 update public.bgm_hu20_recognition_tests set status='cancelled',completed_at=clock_timestamp() where id=r.id;
 insert into public.bgm_audit_log(system_user_id,action_key,entity_type,entity_id,after_data) values(r.initiated_by_system_user_id,'staff.hu20.recognition.released.test','staff_hu20_recognition_test',r.id::text,pg_catalog.jsonb_build_object('terminalId',p_terminal_id,'authorizationId',p_authorization_id,'testOnly',true,'attendanceEnabled',false));
 return true;
end $fn$;
revoke all on function public.bgm_hu20_test_release_portal_recognition(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.bgm_hu20_test_release_portal_recognition(uuid,uuid,uuid) to service_role;
