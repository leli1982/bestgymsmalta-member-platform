-- TEST ONLY. Keep off production main.
-- TEST ONLY: require session-bound roster references; retire old preview compatibility.
do $guard$
begin
 if exists(select 1 from public.bgm_hu20_test_continuous_authorizations where revoked_at is null)
 or exists(select 1 from public.bgm_hu20_recognition_tests where status='claimed' and expires_at>now() and continuous_authorization_id is not null) then
 raise exception 'Stop continuous TEST and release pending claims before updating';
 end if;
end $guard$;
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
  -- All continuous TEST clients must use the current roster-binding protocol.
  IF r.issued_match_aliases IS NULL THEN
    RAISE EXCEPTION 'TEST recognition requires a bound roster; update the TEST client' USING ERRCODE='P0001';
  END IF;
  IF p_result='one_match' THEN
    IF NOT (r.issued_match_aliases ? p_biometric_id::text) THEN
      RAISE EXCEPTION 'TEST match reference not issued for this recognition' USING ERRCODE='P0001';
    END IF;
    p_biometric_id := (r.issued_match_aliases ->> p_biometric_id::text)::uuid;
  END IF;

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
$function$;
