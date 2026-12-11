alter table public.bgm_hu20_recognition_tests add column continuous_authorization_id uuid references public.bgm_hu20_test_continuous_authorizations(id) on delete restrict;
alter table public.bgm_hu20_recognition_tests add constraint bgm_hu20_test_recognition_mode_check check (continuous_authorization_id is null or kiosk_window_id is null);
create index bgm_hu20_test_recognition_continuous_idx on public.bgm_hu20_recognition_tests(continuous_authorization_id) where continuous_authorization_id is not null;
create function public.bgm_hu20_test_lock_continuous_authorization(p_terminal_id uuid,p_authorization_id uuid)
returns void language plpgsql security invoker set search_path='' as $fn$
begin
 if p_authorization_id is null then raise exception 'Continuous TEST authorization required' using errcode='P0001'; end if;
 perform 1 from public.bgm_staff_terminals t join public.bgm_gyms g on g.id=t.gym_id
 where t.id=p_terminal_id and t.active and g.status='active' and g.hu20_punch_clock_enabled is true for share of t,g;
 if not found then raise exception 'Inactive TEST terminal or gym' using errcode='P0001'; end if;
 perform 1 from public.bgm_hu20_test_continuous_authorizations a
 where a.id=p_authorization_id and a.terminal_id=p_terminal_id and a.revoked_at is null for share;
 if not found then raise exception 'Continuous TEST authorization revoked' using errcode='P0001'; end if;
end $fn$;
create function public.bgm_hu20_test_claim_continuous_recognition(p_terminal_id uuid,p_authorization_id uuid)
returns table(test_id uuid,valid_until timestamptz) language plpgsql security invoker set search_path='' as $fn$
declare a public.bgm_hu20_test_continuous_authorizations%rowtype; v_id uuid; v_until timestamptz;
begin
 -- Serialize with START/STOP and other continuous claims.
 perform 1 from public.bgm_staff_terminals t where t.id=p_terminal_id for update;
 perform public.bgm_hu20_test_lock_continuous_authorization(p_terminal_id,p_authorization_id);
 select * into a from public.bgm_hu20_test_continuous_authorizations where id=p_authorization_id for update;
 if exists(select 1 from public.bgm_hu20_test_kiosk_windows w where w.terminal_id=p_terminal_id and w.status='active' and w.expires_at>now() and w.scans_used<w.max_scans) then
 raise exception 'Temporary TEST approval is active' using errcode='P0001'; end if;
 if exists(select 1 from public.bgm_hu20_recognition_tests r where r.terminal_id=p_terminal_id and r.status='claimed' and r.expires_at>now()) or
 (a.last_claim_at is not null and a.last_claim_at>now()-interval '5 seconds') then
 raise exception 'TEST recognition cooldown or outstanding claim' using errcode='P0002'; end if;
 v_until:=now()+interval '70 seconds';
 update public.bgm_hu20_test_continuous_authorizations set last_claim_at=now() where id=a.id;
 insert into public.bgm_hu20_recognition_tests(terminal_id,initiated_by_system_user_id,status,claimed_at,expires_at,continuous_authorization_id)
 values(p_terminal_id,a.enabled_by,'claimed',now(),v_until,a.id) returning id into v_id;
 insert into public.bgm_audit_log(system_user_id,action_key,entity_type,entity_id,after_data)
 values(a.enabled_by,'staff.hu20.continuous.claim.test','staff_hu20_recognition_test',v_id::text,pg_catalog.jsonb_build_object('terminalId',p_terminal_id,'authorizationId',a.id,'fictionalTestOnly',true));
 return query select v_id,v_until;
end $fn$;
CREATE OR REPLACE FUNCTION public.bgm_hu20_pilot_finish_recognition(p_test_id uuid, p_terminal_id uuid, p_result text, p_biometric_id uuid)
 RETURNS TABLE(test_id uuid, result text)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE r public.bgm_hu20_recognition_tests%ROWTYPE;
BEGIN
  IF p_result NOT IN ('one_match','no_match','ambiguous')
    OR (p_result='one_match' AND p_biometric_id IS NULL)
    OR (p_result<>'one_match' AND p_biometric_id IS NOT NULL) THEN
    RAISE EXCEPTION 'Invalid TEST recognition result' USING ERRCODE='22023';
  END IF;
  SELECT * INTO r FROM public.bgm_hu20_recognition_tests
    WHERE id=p_test_id FOR UPDATE;
  IF NOT FOUND OR r.terminal_id<>p_terminal_id
    OR r.status<>'claimed' OR r.expires_at<=now() THEN
    RAISE EXCEPTION 'TEST recognition expired or consumed' USING ERRCODE='P0001';
  END IF;
  IF r.continuous_authorization_id IS NOT NULL THEN RAISE EXCEPTION 'Continuous TEST token requires continuous endpoint' USING ERRCODE='P0001'; END IF;
  IF p_result='one_match' AND NOT EXISTS (
    SELECT 1 FROM public.bgm_staff_biometrics b
    JOIN public.bgm_staff_employees e ON e.id=b.employee_id
    WHERE b.id=p_biometric_id AND b.active=true AND b.status='enrolled'
      AND b.adapter_key='secugen-hu20-ansi378-v1' AND b.encrypted_template IS NOT NULL
      AND e.active=true AND (e.id_number LIKE 'HU20-TEST-%' OR
         EXISTS (SELECT 1 FROM public.bgm_hu20_real_staff_pilot p
           WHERE p.employee_id=e.id AND p.enabled IS TRUE))
  ) THEN
    RAISE EXCEPTION 'Fingerprint was revoked or is no longer authorised'
      USING ERRCODE='P0001';
  END IF;
  UPDATE public.bgm_hu20_recognition_tests
    SET status='completed',completed_at=now(),result=p_result,
      matched_biometric_id=p_biometric_id WHERE id=r.id;
  INSERT INTO public.bgm_audit_log
    (system_user_id,action_key,entity_type,entity_id,after_data)
  VALUES
    (r.initiated_by_system_user_id,'staff.hu20.recognition.finished.test',
     'staff_hu20_recognition_test',r.id::text,
     pg_catalog.jsonb_build_object('terminalId',p_terminal_id,'result',p_result,
       'matchedBiometricId',p_biometric_id,'testOnly',true,'attendanceEnabled',false));
  RETURN QUERY SELECT r.id,p_result;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.bgm_hu20_pilot_record_attendance(p_test_id uuid, p_terminal_id uuid)
 RETURNS TABLE(outcome text, result_employee_id uuid, result_session_id uuid, result_punch_event_id uuid, result_gym_id text)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  r public.bgm_hu20_recognition_tests%ROWTYPE;
  v_employee_id uuid;
  v_gym_id text;
  v_punch record;
  v_fictional boolean;
BEGIN
  IF p_test_id IS NULL OR p_terminal_id IS NULL THEN
    RAISE EXCEPTION 'Invalid fictional TEST attendance request' USING ERRCODE='P0001';
  END IF;

  -- Lock the recognition token first so concurrent submissions cannot flip IN/OUT twice.
  SELECT * INTO r FROM public.bgm_hu20_recognition_tests
   WHERE id = p_test_id FOR UPDATE;
  IF NOT FOUND OR r.terminal_id <> p_terminal_id
     OR r.status <> 'completed' OR r.result <> 'one_match'
     OR r.matched_biometric_id IS NULL OR r.completed_at IS NULL
  THEN
    RAISE EXCEPTION 'No confirmed one-match TEST recognition for this terminal' USING ERRCODE='P0001';
  END IF;

  IF r.continuous_authorization_id IS NOT NULL THEN RAISE EXCEPTION 'Continuous TEST token requires continuous endpoint' USING ERRCODE='P0001'; END IF;
  -- Replays never produce a second attendance action, including after a timeout.
  IF r.attendance_consumed_at IS NOT NULL THEN
    RETURN QUERY SELECT 'duplicate_ignored'::text, pe.employee_id,
      NULL::uuid, r.attendance_punch_event_id, pe.gym_id
    FROM public.bgm_staff_punch_events pe
    WHERE pe.id = r.attendance_punch_event_id;
    RETURN;
  END IF;

  -- The server time is authoritative. Expired recognition evidence cannot become a punch.
  IF r.completed_at > now() OR r.completed_at < now() - interval '90 seconds' THEN
    RAISE EXCEPTION 'TEST recognition confirmation expired' USING ERRCODE='P0001';
  END IF;

  SELECT t.gym_id INTO v_gym_id
    FROM public.bgm_staff_terminals t
    JOIN public.bgm_gyms g ON g.id = t.gym_id
   WHERE t.id = p_terminal_id AND t.active = true AND g.status = 'active' AND g.hu20_punch_clock_enabled IS TRUE FOR SHARE OF g;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Inactive TEST terminal or gym' USING ERRCODE='P0001';
  END IF;

  -- Revalidate revocation at the moment of the punch; lock the biometric row
  -- so a concurrent revocation cannot erase authorization mid-transaction.
  SELECT b.employee_id, (e.id_number LIKE 'HU20-TEST-%') INTO v_employee_id,v_fictional
    FROM public.bgm_staff_biometrics b
    JOIN public.bgm_staff_employees e ON e.id = b.employee_id
   WHERE b.id = r.matched_biometric_id
     AND b.active = true AND b.status = 'enrolled'
     AND b.adapter_key = 'secugen-hu20-ansi378-v1'
     AND b.encrypted_template IS NOT NULL AND e.active = true
     AND (e.id_number LIKE 'HU20-TEST-%' OR
       EXISTS (SELECT 1 FROM public.bgm_hu20_real_staff_pilot p
         WHERE p.employee_id=e.id AND p.enabled IS TRUE FOR SHARE))
   FOR SHARE OF b;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Fictional TEST biometric revoked, unknown or inactive' USING ERRCODE='P0001';
  END IF;

  -- This RPC already serializes employee state, debounces rapid scans,
  -- attributes the gym to the registered terminal, and snapshots payroll.
  SELECT * INTO v_punch FROM public.bgm_staff_record_punch(
    v_employee_id, (CASE WHEN v_fictional THEN 'hu20-test:' ELSE 'hu20-pilot:' END) || r.id::text, now(),
    'terminal', p_terminal_id, NULL, NULL, NULL
  );
  IF NOT FOUND OR v_punch.outcome NOT IN ('clocked_in','clocked_out','duplicate_ignored')
     OR v_punch.result_punch_event_id IS NULL THEN
    RAISE EXCEPTION 'Fictional TEST attendance transition was rejected' USING ERRCODE='P0001';
  END IF;

  UPDATE public.bgm_hu20_recognition_tests
    SET attendance_consumed_at = now(), attendance_outcome = v_punch.outcome,
        attendance_punch_event_id = v_punch.result_punch_event_id
   WHERE id = r.id AND attendance_consumed_at IS NULL;

  INSERT INTO public.bgm_audit_log
    (system_user_id, action_key, entity_type, entity_id, after_data)
  VALUES
    (r.initiated_by_system_user_id, (CASE WHEN v_fictional THEN 'staff.hu20.attendance.recorded.test'
       ELSE 'staff.hu20.attendance.recorded.real_pilot.test' END),
     'staff_hu20_recognition_test', r.id::text,
     pg_catalog.jsonb_build_object(
       'terminalId',p_terminal_id,'employeeId',v_employee_id,
       'outcome',v_punch.outcome,'punchEventId',v_punch.result_punch_event_id,
       'gymId',v_gym_id,'fictionalTestOnly',v_fictional,'realStaffPilot',NOT v_fictional));

  RETURN QUERY SELECT v_punch.outcome::text, v_employee_id, v_punch.result_session_id,
    v_punch.result_punch_event_id, v_gym_id;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.bgm_hu20_test_finish_recognition(p_test_id uuid, p_terminal_id uuid, p_result text, p_biometric_id uuid)
 RETURNS TABLE(test_id uuid, result text)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE r public.bgm_hu20_recognition_tests%ROWTYPE;
BEGIN
  IF p_result NOT IN ('one_match','no_match','ambiguous')
    OR (p_result='one_match' AND p_biometric_id IS NULL)
    OR (p_result<>'one_match' AND p_biometric_id IS NOT NULL) THEN
    RAISE EXCEPTION 'Invalid TEST recognition result' USING ERRCODE='22023';
  END IF;
  SELECT * INTO r FROM public.bgm_hu20_recognition_tests
    WHERE id=p_test_id FOR UPDATE;
  IF NOT FOUND OR r.terminal_id<>p_terminal_id
    OR r.status<>'claimed' OR r.expires_at<=now() THEN
    RAISE EXCEPTION 'TEST recognition expired or consumed' USING ERRCODE='P0001';
  END IF;
  IF r.continuous_authorization_id IS NOT NULL THEN RAISE EXCEPTION 'Continuous TEST token requires continuous endpoint' USING ERRCODE='P0001'; END IF;
  IF p_result='one_match' AND NOT EXISTS (
    SELECT 1 FROM public.bgm_staff_biometrics b
    JOIN public.bgm_staff_employees e ON e.id=b.employee_id
    WHERE b.id=p_biometric_id AND b.active=true AND b.status='enrolled'
      AND b.adapter_key='secugen-hu20-ansi378-v1' AND b.encrypted_template IS NOT NULL
      AND e.active=true AND e.id_number LIKE 'HU20-TEST-%'
  ) THEN
    RAISE EXCEPTION 'Fingerprint was revoked or is no longer authorised'
      USING ERRCODE='P0001';
  END IF;
  UPDATE public.bgm_hu20_recognition_tests
    SET status='completed',completed_at=now(),result=p_result,
      matched_biometric_id=p_biometric_id WHERE id=r.id;
  INSERT INTO public.bgm_audit_log
    (system_user_id,action_key,entity_type,entity_id,after_data)
  VALUES
    (r.initiated_by_system_user_id,'staff.hu20.recognition.finished.test',
     'staff_hu20_recognition_test',r.id::text,
     pg_catalog.jsonb_build_object('terminalId',p_terminal_id,'result',p_result,
       'matchedBiometricId',p_biometric_id,'testOnly',true,'attendanceEnabled',false));
  RETURN QUERY SELECT r.id,p_result;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.bgm_hu20_test_continuous_finish_recognition(p_test_id uuid, p_terminal_id uuid, p_result text, p_biometric_id uuid)
 RETURNS TABLE(test_id uuid, result text)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE r public.bgm_hu20_recognition_tests%ROWTYPE;
BEGIN
  IF p_result NOT IN ('one_match','no_match','ambiguous')
    OR (p_result='one_match' AND p_biometric_id IS NULL)
    OR (p_result<>'one_match' AND p_biometric_id IS NOT NULL) THEN
    RAISE EXCEPTION 'Invalid TEST recognition result' USING ERRCODE='22023';
  END IF;
  SELECT * INTO r FROM public.bgm_hu20_recognition_tests
    WHERE id=p_test_id FOR UPDATE;
  IF NOT FOUND OR r.terminal_id<>p_terminal_id
    OR r.status<>'claimed' OR r.expires_at<=now() THEN
    RAISE EXCEPTION 'TEST recognition expired or consumed' USING ERRCODE='P0001';
  END IF;
  PERFORM public.bgm_hu20_test_lock_continuous_authorization(p_terminal_id,r.continuous_authorization_id);
  IF p_result='one_match' AND NOT EXISTS (
    SELECT 1 FROM public.bgm_staff_biometrics b
    JOIN public.bgm_staff_employees e ON e.id=b.employee_id
    WHERE b.id=p_biometric_id AND b.active=true AND b.status='enrolled'
      AND b.adapter_key='secugen-hu20-ansi378-v1' AND b.encrypted_template IS NOT NULL
      AND e.active=true AND e.id_number LIKE 'HU20-TEST-%'
  ) THEN
    RAISE EXCEPTION 'Fingerprint was revoked or is no longer authorised'
      USING ERRCODE='P0001';
  END IF;
  UPDATE public.bgm_hu20_recognition_tests
    SET status='completed',completed_at=now(),result=p_result,
      matched_biometric_id=p_biometric_id WHERE id=r.id;
  INSERT INTO public.bgm_audit_log
    (system_user_id,action_key,entity_type,entity_id,after_data)
  VALUES
    (r.initiated_by_system_user_id,'staff.hu20.recognition.finished.test',
     'staff_hu20_recognition_test',r.id::text,
     pg_catalog.jsonb_build_object('terminalId',p_terminal_id,'result',p_result,
       'matchedBiometricId',p_biometric_id,'testOnly',true,'attendanceEnabled',false));
  RETURN QUERY SELECT r.id,p_result;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.bgm_hu20_test_record_attendance(p_test_id uuid, p_terminal_id uuid)
 RETURNS TABLE(outcome text, result_employee_id uuid, result_session_id uuid, result_punch_event_id uuid, result_gym_id text)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  r public.bgm_hu20_recognition_tests%ROWTYPE;
  v_employee_id uuid;
  v_gym_id text;
  v_punch record;
BEGIN
  IF p_test_id IS NULL OR p_terminal_id IS NULL THEN
    RAISE EXCEPTION 'Invalid fictional TEST attendance request' USING ERRCODE='P0001';
  END IF;

  -- Lock the recognition token first so concurrent submissions cannot flip IN/OUT twice.
  SELECT * INTO r FROM public.bgm_hu20_recognition_tests
   WHERE id = p_test_id FOR UPDATE;
  IF NOT FOUND OR r.terminal_id <> p_terminal_id
     OR r.status <> 'completed' OR r.result <> 'one_match'
     OR r.matched_biometric_id IS NULL OR r.completed_at IS NULL
  THEN
    RAISE EXCEPTION 'No confirmed one-match TEST recognition for this terminal' USING ERRCODE='P0001';
  END IF;

  IF r.continuous_authorization_id IS NOT NULL THEN RAISE EXCEPTION 'Continuous TEST token requires continuous endpoint' USING ERRCODE='P0001'; END IF;
  -- Replays never produce a second attendance action, including after a timeout.
  IF r.attendance_consumed_at IS NOT NULL THEN
    RETURN QUERY SELECT 'duplicate_ignored'::text, pe.employee_id,
      NULL::uuid, r.attendance_punch_event_id, pe.gym_id
    FROM public.bgm_staff_punch_events pe
    WHERE pe.id = r.attendance_punch_event_id;
    RETURN;
  END IF;

  -- The server time is authoritative. Expired recognition evidence cannot become a punch.
  IF r.completed_at > now() OR r.completed_at < now() - interval '90 seconds' THEN
    RAISE EXCEPTION 'TEST recognition confirmation expired' USING ERRCODE='P0001';
  END IF;

  SELECT t.gym_id INTO v_gym_id
    FROM public.bgm_staff_terminals t
    JOIN public.bgm_gyms g ON g.id = t.gym_id
   WHERE t.id = p_terminal_id AND t.active = true AND g.status = 'active' AND g.hu20_punch_clock_enabled IS TRUE FOR SHARE OF g;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Inactive TEST terminal or gym' USING ERRCODE='P0001';
  END IF;

  -- Revalidate revocation at the moment of the punch; lock the biometric row
  -- so a concurrent revocation cannot erase authorization mid-transaction.
  SELECT b.employee_id INTO v_employee_id
    FROM public.bgm_staff_biometrics b
    JOIN public.bgm_staff_employees e ON e.id = b.employee_id
   WHERE b.id = r.matched_biometric_id
     AND b.active = true AND b.status = 'enrolled'
     AND b.adapter_key = 'secugen-hu20-ansi378-v1'
     AND b.encrypted_template IS NOT NULL AND e.active = true
     AND e.id_number LIKE 'HU20-TEST-%'
   FOR SHARE OF b;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Fictional TEST biometric revoked, unknown or inactive' USING ERRCODE='P0001';
  END IF;

  -- This RPC already serializes employee state, debounces rapid scans,
  -- attributes the gym to the registered terminal, and snapshots payroll.
  SELECT * INTO v_punch FROM public.bgm_staff_record_punch(
    v_employee_id, 'hu20-test:' || r.id::text, now(),
    'terminal', p_terminal_id, NULL, NULL, NULL
  );
  IF NOT FOUND OR v_punch.outcome NOT IN ('clocked_in','clocked_out','duplicate_ignored')
     OR v_punch.result_punch_event_id IS NULL THEN
    RAISE EXCEPTION 'Fictional TEST attendance transition was rejected' USING ERRCODE='P0001';
  END IF;

  UPDATE public.bgm_hu20_recognition_tests
    SET attendance_consumed_at = now(), attendance_outcome = v_punch.outcome,
        attendance_punch_event_id = v_punch.result_punch_event_id
   WHERE id = r.id AND attendance_consumed_at IS NULL;

  INSERT INTO public.bgm_audit_log
    (system_user_id, action_key, entity_type, entity_id, after_data)
  VALUES
    (r.initiated_by_system_user_id, 'staff.hu20.attendance.recorded.test',
     'staff_hu20_recognition_test', r.id::text,
     pg_catalog.jsonb_build_object(
       'terminalId',p_terminal_id,'employeeId',v_employee_id,
       'outcome',v_punch.outcome,'punchEventId',v_punch.result_punch_event_id,
       'gymId',v_gym_id,'fictionalTestOnly',true));

  RETURN QUERY SELECT v_punch.outcome::text, v_employee_id, v_punch.result_session_id,
    v_punch.result_punch_event_id, v_gym_id;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.bgm_hu20_test_continuous_record_attendance(p_test_id uuid, p_terminal_id uuid)
 RETURNS TABLE(outcome text, result_employee_id uuid, result_session_id uuid, result_punch_event_id uuid, result_gym_id text)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  r public.bgm_hu20_recognition_tests%ROWTYPE;
  v_employee_id uuid;
  v_gym_id text;
  v_punch record;
BEGIN
  IF p_test_id IS NULL OR p_terminal_id IS NULL THEN
    RAISE EXCEPTION 'Invalid fictional TEST attendance request' USING ERRCODE='P0001';
  END IF;

  -- Lock the recognition token first so concurrent submissions cannot flip IN/OUT twice.
  SELECT * INTO r FROM public.bgm_hu20_recognition_tests
   WHERE id = p_test_id FOR UPDATE;
  IF NOT FOUND OR r.terminal_id <> p_terminal_id
     OR r.status <> 'completed' OR r.result <> 'one_match'
     OR r.matched_biometric_id IS NULL OR r.completed_at IS NULL
  THEN
    RAISE EXCEPTION 'No confirmed one-match TEST recognition for this terminal' USING ERRCODE='P0001';
  END IF;

  PERFORM public.bgm_hu20_test_lock_continuous_authorization(p_terminal_id,r.continuous_authorization_id);
  -- Replays never produce a second attendance action, including after a timeout.
  IF r.attendance_consumed_at IS NOT NULL THEN
    RETURN QUERY SELECT 'duplicate_ignored'::text, pe.employee_id,
      NULL::uuid, r.attendance_punch_event_id, pe.gym_id
    FROM public.bgm_staff_punch_events pe
    WHERE pe.id = r.attendance_punch_event_id;
    RETURN;
  END IF;

  -- The server time is authoritative. Expired recognition evidence cannot become a punch.
  IF r.completed_at > now() OR r.completed_at < now() - interval '90 seconds' THEN
    RAISE EXCEPTION 'TEST recognition confirmation expired' USING ERRCODE='P0001';
  END IF;

  SELECT t.gym_id INTO v_gym_id
    FROM public.bgm_staff_terminals t
    JOIN public.bgm_gyms g ON g.id = t.gym_id
   WHERE t.id = p_terminal_id AND t.active = true AND g.status = 'active' AND g.hu20_punch_clock_enabled IS TRUE FOR SHARE OF g;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Inactive TEST terminal or gym' USING ERRCODE='P0001';
  END IF;

  -- Revalidate revocation at the moment of the punch; lock the biometric row
  -- so a concurrent revocation cannot erase authorization mid-transaction.
  SELECT b.employee_id INTO v_employee_id
    FROM public.bgm_staff_biometrics b
    JOIN public.bgm_staff_employees e ON e.id = b.employee_id
   WHERE b.id = r.matched_biometric_id
     AND b.active = true AND b.status = 'enrolled'
     AND b.adapter_key = 'secugen-hu20-ansi378-v1'
     AND b.encrypted_template IS NOT NULL AND e.active = true
     AND e.id_number LIKE 'HU20-TEST-%'
   FOR SHARE OF b;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Fictional TEST biometric revoked, unknown or inactive' USING ERRCODE='P0001';
  END IF;

  -- This RPC already serializes employee state, debounces rapid scans,
  -- attributes the gym to the registered terminal, and snapshots payroll.
  SELECT * INTO v_punch FROM public.bgm_staff_record_punch(
    v_employee_id, 'hu20-test:' || r.id::text, now(),
    'terminal', p_terminal_id, NULL, NULL, NULL
  );
  IF NOT FOUND OR v_punch.outcome NOT IN ('clocked_in','clocked_out','duplicate_ignored')
     OR v_punch.result_punch_event_id IS NULL THEN
    RAISE EXCEPTION 'Fictional TEST attendance transition was rejected' USING ERRCODE='P0001';
  END IF;

  UPDATE public.bgm_hu20_recognition_tests
    SET attendance_consumed_at = now(), attendance_outcome = v_punch.outcome,
        attendance_punch_event_id = v_punch.result_punch_event_id
   WHERE id = r.id AND attendance_consumed_at IS NULL;

  INSERT INTO public.bgm_audit_log
    (system_user_id, action_key, entity_type, entity_id, after_data)
  VALUES
    (r.initiated_by_system_user_id, 'staff.hu20.attendance.recorded.test',
     'staff_hu20_recognition_test', r.id::text,
     pg_catalog.jsonb_build_object(
       'terminalId',p_terminal_id,'employeeId',v_employee_id,
       'outcome',v_punch.outcome,'punchEventId',v_punch.result_punch_event_id,
       'gymId',v_gym_id,'fictionalTestOnly',true));

  RETURN QUERY SELECT v_punch.outcome::text, v_employee_id, v_punch.result_session_id,
    v_punch.result_punch_event_id, v_gym_id;
END;
$function$
;
revoke all on function public.bgm_hu20_test_lock_continuous_authorization(uuid,uuid) from public,anon,authenticated;
grant execute on function public.bgm_hu20_test_lock_continuous_authorization(uuid,uuid) to service_role;
revoke all on function public.bgm_hu20_test_claim_continuous_recognition(uuid,uuid) from public,anon,authenticated;
grant execute on function public.bgm_hu20_test_claim_continuous_recognition(uuid,uuid) to service_role;
revoke all on function public.bgm_hu20_test_continuous_finish_recognition(uuid,uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.bgm_hu20_test_continuous_finish_recognition(uuid,uuid,text,uuid) to service_role;
revoke all on function public.bgm_hu20_test_continuous_record_attendance(uuid,uuid) from public,anon,authenticated;
grant execute on function public.bgm_hu20_test_continuous_record_attendance(uuid,uuid) to service_role;

