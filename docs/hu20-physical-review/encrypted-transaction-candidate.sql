-- PRIVATE TEST encrypted-envelope transaction candidate. NOT a biometric capture API or release.
-- Keep fixture allowlist, owner-only schema, default OFF, and rollback-only validation.
-- Use generated non-biometric bytes sealed with an ephemeral test key only. SQL validates envelope shape/digest, NOT ANSI378 or authentication tag; the server vault must validate the tag/AAD.
-- No activation endpoint, public RPC, or runtime role grant. No modifications to existing tables/functions.
create schema bgm_hu20_encrypted_review;
revoke all on schema bgm_hu20_encrypted_review from public, anon, authenticated, service_role;
create table bgm_hu20_encrypted_review.control (
 singleton boolean primary key default true check(singleton),
 enabled boolean not null default false,
 epoch uuid not null default gen_random_uuid()
);
insert into bgm_hu20_encrypted_review.control(singleton) values(true);
create table bgm_hu20_encrypted_review.enrollments (
 id uuid primary key default gen_random_uuid(), terminal_id uuid not null, employee_id uuid not null,
 issuer_id uuid not null, credential_id uuid not null unique default gen_random_uuid(),
 token_hash text not null unique, epoch uuid not null, roster_digest text not null,
 expires_at timestamptz not null, submitted_at timestamptz, reviewed_at timestamptz, reviewer_id uuid,
 check (reviewer_id is null or reviewer_id <> issuer_id)
);
create table bgm_hu20_encrypted_review.credentials (
 id uuid primary key, employee_id uuid not null unique, challenge_id uuid not null unique references bgm_hu20_encrypted_review.enrollments(id),
 payload text, digest text not null, epoch uuid not null, active boolean not null default false,
 revoked_at timestamptz,
 check(payload is null or (octet_length(payload)<=88000 and payload ~ '^bgm-hu20-gcm-v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]{86,87382} or (payload is not null and revoked_at is null))
);
create table bgm_hu20_encrypted_review.launches (
 id uuid primary key default gen_random_uuid(), token_hash text not null unique,
 actor_id uuid not null, gym_id text not null, epoch uuid not null,
 expires_at timestamptz not null, terminal_id uuid, consumed_at timestamptz
);
create table bgm_hu20_encrypted_review.recognitions (
 id uuid primary key default gen_random_uuid(), launch_id uuid not null references bgm_hu20_encrypted_review.launches(id),
 terminal_id uuid not null, epoch uuid not null, expires_at timestamptz not null,
 completed_at timestamptz, outcome text, event_id uuid,
 check((completed_at is null)=(outcome is null))
);
create unique index encrypted_review_single_pending on bgm_hu20_encrypted_review.recognitions(terminal_id) where completed_at is null;
create table bgm_hu20_encrypted_review.aliases (
 recognition_id uuid not null references bgm_hu20_encrypted_review.recognitions(id),
 alias uuid not null default gen_random_uuid(), credential_id uuid not null references bgm_hu20_encrypted_review.credentials(id),
 employee_id uuid not null, digest text not null,
 primary key(recognition_id,alias), unique(recognition_id,employee_id), unique(recognition_id,credential_id)
);
create function bgm_hu20_encrypted_review.gate() returns uuid language plpgsql security invoker set search_path=pg_catalog as $$
declare v uuid;
begin
 select c.epoch into v from bgm_hu20_encrypted_review.control c where c.singleton and c.enabled for update;
 if not found then raise exception 'Physical review stopped'; end if;
 return v;
end $$;
create function bgm_hu20_encrypted_review.terminal(p_terminal uuid,p_hash text) returns uuid language plpgsql security invoker set search_path=pg_catalog as $$
declare v uuid;
begin
 v:=bgm_hu20_encrypted_review.gate();
 if p_hash is null or p_hash !~ '^sha256:v1:[0-9a-f]{64}$' then raise exception 'Terminal denied'; end if;
 perform 1 from public.bgm_staff_terminals t join public.bgm_gyms g on g.id=t.gym_id
 where t.id=p_terminal and t.active and t.credential_hash=p_hash and t.metadata->>'connection_protocol'='hu20-encrypted-review-v1'
 and t.gym_id='bgm-talqroqq' and g.status='active' for share of t,g;
 if not found then raise exception 'Terminal denied'; end if;
 return v;
end $$;
create function bgm_hu20_encrypted_review.fixture(p_employee uuid) returns void language plpgsql security invoker set search_path=pg_catalog as $$
begin
 perform 1 from public.bgm_staff_employees e join public.bgm_hu20_r16_test_employees w on w.employee_id=e.id
 where e.id=p_employee and e.active and e.id_number like 'HU20-TEST-%' for share of e,w;
 if not found then raise exception 'Nonfixture employee denied'; end if;
end $$;
create function bgm_hu20_encrypted_review.admin(p_actor uuid) returns void language plpgsql security invoker set search_path=pg_catalog as $$
begin
 perform 1 from public.bgm_system_users u where u.id=p_actor and u.active and u.is_super_admin and u.role='super_admin' for share;
 if not found then raise exception 'Admin denied'; end if;
end $$;
create function bgm_hu20_encrypted_review.staff(p_actor uuid) returns void language plpgsql security invoker set search_path=pg_catalog as $$
begin
 perform 1 from public.bgm_system_users u where u.id=p_actor and u.active and not u.is_super_admin and u.role='gym_staff' and u.gym_id='bgm-talqroqq' for share;
 if not found then raise exception 'Staff denied'; end if;
end $$;
create function bgm_hu20_encrypted_review.roster_digest(p_exclude uuid,p_epoch uuid) returns text language sql stable security invoker set search_path=pg_catalog as $$
 select encode(sha256(convert_to(coalesce(string_agg(c.id::text||':'||c.digest,',' order by c.id),''),'UTF8')),'hex')
 from bgm_hu20_encrypted_review.credentials c where c.active and c.epoch=p_epoch and c.employee_id is distinct from p_exclude
$$;
create function bgm_hu20_encrypted_review.issue_enrollment(p_actor uuid,p_terminal uuid,p_employee uuid,p_token_hash text)
returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; v bgm_hu20_encrypted_review.enrollments%rowtype;
begin
 v_epoch:=bgm_hu20_encrypted_review.gate(); perform bgm_hu20_encrypted_review.admin(p_actor); perform bgm_hu20_encrypted_review.fixture(p_employee);
 perform 1 from public.bgm_staff_terminals t where t.id=p_terminal and t.active and t.gym_id='bgm-talqroqq' and t.metadata->>'connection_protocol'='hu20-encrypted-review-v1' for share;
 if not found or p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Enrollment denied'; end if;
 if exists(select 1 from bgm_hu20_encrypted_review.credentials c where c.employee_id=p_employee) then raise exception 'Existing credential requires lifecycle review'; end if;
 if exists(select 1 from bgm_hu20_encrypted_review.enrollments e where e.employee_id=p_employee and e.epoch=v_epoch and e.expires_at>clock_timestamp()) then raise exception 'Enrollment already pending'; end if;
 insert into bgm_hu20_encrypted_review.enrollments(terminal_id,employee_id,issuer_id,token_hash,epoch,roster_digest,expires_at)
 values(p_terminal,p_employee,p_actor,p_token_hash,v_epoch,bgm_hu20_encrypted_review.roster_digest(p_employee,v_epoch),clock_timestamp()+interval '5 minutes') returning * into v;
 return jsonb_build_object('challengeId',v.id,'credentialId',v.credential_id,'employeeId',v.employee_id,'rosterDigest',v.roster_digest,'epoch',v.epoch,'expiresAt',v.expires_at);
end $$;
-- Native context is bound to the exact terminal, unused token, credential and current roster.
create function bgm_hu20_encrypted_review.enrollment_context(p_terminal uuid,p_hash text,p_token_hash text) returns jsonb language plpgsql security invoker set search_path=pg_catalog as $
declare v_epoch uuid; e bgm_hu20_encrypted_review.enrollments%rowtype;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 select q.* into e from bgm_hu20_encrypted_review.enrollments q where q.terminal_id=p_terminal and q.token_hash=p_token_hash and q.epoch=v_epoch for update;
 if not found or e.submitted_at is not null or e.expires_at<=clock_timestamp()
 or e.roster_digest is distinct from bgm_hu20_encrypted_review.roster_digest(e.employee_id,v_epoch) then raise exception 'Enrollment context denied'; end if;
 perform bgm_hu20_encrypted_review.fixture(e.employee_id); perform bgm_hu20_encrypted_review.admin(e.issuer_id);
 return jsonb_build_object('challengeId',e.id,'credentialId',e.credential_id,'employeeId',e.employee_id,'rosterDigest',e.roster_digest,'expiresAt',to_char(e.expires_at at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
end $;
create function bgm_hu20_encrypted_review.submit_enrollment(p_terminal uuid,p_hash text,p_token_hash text,p_challenge uuid,p_credential uuid,p_roster_digest text,p_payload text)
returns text language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; e bgm_hu20_encrypted_review.enrollments%rowtype; d text;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 select q.* into e from bgm_hu20_encrypted_review.enrollments q where q.id=p_challenge and q.terminal_id=p_terminal and q.token_hash=p_token_hash and q.epoch=v_epoch for update;
 if not found or e.credential_id is distinct from p_credential or e.submitted_at is not null or e.expires_at<=clock_timestamp()
 or e.roster_digest is distinct from p_roster_digest or e.roster_digest is distinct from bgm_hu20_encrypted_review.roster_digest(e.employee_id,v_epoch)
 or p_payload is null or octet_length(p_payload)>88000 or p_payload !~ '^bgm-hu20-gcm-v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]{86,87382}$' then raise exception 'Enrollment submission denied'; end if;
 perform bgm_hu20_encrypted_review.fixture(e.employee_id); perform bgm_hu20_encrypted_review.admin(e.issuer_id);
 d:=encode(sha256(convert_to(p_payload,'UTF8')),'hex');
 insert into bgm_hu20_encrypted_review.credentials(id,employee_id,challenge_id,payload,digest,epoch)
 values(e.credential_id,e.employee_id,e.id,p_payload,d,v_epoch);
 update bgm_hu20_encrypted_review.enrollments q set submitted_at=clock_timestamp() where q.id=e.id;
 return d;
end $$;
create function bgm_hu20_encrypted_review.approve_enrollment(p_actor uuid,p_challenge uuid,p_digest text) returns boolean language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; e bgm_hu20_encrypted_review.enrollments%rowtype; c bgm_hu20_encrypted_review.credentials%rowtype;
begin
 v_epoch:=bgm_hu20_encrypted_review.gate(); perform bgm_hu20_encrypted_review.admin(p_actor);
 select q.* into e from bgm_hu20_encrypted_review.enrollments q where q.id=p_challenge and q.epoch=v_epoch for update;
 if not found or e.issuer_id=p_actor or e.submitted_at is null or e.reviewed_at is not null or e.submitted_at+interval '24 hours'<=clock_timestamp()
 or e.roster_digest is distinct from bgm_hu20_encrypted_review.roster_digest(e.employee_id,v_epoch) then raise exception 'Independent review denied'; end if;
 perform bgm_hu20_encrypted_review.fixture(e.employee_id); perform bgm_hu20_encrypted_review.admin(e.issuer_id);
 perform 1 from public.bgm_staff_terminals t where t.id=e.terminal_id and t.active and t.gym_id='bgm-talqroqq' and t.metadata->>'connection_protocol'='hu20-encrypted-review-v1' for share;
 if not found then raise exception 'Enrollment terminal withdrawn'; end if;
 select b.* into c from bgm_hu20_encrypted_review.credentials b where b.id=e.credential_id and b.epoch=v_epoch and not b.active and b.revoked_at is null for update;
 if not found or c.digest is distinct from p_digest or c.payload is null or c.digest is distinct from encode(sha256(convert_to(c.payload,'UTF8')),'hex') then raise exception 'Credential review denied'; end if;
 if (select count(*) from bgm_hu20_encrypted_review.credentials b where b.active and b.epoch=v_epoch)>=8 then raise exception 'Pilot capacity'; end if;
 update bgm_hu20_encrypted_review.credentials b set active=true where b.id=c.id;
 update bgm_hu20_encrypted_review.enrollments q set reviewer_id=p_actor,reviewed_at=clock_timestamp() where q.id=e.id;
 return true;
end $$;
create function bgm_hu20_encrypted_review.withdraw(p_actor uuid,p_employee uuid) returns boolean language plpgsql security invoker set search_path=pg_catalog as $$
begin
 perform bgm_hu20_encrypted_review.gate(); perform bgm_hu20_encrypted_review.admin(p_actor); perform bgm_hu20_encrypted_review.fixture(p_employee);
 update bgm_hu20_encrypted_review.credentials c set active=false,payload=null,revoked_at=coalesce(c.revoked_at,clock_timestamp()) where c.employee_id=p_employee;
 return found;
end $$;
create function bgm_hu20_encrypted_review.issue_launch(p_actor uuid,p_token_hash text) returns uuid language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; v_id uuid;
begin
 v_epoch:=bgm_hu20_encrypted_review.gate();perform bgm_hu20_encrypted_review.staff(p_actor);
 if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Launch denied'; end if;
 insert into bgm_hu20_encrypted_review.launches(token_hash,actor_id,gym_id,epoch,expires_at) values(p_token_hash,p_actor,'bgm-talqroqq',v_epoch,clock_timestamp()+interval '90 seconds') returning id into v_id;
 return v_id;
end $$;
create function bgm_hu20_encrypted_review.consume_launch(p_terminal uuid,p_hash text,p_token_hash text) returns uuid language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; q bgm_hu20_encrypted_review.launches%rowtype;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 select l.* into q from bgm_hu20_encrypted_review.launches l where l.token_hash=p_token_hash and l.epoch=v_epoch and l.gym_id='bgm-talqroqq' for update;
 if not found or q.consumed_at is not null or q.expires_at<=clock_timestamp() then raise exception 'Launch denied'; end if;
 perform bgm_hu20_encrypted_review.staff(q.actor_id);
 update bgm_hu20_encrypted_review.launches l set terminal_id=p_terminal,consumed_at=clock_timestamp() where l.id=q.id;
 return q.id;
end $$;
create function bgm_hu20_encrypted_review.assert_launch(p_terminal uuid,p_hash text,p_launch uuid) returns timestamptz language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; q bgm_hu20_encrypted_review.launches%rowtype;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 select l.* into q from bgm_hu20_encrypted_review.launches l where l.id=p_launch and l.terminal_id=p_terminal and l.epoch=v_epoch and l.gym_id='bgm-talqroqq' for share;
 if not found or q.consumed_at is null or q.consumed_at+interval '15 minutes'<=clock_timestamp() then raise exception 'Launch unavailable'; end if;
 perform bgm_hu20_encrypted_review.staff(q.actor_id);
 return q.consumed_at+interval '15 minutes';
end $$;
create function bgm_hu20_encrypted_review.begin_recognition(p_terminal uuid,p_hash text,p_launch uuid) returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; deadline timestamptz; v_id uuid; roster jsonb;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 deadline:=least(bgm_hu20_encrypted_review.assert_launch(p_terminal,p_hash,p_launch),clock_timestamp()+interval '60 seconds');
 if exists(select 1 from bgm_hu20_encrypted_review.recognitions r where r.terminal_id=p_terminal and r.completed_at is null and r.expires_at>clock_timestamp()) then raise exception 'Recognition already pending'; end if;
 update bgm_hu20_encrypted_review.recognitions r set completed_at=clock_timestamp(),outcome='expired' where r.terminal_id=p_terminal and r.completed_at is null;
 delete from bgm_hu20_encrypted_review.aliases a using bgm_hu20_encrypted_review.recognitions r where a.recognition_id=r.id and r.terminal_id=p_terminal and r.completed_at is not null;
 insert into bgm_hu20_encrypted_review.recognitions(launch_id,terminal_id,epoch,expires_at) values(p_launch,p_terminal,v_epoch,deadline) returning id into v_id;
 insert into bgm_hu20_encrypted_review.aliases(recognition_id,credential_id,employee_id,digest)
 select v_id,c.id,c.employee_id,c.digest from bgm_hu20_encrypted_review.credentials c
 join public.bgm_staff_employees e on e.id=c.employee_id join public.bgm_hu20_r16_test_employees w on w.employee_id=e.id
 where c.active and c.revoked_at is null and c.epoch=v_epoch and e.active and e.id_number like 'HU20-TEST-%'
 and octet_length(c.payload)<=88000 and c.payload ~ '^bgm-hu20-gcm-v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]{86,87382}$'
 and c.digest=encode(sha256(convert_to(c.payload,'UTF8')),'hex') for share of c,e,w;
 if (select count(*) from bgm_hu20_encrypted_review.aliases a where a.recognition_id=v_id) not between 1 and 8 then raise exception 'Review roster unavailable'; end if;
 select jsonb_agg(jsonb_build_object('alias',a.alias,'employeeId',a.employee_id,'credentialId',a.credential_id,'templateDigest',a.digest,'templateFormat','ANSI378','encryptedTemplate',c.payload) order by a.alias)
 into roster from bgm_hu20_encrypted_review.aliases a join bgm_hu20_encrypted_review.credentials c on c.id=a.credential_id where a.recognition_id=v_id;
 return jsonb_build_object('recognitionId',v_id,'expiresAt',to_char(deadline at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),'rows',roster);
end $$;
create function bgm_hu20_encrypted_review.complete_recognition(p_terminal uuid,p_hash text,p_recognition uuid,p_result text,p_alias uuid) returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; r bgm_hu20_encrypted_review.recognitions%rowtype; employee uuid; punch record; v_now timestamptz;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 if p_result is null or p_result not in ('one_match','no_match','ambiguous','cancelled') or (p_result='one_match')<>(p_alias is not null) then raise exception 'Invalid result'; end if;
 select q.* into r from bgm_hu20_encrypted_review.recognitions q where q.id=p_recognition and q.terminal_id=p_terminal and q.epoch=v_epoch for update;
 if not found or r.completed_at is not null or r.expires_at<=clock_timestamp() then raise exception 'Recognition unavailable'; end if;
 perform bgm_hu20_encrypted_review.assert_launch(p_terminal,p_hash,r.launch_id);
 if p_result<>'one_match' then
 update bgm_hu20_encrypted_review.recognitions q set completed_at=clock_timestamp(),outcome=p_result where q.id=r.id;
 delete from bgm_hu20_encrypted_review.aliases a where a.recognition_id=r.id;
 return jsonb_build_object('outcome',p_result,'attendanceRecorded',false,'generatedOnly',true);
 end if;
 select a.employee_id into employee from bgm_hu20_encrypted_review.aliases a join bgm_hu20_encrypted_review.credentials c on c.id=a.credential_id and c.employee_id=a.employee_id
 where a.recognition_id=r.id and a.alias=p_alias and c.active and c.revoked_at is null and c.epoch=v_epoch and c.digest=a.digest
 and octet_length(c.payload)<=88000 and c.payload ~ '^bgm-hu20-gcm-v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]{86,87382}$' and c.digest=encode(sha256(convert_to(c.payload,'UTF8')),'hex') for share of c;
 if not found then raise exception 'Match denied'; end if;
 perform bgm_hu20_encrypted_review.fixture(employee);
 v_now:=clock_timestamp(); if v_now>=r.expires_at then raise exception 'Recognition expired'; end if;
 select * into strict punch from public.bgm_staff_record_punch(p_employee_id=>employee,p_event_key=>'hu20-encrypted-review:'||r.id::text,p_source_timestamp=>v_now,p_source=>'terminal',p_terminal_id=>p_terminal);
 if punch.outcome is null or punch.outcome not in ('clocked_in','clocked_out','duplicate_ignored') or punch.result_employee_id is distinct from employee
 or (punch.outcome<>'duplicate_ignored' and (punch.result_gym_id is distinct from 'bgm-talqroqq' or punch.result_punch_event_id is null or punch.result_session_id is null)) then raise exception 'Attendance unconfirmed'; end if;
 update bgm_hu20_encrypted_review.recognitions q set completed_at=v_now,outcome=punch.outcome,event_id=punch.result_punch_event_id where q.id=r.id;
 delete from bgm_hu20_encrypted_review.aliases a where a.recognition_id=r.id;
 return jsonb_build_object('outcome',punch.outcome,'attendanceRecorded',punch.outcome<>'duplicate_ignored','generatedOnly',true,'punchEventId',punch.result_punch_event_id,'sessionId',punch.result_session_id,'recordedAt',to_char(v_now at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'));
end $$;
-- Deny all application roles. These are owner-only review routines.
revoke all on all tables in schema bgm_hu20_encrypted_review from public, anon, authenticated, service_role;
revoke all on all functions in schema bgm_hu20_encrypted_review from public, anon, authenticated, service_role;
alter table bgm_hu20_encrypted_review.control enable row level security;
alter table bgm_hu20_encrypted_review.enrollments enable row level security;
alter table bgm_hu20_encrypted_review.credentials enable row level security;
alter table bgm_hu20_encrypted_review.launches enable row level security;
alter table bgm_hu20_encrypted_review.recognitions enable row level security;
alter table bgm_hu20_encrypted_review.aliases enable row level security;
)),
 check(not active or (payload is not null and revoked_at is null))
);
create table bgm_hu20_encrypted_review.launches (
 id uuid primary key default gen_random_uuid(), token_hash text not null unique,
 actor_id uuid not null, gym_id text not null, epoch uuid not null,
 expires_at timestamptz not null, terminal_id uuid, consumed_at timestamptz
);
create table bgm_hu20_encrypted_review.recognitions (
 id uuid primary key default gen_random_uuid(), launch_id uuid not null references bgm_hu20_encrypted_review.launches(id),
 terminal_id uuid not null, epoch uuid not null, expires_at timestamptz not null,
 completed_at timestamptz, outcome text, event_id uuid,
 check((completed_at is null)=(outcome is null))
);
create unique index encrypted_review_single_pending on bgm_hu20_encrypted_review.recognitions(terminal_id) where completed_at is null;
create table bgm_hu20_encrypted_review.aliases (
 recognition_id uuid not null references bgm_hu20_encrypted_review.recognitions(id),
 alias uuid not null default gen_random_uuid(), credential_id uuid not null references bgm_hu20_encrypted_review.credentials(id),
 employee_id uuid not null, digest text not null,
 primary key(recognition_id,alias), unique(recognition_id,employee_id), unique(recognition_id,credential_id)
);
create function bgm_hu20_encrypted_review.gate() returns uuid language plpgsql security invoker set search_path=pg_catalog as $$
declare v uuid;
begin
 select c.epoch into v from bgm_hu20_encrypted_review.control c where c.singleton and c.enabled for update;
 if not found then raise exception 'Physical review stopped'; end if;
 return v;
end $$;
create function bgm_hu20_encrypted_review.terminal(p_terminal uuid,p_hash text) returns uuid language plpgsql security invoker set search_path=pg_catalog as $$
declare v uuid;
begin
 v:=bgm_hu20_encrypted_review.gate();
 if p_hash is null or p_hash !~ '^sha256:v1:[0-9a-f]{64}$' then raise exception 'Terminal denied'; end if;
 perform 1 from public.bgm_staff_terminals t join public.bgm_gyms g on g.id=t.gym_id
 where t.id=p_terminal and t.active and t.credential_hash=p_hash and t.metadata->>'connection_protocol'='hu20-encrypted-review-v1'
 and t.gym_id='bgm-talqroqq' and g.status='active' for share of t,g;
 if not found then raise exception 'Terminal denied'; end if;
 return v;
end $$;
create function bgm_hu20_encrypted_review.fixture(p_employee uuid) returns void language plpgsql security invoker set search_path=pg_catalog as $$
begin
 perform 1 from public.bgm_staff_employees e join public.bgm_hu20_r16_test_employees w on w.employee_id=e.id
 where e.id=p_employee and e.active and e.id_number like 'HU20-TEST-%' for share of e,w;
 if not found then raise exception 'Nonfixture employee denied'; end if;
end $$;
create function bgm_hu20_encrypted_review.admin(p_actor uuid) returns void language plpgsql security invoker set search_path=pg_catalog as $$
begin
 perform 1 from public.bgm_system_users u where u.id=p_actor and u.active and u.is_super_admin and u.role='super_admin' for share;
 if not found then raise exception 'Admin denied'; end if;
end $$;
create function bgm_hu20_encrypted_review.staff(p_actor uuid) returns void language plpgsql security invoker set search_path=pg_catalog as $$
begin
 perform 1 from public.bgm_system_users u where u.id=p_actor and u.active and not u.is_super_admin and u.role='gym_staff' and u.gym_id='bgm-talqroqq' for share;
 if not found then raise exception 'Staff denied'; end if;
end $$;
create function bgm_hu20_encrypted_review.roster_digest(p_exclude uuid,p_epoch uuid) returns text language sql stable security invoker set search_path=pg_catalog as $$
 select encode(sha256(convert_to(coalesce(string_agg(c.id::text||':'||c.digest,',' order by c.id),''),'UTF8')),'hex')
 from bgm_hu20_encrypted_review.credentials c where c.active and c.epoch=p_epoch and c.employee_id is distinct from p_exclude
$$;
create function bgm_hu20_encrypted_review.issue_enrollment(p_actor uuid,p_terminal uuid,p_employee uuid,p_token_hash text)
returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; v bgm_hu20_encrypted_review.enrollments%rowtype;
begin
 v_epoch:=bgm_hu20_encrypted_review.gate(); perform bgm_hu20_encrypted_review.admin(p_actor); perform bgm_hu20_encrypted_review.fixture(p_employee);
 perform 1 from public.bgm_staff_terminals t where t.id=p_terminal and t.active and t.gym_id='bgm-talqroqq' and t.metadata->>'connection_protocol'='hu20-encrypted-review-v1' for share;
 if not found or p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Enrollment denied'; end if;
 if exists(select 1 from bgm_hu20_encrypted_review.credentials c where c.employee_id=p_employee) then raise exception 'Existing credential requires lifecycle review'; end if;
 if exists(select 1 from bgm_hu20_encrypted_review.enrollments e where e.employee_id=p_employee and e.epoch=v_epoch and e.expires_at>clock_timestamp()) then raise exception 'Enrollment already pending'; end if;
 insert into bgm_hu20_encrypted_review.enrollments(terminal_id,employee_id,issuer_id,token_hash,epoch,roster_digest,expires_at)
 values(p_terminal,p_employee,p_actor,p_token_hash,v_epoch,bgm_hu20_encrypted_review.roster_digest(p_employee,v_epoch),clock_timestamp()+interval '5 minutes') returning * into v;
 return jsonb_build_object('challengeId',v.id,'credentialId',v.credential_id,'employeeId',v.employee_id,'rosterDigest',v.roster_digest,'epoch',v.epoch,'expiresAt',v.expires_at);
end $$;
create function bgm_hu20_encrypted_review.submit_enrollment(p_terminal uuid,p_hash text,p_token_hash text,p_challenge uuid,p_credential uuid,p_roster_digest text,p_payload text)
returns text language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; e bgm_hu20_encrypted_review.enrollments%rowtype; d text;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 select q.* into e from bgm_hu20_encrypted_review.enrollments q where q.id=p_challenge and q.terminal_id=p_terminal and q.token_hash=p_token_hash and q.epoch=v_epoch for update;
 if not found or e.credential_id is distinct from p_credential or e.submitted_at is not null or e.expires_at<=clock_timestamp()
 or e.roster_digest is distinct from p_roster_digest or e.roster_digest is distinct from bgm_hu20_encrypted_review.roster_digest(e.employee_id,v_epoch)
 or p_payload is null or p_payload !~ '^bgm-hu20-gcm-v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]{86,87382}$' then raise exception 'Enrollment submission denied'; end if;
 perform bgm_hu20_encrypted_review.fixture(e.employee_id); perform bgm_hu20_encrypted_review.admin(e.issuer_id);
 d:=encode(sha256(convert_to(p_payload,'UTF8')),'hex');
 insert into bgm_hu20_encrypted_review.credentials(id,employee_id,challenge_id,payload,digest,epoch)
 values(e.credential_id,e.employee_id,e.id,p_payload,d,v_epoch);
 update bgm_hu20_encrypted_review.enrollments q set submitted_at=clock_timestamp() where q.id=e.id;
 return d;
end $$;
create function bgm_hu20_encrypted_review.approve_enrollment(p_actor uuid,p_challenge uuid,p_digest text) returns boolean language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; e bgm_hu20_encrypted_review.enrollments%rowtype; c bgm_hu20_encrypted_review.credentials%rowtype;
begin
 v_epoch:=bgm_hu20_encrypted_review.gate(); perform bgm_hu20_encrypted_review.admin(p_actor);
 select q.* into e from bgm_hu20_encrypted_review.enrollments q where q.id=p_challenge and q.epoch=v_epoch for update;
 if not found or e.issuer_id=p_actor or e.submitted_at is null or e.reviewed_at is not null or e.submitted_at+interval '24 hours'<=clock_timestamp()
 or e.roster_digest is distinct from bgm_hu20_encrypted_review.roster_digest(e.employee_id,v_epoch) then raise exception 'Independent review denied'; end if;
 perform bgm_hu20_encrypted_review.fixture(e.employee_id); perform bgm_hu20_encrypted_review.admin(e.issuer_id);
 perform 1 from public.bgm_staff_terminals t where t.id=e.terminal_id and t.active and t.gym_id='bgm-talqroqq' and t.metadata->>'connection_protocol'='hu20-encrypted-review-v1' for share;
 if not found then raise exception 'Enrollment terminal withdrawn'; end if;
 select b.* into c from bgm_hu20_encrypted_review.credentials b where b.id=e.credential_id and b.epoch=v_epoch and not b.active and b.revoked_at is null for update;
 if not found or c.digest is distinct from p_digest or c.payload is null or c.digest is distinct from encode(sha256(convert_to(c.payload,'UTF8')),'hex') then raise exception 'Credential review denied'; end if;
 if (select count(*) from bgm_hu20_encrypted_review.credentials b where b.active and b.epoch=v_epoch)>=8 then raise exception 'Pilot capacity'; end if;
 update bgm_hu20_encrypted_review.credentials b set active=true where b.id=c.id;
 update bgm_hu20_encrypted_review.enrollments q set reviewer_id=p_actor,reviewed_at=clock_timestamp() where q.id=e.id;
 return true;
end $$;
create function bgm_hu20_encrypted_review.withdraw(p_actor uuid,p_employee uuid) returns boolean language plpgsql security invoker set search_path=pg_catalog as $$
begin
 perform bgm_hu20_encrypted_review.gate(); perform bgm_hu20_encrypted_review.admin(p_actor); perform bgm_hu20_encrypted_review.fixture(p_employee);
 update bgm_hu20_encrypted_review.credentials c set active=false,payload=null,revoked_at=coalesce(c.revoked_at,clock_timestamp()) where c.employee_id=p_employee;
 return found;
end $$;
create function bgm_hu20_encrypted_review.issue_launch(p_actor uuid,p_token_hash text) returns uuid language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; v_id uuid;
begin
 v_epoch:=bgm_hu20_encrypted_review.gate();perform bgm_hu20_encrypted_review.staff(p_actor);
 if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then raise exception 'Launch denied'; end if;
 insert into bgm_hu20_encrypted_review.launches(token_hash,actor_id,gym_id,epoch,expires_at) values(p_token_hash,p_actor,'bgm-talqroqq',v_epoch,clock_timestamp()+interval '90 seconds') returning id into v_id;
 return v_id;
end $$;
create function bgm_hu20_encrypted_review.consume_launch(p_terminal uuid,p_hash text,p_token_hash text) returns uuid language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; q bgm_hu20_encrypted_review.launches%rowtype;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 select l.* into q from bgm_hu20_encrypted_review.launches l where l.token_hash=p_token_hash and l.epoch=v_epoch and l.gym_id='bgm-talqroqq' for update;
 if not found or q.consumed_at is not null or q.expires_at<=clock_timestamp() then raise exception 'Launch denied'; end if;
 perform bgm_hu20_encrypted_review.staff(q.actor_id);
 update bgm_hu20_encrypted_review.launches l set terminal_id=p_terminal,consumed_at=clock_timestamp() where l.id=q.id;
 return q.id;
end $$;
create function bgm_hu20_encrypted_review.assert_launch(p_terminal uuid,p_hash text,p_launch uuid) returns timestamptz language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; q bgm_hu20_encrypted_review.launches%rowtype;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 select l.* into q from bgm_hu20_encrypted_review.launches l where l.id=p_launch and l.terminal_id=p_terminal and l.epoch=v_epoch and l.gym_id='bgm-talqroqq' for share;
 if not found or q.consumed_at is null or q.consumed_at+interval '15 minutes'<=clock_timestamp() then raise exception 'Launch unavailable'; end if;
 perform bgm_hu20_encrypted_review.staff(q.actor_id);
 return q.consumed_at+interval '15 minutes';
end $$;
create function bgm_hu20_encrypted_review.begin_recognition(p_terminal uuid,p_hash text,p_launch uuid) returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; deadline timestamptz; v_id uuid; roster jsonb;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 deadline:=least(bgm_hu20_encrypted_review.assert_launch(p_terminal,p_hash,p_launch),clock_timestamp()+interval '60 seconds');
 if exists(select 1 from bgm_hu20_encrypted_review.recognitions r where r.terminal_id=p_terminal and r.completed_at is null and r.expires_at>clock_timestamp()) then raise exception 'Recognition already pending'; end if;
 update bgm_hu20_encrypted_review.recognitions r set completed_at=clock_timestamp(),outcome='expired' where r.terminal_id=p_terminal and r.completed_at is null;
 delete from bgm_hu20_encrypted_review.aliases a using bgm_hu20_encrypted_review.recognitions r where a.recognition_id=r.id and r.terminal_id=p_terminal and r.completed_at is not null;
 insert into bgm_hu20_encrypted_review.recognitions(launch_id,terminal_id,epoch,expires_at) values(p_launch,p_terminal,v_epoch,deadline) returning id into v_id;
 insert into bgm_hu20_encrypted_review.aliases(recognition_id,credential_id,employee_id,digest)
 select v_id,c.id,c.employee_id,c.digest from bgm_hu20_encrypted_review.credentials c
 join public.bgm_staff_employees e on e.id=c.employee_id join public.bgm_hu20_r16_test_employees w on w.employee_id=e.id
 where c.active and c.revoked_at is null and c.epoch=v_epoch and e.active and e.id_number like 'HU20-TEST-%'
 and octet_length(c.payload)<=88000 and c.payload ~ '^bgm-hu20-gcm-v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]{86,87382}$'
 and c.digest=encode(sha256(convert_to(c.payload,'UTF8')),'hex') for share of c,e,w;
 if (select count(*) from bgm_hu20_encrypted_review.aliases a where a.recognition_id=v_id) not between 1 and 8 then raise exception 'Review roster unavailable'; end if;
 select jsonb_agg(jsonb_build_object('alias',a.alias,'employeeId',a.employee_id,'credentialId',a.credential_id,'digest',a.digest,'generatedPayload',c.payload) order by a.alias)
 into roster from bgm_hu20_encrypted_review.aliases a join bgm_hu20_encrypted_review.credentials c on c.id=a.credential_id where a.recognition_id=v_id;
 return jsonb_build_object('recognitionId',v_id,'expiresAt',deadline,'generatedOnly',true,'roster',roster);
end $$;
create function bgm_hu20_encrypted_review.complete_recognition(p_terminal uuid,p_hash text,p_recognition uuid,p_result text,p_alias uuid) returns jsonb language plpgsql security invoker set search_path=pg_catalog as $$
declare v_epoch uuid; r bgm_hu20_encrypted_review.recognitions%rowtype; employee uuid; punch record; v_now timestamptz;
begin
 v_epoch:=bgm_hu20_encrypted_review.terminal(p_terminal,p_hash);
 if p_result is null or p_result not in ('one_match','no_match','ambiguous','cancelled') or (p_result='one_match')<>(p_alias is not null) then raise exception 'Invalid result'; end if;
 select q.* into r from bgm_hu20_encrypted_review.recognitions q where q.id=p_recognition and q.terminal_id=p_terminal and q.epoch=v_epoch for update;
 if not found or r.completed_at is not null or r.expires_at<=clock_timestamp() then raise exception 'Recognition unavailable'; end if;
 perform bgm_hu20_encrypted_review.assert_launch(p_terminal,p_hash,r.launch_id);
 if p_result<>'one_match' then
 update bgm_hu20_encrypted_review.recognitions q set completed_at=clock_timestamp(),outcome=p_result where q.id=r.id;
 delete from bgm_hu20_encrypted_review.aliases a where a.recognition_id=r.id;
 return jsonb_build_object('outcome',p_result,'attendanceRecorded',false,'generatedOnly',true);
 end if;
 select a.employee_id into employee from bgm_hu20_encrypted_review.aliases a join bgm_hu20_encrypted_review.credentials c on c.id=a.credential_id and c.employee_id=a.employee_id
 where a.recognition_id=r.id and a.alias=p_alias and c.active and c.revoked_at is null and c.epoch=v_epoch and c.digest=a.digest
 and octet_length(c.payload)<=88000 and c.payload ~ '^bgm-hu20-gcm-v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]{86,87382}$' and c.digest=encode(sha256(convert_to(c.payload,'UTF8')),'hex') for share of c;
 if not found then raise exception 'Match denied'; end if;
 perform bgm_hu20_encrypted_review.fixture(employee);
 v_now:=clock_timestamp(); if v_now>=r.expires_at then raise exception 'Recognition expired'; end if;
 select * into strict punch from public.bgm_staff_record_punch(p_employee_id=>employee,p_event_key=>'hu20-encrypted-review:'||r.id::text,p_source_timestamp=>v_now,p_source=>'terminal',p_terminal_id=>p_terminal);
 if punch.outcome is null or punch.outcome not in ('clocked_in','clocked_out','duplicate_ignored') or punch.result_employee_id is distinct from employee
 or (punch.outcome<>'duplicate_ignored' and (punch.result_gym_id is distinct from 'bgm-talqroqq' or punch.result_punch_event_id is null or punch.result_session_id is null)) then raise exception 'Attendance unconfirmed'; end if;
 update bgm_hu20_encrypted_review.recognitions q set completed_at=v_now,outcome=punch.outcome,event_id=punch.result_punch_event_id where q.id=r.id;
 delete from bgm_hu20_encrypted_review.aliases a where a.recognition_id=r.id;
 return jsonb_build_object('outcome',punch.outcome,'attendanceRecorded',punch.outcome<>'duplicate_ignored','generatedOnly',true,'eventId',punch.result_punch_event_id);
end $$;
-- Deny all application roles. These are owner-only review routines.
revoke all on all tables in schema bgm_hu20_encrypted_review from public, anon, authenticated, service_role;
revoke all on all functions in schema bgm_hu20_encrypted_review from public, anon, authenticated, service_role;
alter table bgm_hu20_encrypted_review.control enable row level security;
alter table bgm_hu20_encrypted_review.enrollments enable row level security;
alter table bgm_hu20_encrypted_review.credentials enable row level security;
alter table bgm_hu20_encrypted_review.launches enable row level security;
alter table bgm_hu20_encrypted_review.recognitions enable row level security;
alter table bgm_hu20_encrypted_review.aliases enable row level security;
