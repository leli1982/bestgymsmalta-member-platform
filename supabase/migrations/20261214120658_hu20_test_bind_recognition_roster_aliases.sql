-- TEST ONLY. Requires review before any production adaptation.
-- Isolated fictional TEST only. Do not apply to LIVE.
alter table public.bgm_hu20_recognition_tests add column issued_match_aliases jsonb;
alter table public.bgm_hu20_recognition_tests add constraint bgm_hu20_issued_aliases_object check (issued_match_aliases is null or jsonb_typeof(issued_match_aliases)='object');
create function public.bgm_hu20_test_bind_continuous_roster(p_terminal_id uuid,p_test_id uuid,p_credential_ids uuid[])
returns jsonb language plpgsql security invoker set search_path='' as $fn$
declare r public.bgm_hu20_recognition_tests%rowtype; v_id uuid; v_alias uuid; v_map jsonb:='{}'::jsonb;
begin
 if p_credential_ids is null or cardinality(p_credential_ids)>8 or array_position(p_credential_ids,null::uuid) is not null or (select count(distinct x) from unnest(p_credential_ids) x)<>cardinality(p_credential_ids) then
  raise exception 'Invalid TEST roster' using errcode='P0001'; end if;
 select * into r from public.bgm_hu20_recognition_tests where id=p_test_id for update;
 if not found or r.terminal_id is distinct from p_terminal_id or r.continuous_authorization_id is null or r.kiosk_window_id is not null or r.status<>'claimed' or r.expires_at<=clock_timestamp() or r.issued_match_aliases is not null then
  raise exception 'TEST claim unavailable or already bound' using errcode='P0001'; end if;
 perform public.bgm_hu20_test_lock_continuous_authorization(p_terminal_id,r.continuous_authorization_id);
 foreach v_id in array p_credential_ids loop
   if not exists(select 1 from public.bgm_staff_biometrics b join public.bgm_staff_employees e on e.id=b.employee_id
     where b.id=v_id and b.active and b.status='enrolled' and b.adapter_key='secugen-hu20-ansi378-v1' and b.encrypted_template is not null and e.active and e.id_number like 'HU20-TEST-%') then
    raise exception 'TEST roster credential unavailable' using errcode='P0001'; end if;
   v_alias:=gen_random_uuid();
   v_map:=v_map || jsonb_build_object(v_alias::text,v_id::text);
 end loop;
 update public.bgm_hu20_recognition_tests set issued_match_aliases=v_map where id=r.id;
 update public.bgm_hu20_recognition_tests set issued_match_aliases=null where terminal_id=p_terminal_id and id<>r.id and expires_at<=clock_timestamp() and issued_match_aliases is not null;
 return v_map;
end $fn$;
revoke all on function public.bgm_hu20_test_bind_continuous_roster(uuid,uuid,uuid[]) from public,anon,authenticated;
grant execute on function public.bgm_hu20_test_bind_continuous_roster(uuid,uuid,uuid[]) to service_role;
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
  -- New preview issues a random match alias for each template in this attempt.
  -- Unbound historical TEST clients retain their original fictional-only path.
  IF p_result='one_match' AND r.issued_match_aliases IS NOT NULL THEN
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
create function public.bgm_hu20_test_clear_issued_aliases() returns trigger language plpgsql security invoker set search_path='' as $fn$
begin
 if new.status<>'claimed' then new.issued_match_aliases:=null; end if;
 return new;
end $fn$;
revoke all on function public.bgm_hu20_test_clear_issued_aliases() from public,anon,authenticated;
grant execute on function public.bgm_hu20_test_clear_issued_aliases() to service_role;
create trigger bgm_hu20_clear_issued_aliases before update on public.bgm_hu20_recognition_tests for each row execute function public.bgm_hu20_test_clear_issued_aliases();
