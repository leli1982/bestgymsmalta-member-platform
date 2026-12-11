CREATE OR REPLACE FUNCTION public.bgm_hu20_test_claim_kiosk_recognition(p_terminal_id uuid)
 RETURNS TABLE(test_id uuid, valid_until timestamp with time zone)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
 v_window public.bgm_hu20_test_kiosk_windows%ROWTYPE;
 v_id uuid;
 v_until timestamptz;
BEGIN
 IF p_terminal_id IS NULL THEN
  RAISE EXCEPTION 'Invalid TEST terminal' USING ERRCODE='P0001';
 END IF;
 PERFORM 1 FROM public.bgm_staff_terminals t WHERE t.id=p_terminal_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM public.bgm_hu20_test_continuous_authorizations a WHERE a.terminal_id=p_terminal_id AND a.revoked_at IS NULL) THEN
  RAISE EXCEPTION 'Stop continuous TEST authorization first' USING ERRCODE='P0001';
 END IF;
 SELECT * INTO v_window FROM public.bgm_hu20_test_kiosk_windows
 WHERE terminal_id=p_terminal_id AND status='active'
 FOR UPDATE;
 IF NOT FOUND OR v_window.expires_at<=now() OR v_window.scans_used>=v_window.max_scans THEN
  RAISE EXCEPTION 'No active fictional TEST kiosk window' USING ERRCODE='P0001';
 END IF;
 IF NOT EXISTS(
  SELECT 1 FROM public.bgm_staff_terminals t JOIN public.bgm_gyms g ON g.id=t.gym_id
  WHERE t.id=p_terminal_id AND t.active=true AND g.status='active'
 ) THEN
  RAISE EXCEPTION 'Inactive terminal or gym' USING ERRCODE='P0001';
 END IF;
 IF EXISTS (
  SELECT 1 FROM public.bgm_hu20_recognition_tests r
  WHERE r.terminal_id=p_terminal_id AND r.status='claimed' AND r.expires_at>now()
 ) THEN
  RAISE EXCEPTION 'Another recognition is still active' USING ERRCODE='P0002';
 END IF;
 IF v_window.last_claim_at IS NOT NULL AND
    v_window.last_claim_at > now() - interval '5 seconds' THEN
  RAISE EXCEPTION 'TEST kiosk scan cooldown' USING ERRCODE='P0002';
 END IF;
 v_until=least(v_window.expires_at,now()+interval '70 seconds');
 IF v_until<=now() THEN
  RAISE EXCEPTION 'TEST kiosk window expired' USING ERRCODE='P0001';
 END IF;
 UPDATE public.bgm_hu20_test_kiosk_windows
 SET scans_used=scans_used+1,last_claim_at=now()
 WHERE id=v_window.id AND status='active' AND scans_used<max_scans;
 IF NOT FOUND THEN RAISE EXCEPTION 'TEST kiosk scan limit reached' USING ERRCODE='P0001'; END IF;
 INSERT INTO public.bgm_hu20_recognition_tests (
  terminal_id,initiated_by_system_user_id,status,claimed_at,expires_at,kiosk_window_id
 ) VALUES (
  p_terminal_id,v_window.initiated_by_system_user_id,'claimed',now(),v_until,v_window.id
 ) RETURNING id INTO v_id;
 INSERT INTO public.bgm_audit_log(system_user_id,action_key,entity_type,entity_id,after_data)
 VALUES (
  v_window.initiated_by_system_user_id,'staff.hu20.kiosk.claim.test',
  'staff_hu20_recognition_test',v_id::text,
  pg_catalog.jsonb_build_object('terminalId',p_terminal_id,'windowId',v_window.id,
   'expiresAt',v_until,'fictionalTestOnly',true)
 );
 RETURN QUERY SELECT v_id,v_until;
END;
$function$
;
CREATE OR REPLACE FUNCTION public.bgm_hu20_test_claim_recognition(p_terminal_id uuid)
 RETURNS TABLE(test_id uuid, valid_until timestamp with time zone)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE r public.bgm_hu20_recognition_tests%ROWTYPE;
DECLARE until_at timestamptz;
BEGIN
 PERFORM 1 FROM public.bgm_staff_terminals t WHERE t.id=p_terminal_id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM public.bgm_hu20_test_continuous_authorizations a WHERE a.terminal_id=p_terminal_id AND a.revoked_at IS NULL) THEN
  RAISE EXCEPTION 'Stop continuous TEST authorization first' USING ERRCODE='P0001';
 END IF;
  SELECT * INTO r FROM public.bgm_hu20_recognition_tests
    WHERE terminal_id=p_terminal_id AND status='pending'
    ORDER BY created_at LIMIT 1 FOR UPDATE;
  IF NOT FOUND OR r.expires_at<=now() THEN
    RAISE EXCEPTION 'No active TEST recognition authorization' USING ERRCODE='P0001';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.bgm_staff_terminals t
    JOIN public.bgm_gyms g ON g.id=t.gym_id
    WHERE t.id=p_terminal_id AND t.active=true AND g.status='active'
  ) THEN
    RAISE EXCEPTION 'Inactive TEST terminal or gym' USING ERRCODE='P0001';
  END IF;
  until_at=least(r.expires_at,now()+interval '2 minutes');
  UPDATE public.bgm_hu20_recognition_tests
    SET status='claimed',claimed_at=now(),expires_at=until_at WHERE id=r.id;
  INSERT INTO public.bgm_audit_log
    (system_user_id,action_key,entity_type,entity_id,after_data)
  VALUES
    (r.initiated_by_system_user_id,'staff.hu20.recognition.claimed.test',
     'staff_hu20_recognition_test',r.id::text,
     pg_catalog.jsonb_build_object('terminalId',p_terminal_id,'expiresAt',until_at,'testOnly',true));
  RETURN QUERY SELECT r.id,until_at;
END;
$function$
;

