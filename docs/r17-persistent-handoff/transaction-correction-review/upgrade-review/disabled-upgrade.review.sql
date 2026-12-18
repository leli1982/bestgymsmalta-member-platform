-- SOURCE REVIEW ONLY. NOT A DEPLOYMENT OR INSTALLED MIGRATION.
-- Do not run against LIVE or operational TEST. Independent PG17 isolated review required.
-- Fails closed if any observed starting state has changed. No protected row values are read or copied.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='30s';
LOCK TABLE bgm_hu20_encrypted_review.control IN ACCESS EXCLUSIVE MODE;
LOCK TABLE bgm_hu20_encrypted_review.recognitions, bgm_hu20_encrypted_review.aliases IN ACCESS EXCLUSIVE MODE;
DO $guard$
BEGIN
  IF NOT (SELECT count(*)=1 AND coalesce(bool_and(NOT enabled),false) FROM bgm_hu20_encrypted_review.control)
  OR EXISTS (SELECT 1 FROM bgm_hu20_encrypted_review.recognitions)
  OR EXISTS (SELECT 1 FROM bgm_hu20_encrypted_review.aliases)
  THEN RAISE EXCEPTION 'Review upgrade refused: gate or state not safe'; END IF;

  IF (SELECT count(*) FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='bgm_hu20_encrypted_review' AND c.relkind='r')<>6
  OR (SELECT count(*) FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='bgm_hu20_encrypted_review' AND c.relkind='r' AND c.relrowsecurity)<>6
  OR EXISTS (SELECT 1 FROM pg_catalog.pg_policy p JOIN pg_catalog.pg_class c ON c.oid=p.polrelid JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='bgm_hu20_encrypted_review')
  THEN RAISE EXCEPTION 'Review schema protection drift'; END IF;

  IF (SELECT count(*) FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='bgm_hu20_encrypted_review')<>17
  OR EXISTS (
    WITH expected(name, argc, body_sha256) AS (VALUES
      ('admin', 1, 'a014176d3b4dc90b7580a7ef1f80bd2932303c4e4f7e8e1137dff01ab70a6ba6'),
      ('approve_enrollment', 3, '9a2d3a2370dbc01f13197a38e4ef3b9c8f0eb89fd7fd98d6bd3353f533571154'),
      ('assert_launch', 3, '11baa8ec3e866e2a14a237ac7a89bffbded9bfb4aa892f6a897e2cd4dc47eea4'),
      ('begin_recognition', 3, 'a8a2640f279697f5b0a48da234fb711f75c2800391deaad993738a809dc83b01'),
      ('complete_recognition', 5, 'eade55b6a8d74f1195f5393e7dd3c4695de618cd641d0e9559ddb334d5c9af24'),
      ('consume_launch', 3, 'ba594020bd94ffc98ecf21d8b01e482fc0a20ace0a3ff56c07f46190da1ca2be'),
      ('enrollment_context', 3, '69e5b4e7f67df7328e9c8ed51e2a9d1cbca32426a13df7ce0b4e9fb733b4c6e9'),
      ('fixture', 1, 'b25aae3a7efb5396d3fc12fdc452c937fc50151f6bd851209132e7426e2a06c6'),
      ('gate', 0, 'd8ffd7b414bda51a17ee17a97fcc981a2346d456499ce7c6fdbe0fcb88db9c4b'),
      ('issue_enrollment', 4, '6e6f651310e26b908ef4ecfdba266a574b829fb04618de16344942decda85c4b'),
      ('issue_launch', 2, '4783a60762f709450ab2ccc0ecf1d81066ddab302dc4c191aebd75ae9ab805b9'),
      ('roster_digest', 2, '332f7dee2ffbc0d90496f95f1c30e4f5b2fa1aefb1580464d3cb79e63b5226b7'),
      ('staff', 1, 'f9271f796ffdf47177fc64f83f67f2cf2ee2956d46d05aa6df83d5b3fe05356f'),
      ('submit_enrollment', 7, 'c148f8e05b1332e5edb551e736938df06dbd2dde3b57dea6cf7d4dc6d3bafd40'),
      ('terminal', 2, '5f68229dd3efd8ea3ff472a9f66da07b6693592652b0d85108e9afa5667b196c'),
      ('valid_envelope', 1, '482bc52fc4cd19b9b37ee0af0dfa8038d7c8c94b9689688335dd98ff4239d891'),
      ('withdraw', 2, 'a691a250af5c64472aab458184e376db8e19adf3a19b2ccd15846504385fedb3')
    ), actual AS (
      SELECT p.proname::text AS name, p.pronargs::integer AS argc,
        pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(p.prosrc,'UTF8')),'hex') AS body_sha256,
        p.prosecdef, p.proconfig
      FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
      WHERE n.nspname='bgm_hu20_encrypted_review'
    )
    SELECT 1 FROM expected e FULL JOIN actual a USING(name,argc)
    WHERE e.body_sha256 IS DISTINCT FROM a.body_sha256
      OR a.prosecdef IS DISTINCT FROM false
      OR a.proconfig IS DISTINCT FROM ARRAY['search_path=pg_catalog']::text[]
  ) THEN RAISE EXCEPTION 'Review routine source or security mode drift'; END IF;

  IF (SELECT array_agg(a.attname::text||':'||pg_catalog.format_type(a.atttypid,a.atttypmod)||':'||a.attnotnull::text ORDER BY a.attnum)
      FROM pg_catalog.pg_attribute a WHERE a.attrelid=pg_catalog.to_regclass('bgm_hu20_encrypted_review.recognitions') AND a.attnum>0 AND NOT a.attisdropped)
      IS DISTINCT FROM ARRAY['id:uuid:true', 'launch_id:uuid:true', 'terminal_id:uuid:true', 'epoch:uuid:true', 'expires_at:timestamp with time zone:true', 'completed_at:timestamp with time zone:false', 'outcome:text:false', 'event_id:uuid:false']::text[]
  OR (SELECT count(*) FROM pg_catalog.pg_constraint WHERE conrelid=pg_catalog.to_regclass('bgm_hu20_encrypted_review.recognitions') AND contype='p')<>1
  OR (SELECT count(*) FROM pg_catalog.pg_constraint WHERE conrelid=pg_catalog.to_regclass('bgm_hu20_encrypted_review.recognitions') AND contype='f')<>1
  OR (SELECT count(*) FROM pg_catalog.pg_constraint WHERE conrelid=pg_catalog.to_regclass('bgm_hu20_encrypted_review.recognitions') AND contype='c')<>1
  THEN RAISE EXCEPTION 'Review recognition table shape drift'; END IF;

  IF (SELECT count(*) FROM pg_catalog.pg_roles WHERE rolname IN ('anon','authenticated','service_role'))<>3
  OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_roles r CROSS JOIN pg_catalog.pg_namespace n
    WHERE r.rolname IN ('anon','authenticated','service_role') AND n.nspname='bgm_hu20_encrypted_review'
    AND (pg_catalog.has_schema_privilege(r.oid,n.oid,'USAGE') OR pg_catalog.has_schema_privilege(r.oid,n.oid,'CREATE')
      OR EXISTS (SELECT 1 FROM pg_catalog.pg_proc p WHERE p.pronamespace=n.oid AND pg_catalog.has_function_privilege(r.oid,p.oid,'EXECUTE'))
      OR EXISTS (SELECT 1 FROM pg_catalog.pg_class c WHERE c.relnamespace=n.oid AND c.relkind='r'
          AND (pg_catalog.has_table_privilege(r.oid,c.oid,'SELECT') OR pg_catalog.has_table_privilege(r.oid,c.oid,'INSERT')
          OR pg_catalog.has_table_privilege(r.oid,c.oid,'UPDATE') OR pg_catalog.has_table_privilege(r.oid,c.oid,'DELETE'))))
  ) THEN RAISE EXCEPTION 'Review application privilege drift'; END IF;
END;
$guard$;

-- The guard requires both state tables to be empty and the gate stopped.
ALTER TABLE bgm_hu20_encrypted_review.recognitions
 ADD COLUMN issued_at timestamptz NOT NULL,
 ADD COLUMN session_id uuid,
 ADD CONSTRAINT recognitions_issued_window_check CHECK (expires_at>issued_at AND expires_at<=issued_at+interval '60 seconds');

create or replace function bgm_hu20_encrypted_review.begin_recognition(p_terminal uuid,p_hash text,p_launch uuid) returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; launch_deadline timestamptz; v_issued timestamptz; v_return timestamptz; deadline timestamptz; v_id uuid; roster jsonb;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 launch_deadline:=bgm_hu20_encrypted_review.assert_launch(p_terminal,p_hash,p_launch);
 v_issued:=date_trunc('milliseconds',clock_timestamp());
 deadline:=least(date_trunc('milliseconds',launch_deadline),v_issued+interval '60 seconds');
 if deadline<=v_issued then raise exception 'Recognition unavailable'; end if;
 if exists(select 1 from bgm_hu20_encrypted_review.recognitions r where r.terminal_id=p_terminal and r.completed_at is null and r.expires_at>clock_timestamp()) then raise exception 'Recognition already pending'; end if;
 update bgm_hu20_encrypted_review.recognitions r set completed_at=clock_timestamp(),outcome='expired' where r.terminal_id=p_terminal and r.completed_at is null;
 delete from bgm_hu20_encrypted_review.aliases a using bgm_hu20_encrypted_review.recognitions r where a.recognition_id=r.id and r.terminal_id=p_terminal and r.completed_at is not null;
 insert into bgm_hu20_encrypted_review.recognitions(launch_id,terminal_id,epoch,issued_at,expires_at) values(p_launch,p_terminal,v_epoch,v_issued,deadline) returning id into v_id;
 insert into bgm_hu20_encrypted_review.aliases(recognition_id,credential_id,employee_id,digest)
 select v_id,c.id,c.employee_id,c.digest from bgm_hu20_encrypted_review.credentials c
 join public.bgm_staff_employees e on e.id=c.employee_id join public.bgm_hu20_r16_test_employees w on w.employee_id=e.id
 where c.active and c.revoked_at is null and c.epoch=v_epoch and e.active and e.id_number like 'HU20-TEST-%'
 and bgm_hu20_encrypted_review.valid_envelope(c.payload)
 and c.digest=encode(sha256(convert_to(c.payload,'UTF8')),'hex') for share of c,e,w;
 if (select count(*) from bgm_hu20_encrypted_review.aliases a where a.recognition_id=v_id) not between 1 and 8 then raise exception 'Review roster unavailable'; end if;
 select jsonb_agg(jsonb_build_object('alias',a.alias,'employeeId',a.employee_id,'credentialId',a.credential_id,'templateDigest',a.digest,'templateFormat','ANSI378','encryptedTemplate',c.payload) order by a.alias)
 into roster from bgm_hu20_encrypted_review.aliases a join bgm_hu20_encrypted_review.credentials c on c.id=a.credential_id where a.recognition_id=v_id;
 v_return:=clock_timestamp(); if v_return<v_issued or v_return>=deadline then raise exception 'Recognition unavailable'; end if;
 return jsonb_build_object('recognitionId',v_id,'launchId',p_launch,'terminalId',p_terminal,'issuedAt',to_char(v_issued at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'expiresAt',to_char(deadline at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'rows',roster);
end $$;

create or replace function bgm_hu20_encrypted_review.complete_recognition(p_terminal uuid,p_hash text,p_recognition uuid,p_result text,p_alias uuid) returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; r bgm_hu20_encrypted_review.recognitions%rowtype; employee uuid; punch record; v_now timestamptz;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 if p_result is null or p_result not in ('one_match','no_match','ambiguous','cancelled') or (p_result='one_match')<>(p_alias is not null) then raise exception 'Invalid result'; end if;
 select q.* into r from bgm_hu20_encrypted_review.recognitions q where q.id=p_recognition and q.terminal_id=p_terminal and q.epoch=v_epoch for update;
 if not found or r.completed_at is not null or r.expires_at<=clock_timestamp() then raise exception 'Recognition unavailable'; end if;
 perform bgm_hu20_encrypted_review.assert_launch(p_terminal,p_hash,r.launch_id);
 if p_result<>'one_match' then
 v_now:=clock_timestamp(); if v_now<r.issued_at or v_now>=r.expires_at then raise exception 'Recognition expired'; end if;
 update bgm_hu20_encrypted_review.recognitions q set completed_at=v_now,outcome=p_result where q.id=r.id;
 delete from bgm_hu20_encrypted_review.aliases a where a.recognition_id=r.id;
 return jsonb_build_object('recognitionId',r.id,'launchId',r.launch_id,'terminalId',r.terminal_id,'outcome',p_result,'attendanceRecorded',false,'generatedOnly',true,'completedAt',to_char(v_now at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 end if;
 select a.employee_id into employee from bgm_hu20_encrypted_review.aliases a join bgm_hu20_encrypted_review.credentials c on c.id=a.credential_id and c.employee_id=a.employee_id
 where a.recognition_id=r.id and a.alias=p_alias and c.active and c.revoked_at is null and c.epoch=v_epoch and c.digest=a.digest
 and bgm_hu20_encrypted_review.valid_envelope(c.payload) and c.digest=encode(sha256(convert_to(c.payload,'UTF8')),'hex') for share of c;
 if not found then raise exception 'Match denied'; end if;
 perform bgm_hu20_encrypted_review.fixture(employee);
 v_now:=clock_timestamp(); if v_now<r.issued_at or v_now>=r.expires_at then raise exception 'Recognition expired'; end if;
 select * into strict punch from public.bgm_staff_record_punch(p_employee_id=>employee,p_event_key=>'hu20-encrypted-review:'||r.id::text,p_source_timestamp=>v_now,p_source=>'terminal',p_terminal_id=>p_terminal);
 if punch.outcome is null or punch.outcome not in ('clocked_in','clocked_out','duplicate_ignored') or punch.result_employee_id is distinct from employee
 or (punch.outcome<>'duplicate_ignored' and (punch.result_gym_id is distinct from 'bgm-talqroqq' or punch.result_punch_event_id is null or punch.result_session_id is null)) then raise exception 'Attendance unconfirmed'; end if;
 update bgm_hu20_encrypted_review.recognitions q set completed_at=v_now,outcome=punch.outcome,event_id=punch.result_punch_event_id,session_id=punch.result_session_id where q.id=r.id;
 delete from bgm_hu20_encrypted_review.aliases a where a.recognition_id=r.id;
 return jsonb_build_object('recognitionId',r.id,'launchId',r.launch_id,'terminalId',r.terminal_id,'outcome',punch.outcome,'attendanceRecorded',punch.outcome<>'duplicate_ignored','generatedOnly',true,'punchEventId',punch.result_punch_event_id,'sessionId',punch.result_session_id,'completedAt',to_char(v_now at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
end $$;

create function bgm_hu20_encrypted_review.reconcile_completion(p_terminal uuid,p_hash text,p_launch uuid,p_recognition uuid) returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; r bgm_hu20_encrypted_review.recognitions%rowtype; receipt jsonb;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 perform bgm_hu20_encrypted_review.assert_launch(p_terminal,p_hash,p_launch);
 select q.* into r from bgm_hu20_encrypted_review.recognitions q
 where q.id=p_recognition and q.launch_id=p_launch and q.terminal_id=p_terminal and q.epoch=v_epoch for share;
 if not found or r.completed_at is null or r.completed_at<r.issued_at or r.completed_at>=r.expires_at
 or r.outcome is null or r.outcome not in ('no_match','ambiguous','cancelled','clocked_in','clocked_out','duplicate_ignored')
 or (r.outcome in ('clocked_in','clocked_out') and (r.event_id is null or r.session_id is null))
 or (r.outcome in ('no_match','ambiguous','cancelled') and (r.event_id is not null or r.session_id is not null))
 then raise exception 'Recognition unavailable'; end if;
 receipt:=jsonb_build_object('recognitionId',r.id,'launchId',r.launch_id,'terminalId',r.terminal_id,'outcome',r.outcome,
 'attendanceRecorded',r.outcome in ('clocked_in','clocked_out'),'generatedOnly',true,
 'completedAt',to_char(r.completed_at at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
 if r.outcome in ('clocked_in','clocked_out','duplicate_ignored') then
 receipt:=receipt||jsonb_build_object('punchEventId',r.event_id,'sessionId',r.session_id);
 end if;
 return receipt;
end $$;

-- New routine must remain owner-only before the transaction can commit.
REVOKE ALL ON FUNCTION bgm_hu20_encrypted_review.reconcile_completion(uuid,text,uuid,uuid) FROM PUBLIC, anon, authenticated, service_role;
DO $guard$
BEGIN
  IF NOT (SELECT count(*)=1 AND coalesce(bool_and(NOT enabled),false) FROM bgm_hu20_encrypted_review.control)
  OR EXISTS (SELECT 1 FROM bgm_hu20_encrypted_review.recognitions)
  OR EXISTS (SELECT 1 FROM bgm_hu20_encrypted_review.aliases)
  THEN RAISE EXCEPTION 'Review upgrade refused: gate or state not safe'; END IF;

  IF (SELECT count(*) FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='bgm_hu20_encrypted_review' AND c.relkind='r')<>6
  OR (SELECT count(*) FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='bgm_hu20_encrypted_review' AND c.relkind='r' AND c.relrowsecurity)<>6
  OR EXISTS (SELECT 1 FROM pg_catalog.pg_policy p JOIN pg_catalog.pg_class c ON c.oid=p.polrelid JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='bgm_hu20_encrypted_review')
  THEN RAISE EXCEPTION 'Review schema protection drift'; END IF;

  IF (SELECT count(*) FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='bgm_hu20_encrypted_review')<>18
  OR EXISTS (
    WITH expected(name, argc, body_sha256) AS (VALUES
      ('admin', 1, 'a014176d3b4dc90b7580a7ef1f80bd2932303c4e4f7e8e1137dff01ab70a6ba6'),
      ('approve_enrollment', 3, '9a2d3a2370dbc01f13197a38e4ef3b9c8f0eb89fd7fd98d6bd3353f533571154'),
      ('assert_launch', 3, '11baa8ec3e866e2a14a237ac7a89bffbded9bfb4aa892f6a897e2cd4dc47eea4'),
      ('begin_recognition', 3, 'ffe8cc59a85bd8739d34eadab93820f35491d6b3a209b5e49f0ede2b7b316504'),
      ('complete_recognition', 5, 'a78dc36038077fa080ba588324209a1b13163206d475dc8b10ef98fa0f1bd13c'),
      ('consume_launch', 3, 'ba594020bd94ffc98ecf21d8b01e482fc0a20ace0a3ff56c07f46190da1ca2be'),
      ('enrollment_context', 3, '69e5b4e7f67df7328e9c8ed51e2a9d1cbca32426a13df7ce0b4e9fb733b4c6e9'),
      ('fixture', 1, 'b25aae3a7efb5396d3fc12fdc452c937fc50151f6bd851209132e7426e2a06c6'),
      ('gate', 0, 'd8ffd7b414bda51a17ee17a97fcc981a2346d456499ce7c6fdbe0fcb88db9c4b'),
      ('issue_enrollment', 4, '6e6f651310e26b908ef4ecfdba266a574b829fb04618de16344942decda85c4b'),
      ('issue_launch', 2, '4783a60762f709450ab2ccc0ecf1d81066ddab302dc4c191aebd75ae9ab805b9'),
      ('reconcile_completion', 4, 'a3d80d60846feda7377741510ebc451c89ad1656d455bcc139c800a076d02370'),
      ('roster_digest', 2, '332f7dee2ffbc0d90496f95f1c30e4f5b2fa1aefb1580464d3cb79e63b5226b7'),
      ('staff', 1, 'f9271f796ffdf47177fc64f83f67f2cf2ee2956d46d05aa6df83d5b3fe05356f'),
      ('submit_enrollment', 7, 'c148f8e05b1332e5edb551e736938df06dbd2dde3b57dea6cf7d4dc6d3bafd40'),
      ('terminal', 2, '5f68229dd3efd8ea3ff472a9f66da07b6693592652b0d85108e9afa5667b196c'),
      ('valid_envelope', 1, '482bc52fc4cd19b9b37ee0af0dfa8038d7c8c94b9689688335dd98ff4239d891'),
      ('withdraw', 2, 'a691a250af5c64472aab458184e376db8e19adf3a19b2ccd15846504385fedb3')
    ), actual AS (
      SELECT p.proname::text AS name, p.pronargs::integer AS argc,
        pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(p.prosrc,'UTF8')),'hex') AS body_sha256,
        p.prosecdef, p.proconfig
      FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
      WHERE n.nspname='bgm_hu20_encrypted_review'
    )
    SELECT 1 FROM expected e FULL JOIN actual a USING(name,argc)
    WHERE e.body_sha256 IS DISTINCT FROM a.body_sha256
      OR a.prosecdef IS DISTINCT FROM false
      OR a.proconfig IS DISTINCT FROM ARRAY['search_path=pg_catalog']::text[]
  ) THEN RAISE EXCEPTION 'Review routine source or security mode drift'; END IF;

  IF (SELECT array_agg(a.attname::text||':'||pg_catalog.format_type(a.atttypid,a.atttypmod)||':'||a.attnotnull::text ORDER BY a.attnum)
      FROM pg_catalog.pg_attribute a WHERE a.attrelid=pg_catalog.to_regclass('bgm_hu20_encrypted_review.recognitions') AND a.attnum>0 AND NOT a.attisdropped)
      IS DISTINCT FROM ARRAY['id:uuid:true', 'launch_id:uuid:true', 'terminal_id:uuid:true', 'epoch:uuid:true', 'expires_at:timestamp with time zone:true', 'completed_at:timestamp with time zone:false', 'outcome:text:false', 'event_id:uuid:false', 'issued_at:timestamp with time zone:true', 'session_id:uuid:false']::text[]
  OR (SELECT count(*) FROM pg_catalog.pg_constraint WHERE conrelid=pg_catalog.to_regclass('bgm_hu20_encrypted_review.recognitions') AND contype='p')<>1
  OR (SELECT count(*) FROM pg_catalog.pg_constraint WHERE conrelid=pg_catalog.to_regclass('bgm_hu20_encrypted_review.recognitions') AND contype='f')<>1
  OR (SELECT count(*) FROM pg_catalog.pg_constraint WHERE conrelid=pg_catalog.to_regclass('bgm_hu20_encrypted_review.recognitions') AND contype='c')<>2
  THEN RAISE EXCEPTION 'Review recognition table shape drift'; END IF;

  IF (SELECT count(*) FROM pg_catalog.pg_roles WHERE rolname IN ('anon','authenticated','service_role'))<>3
  OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_roles r CROSS JOIN pg_catalog.pg_namespace n
    WHERE r.rolname IN ('anon','authenticated','service_role') AND n.nspname='bgm_hu20_encrypted_review'
    AND (pg_catalog.has_schema_privilege(r.oid,n.oid,'USAGE') OR pg_catalog.has_schema_privilege(r.oid,n.oid,'CREATE')
      OR EXISTS (SELECT 1 FROM pg_catalog.pg_proc p WHERE p.pronamespace=n.oid AND pg_catalog.has_function_privilege(r.oid,p.oid,'EXECUTE'))
      OR EXISTS (SELECT 1 FROM pg_catalog.pg_class c WHERE c.relnamespace=n.oid AND c.relkind='r'
          AND (pg_catalog.has_table_privilege(r.oid,c.oid,'SELECT') OR pg_catalog.has_table_privilege(r.oid,c.oid,'INSERT')
          OR pg_catalog.has_table_privilege(r.oid,c.oid,'UPDATE') OR pg_catalog.has_table_privilege(r.oid,c.oid,'DELETE'))))
  ) THEN RAISE EXCEPTION 'Review application privilege drift'; END IF;
END;
$guard$;

-- Intentionally rollback even if all source/metadata guards pass.
ROLLBACK;
