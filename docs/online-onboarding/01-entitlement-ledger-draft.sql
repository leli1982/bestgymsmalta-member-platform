-- DRAFT ONLY: standalone online intake and order ledger. Install feature control first.
-- No existing table or RPC is modified or written during intake/reservation.
-- Review separately before TEST installation.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '30s';

-- Provisional reference format: ordinary numeric WooCommerce order IDs.
-- Confirm the actual confirmation email format before enabling public use.
create function public.bgm_online_order_reference(p_reference text)
returns text language plpgsql immutable strict security invoker
set search_path = ''
as $$
declare v text := btrim(p_reference);
begin
  if length(v)>32 or v !~ '^#?[0-9]+$' then
    raise exception 'Invalid online order reference.';
  end if;
  v := ltrim(ltrim(v,'#'),'0');
  if v='' or length(v)>20 then raise exception 'Invalid online order reference.'; end if;
  return v;
end;
$$;

create table public.bgm_online_orders (
  id uuid primary key default gen_random_uuid(),
  order_reference text not null unique,
  verified_at timestamptz not null default clock_timestamp(),
  verified_by uuid not null references public.bgm_system_users(id),
  verified_gym_id text not null references public.bgm_gyms(id),
  verified_items jsonb not null,
  membership_total_cents bigint not null check (membership_total_cents>=0),
  currency text not null default 'EUR' check(currency='EUR'),
  check (order_reference=public.bgm_online_order_reference(order_reference)),
  check (jsonb_typeof(verified_items)='array' and jsonb_array_length(verified_items) between 1 and 100)
);

-- All pending online applications are isolated from the ordinary staff queue.
-- Applicant payload is untrusted until staff verifies identity and original purchase.
-- No price, payment, physical card or activation dates may be supplied by the applicant.
create table public.bgm_online_application_requests (
  application_id uuid primary key default gen_random_uuid(),
  order_reference text not null,
  enrollment_gym_id text not null references public.bgm_gyms(id),
  membership_type text not null check(membership_type in ('single','student','couples')),
  duration_key text not null check(duration_key in ('1_session','1_week','2_weeks','1_month','3_months','6_months','1_year')),
  access_scope text not null check(access_scope in ('network','neptunes_only','single_gym')),
  access_gym_id text references public.bgm_gyms(id),
  participant_payload jsonb not null,
  declaration_snapshot jsonb not null,
  status text not null default 'submitted' check(status in ('submitted','verified','prepared','printed','signed','activated','cancelled','disputed')),
  revision bigint not null default 0 check(revision>=0),
  created_at timestamptz not null default clock_timestamp(),
  check (order_reference=public.bgm_online_order_reference(order_reference)),
  check (jsonb_typeof(participant_payload)='array' and jsonb_array_length(participant_payload)=case when membership_type='couples' then 2 else 1 end),
  check (jsonb_typeof(declaration_snapshot)='object'),
  check (membership_type<>'couples' or duration_key in ('3_months','6_months','1_year')),
  check (membership_type<>'student' or duration_key<>'2_weeks'),
  check ((access_scope='network' and access_gym_id is null) or (access_scope<>'network' and access_gym_id is not null)),
  check (access_scope='network' or access_gym_id=enrollment_gym_id)
);
create index bgm_online_requests_gym_queue_idx on public.bgm_online_application_requests(enrollment_gym_id,status,created_at);

create table public.bgm_online_entitlements (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.bgm_online_orders(id),
  slot_number integer not null check (slot_number between 1 and 100),
  membership_type text not null check (membership_type in ('single','student','couples')),
  duration_key text not null check (duration_key in ('1_session','1_week','2_weeks','1_month','3_months','6_months','1_year')),
  access_scope text not null check (access_scope in ('network','neptunes_only','single_gym')),
  access_gym_id text references public.bgm_gyms(id),
  paid_cents integer not null check(paid_cents between 0 and 100000000),
  participant_count integer not null,
  application_id uuid unique references public.bgm_online_application_requests(application_id),
  reserved_at timestamptz,
  reserved_by uuid references public.bgm_system_users(id),
  redeemed_at timestamptz,
  redeemed_by uuid references public.bgm_system_users(id),
  unique(order_id,slot_number),
  check (participant_count=case when membership_type='couples' then 2 else 1 end),
  check (membership_type<>'couples' or duration_key in ('3_months','6_months','1_year')),
  check (membership_type<>'student' or duration_key<>'2_weeks'),
  check ((access_scope='network' and access_gym_id is null) or (access_scope<>'network' and access_gym_id is not null)),
  check ((application_id is null and reserved_at is null and reserved_by is null)
      or (application_id is not null and reserved_at is not null and reserved_by is not null)),
  check ((redeemed_at is null and redeemed_by is null)
      or (redeemed_at is not null and redeemed_by is not null and reserved_at is not null and redeemed_at>=reserved_at))
);

create table public.bgm_online_entitlement_events (
  id uuid primary key default gen_random_uuid(),
  entitlement_id uuid not null references public.bgm_online_entitlements(id),
  application_id uuid not null references public.bgm_online_application_requests(application_id),
  event_type text not null check(event_type in ('reserved','released','redeemed')),
  actor_id uuid not null references public.bgm_system_users(id),
  gym_id text not null references public.bgm_gyms(id),
  occurred_at timestamptz not null default clock_timestamp(),
  reason text
);

alter table public.bgm_online_orders enable row level security;
alter table public.bgm_online_application_requests enable row level security;
alter table public.bgm_online_entitlements enable row level security;
alter table public.bgm_online_entitlement_events enable row level security;

revoke all on public.bgm_online_orders, public.bgm_online_application_requests,
  public.bgm_online_entitlements, public.bgm_online_entitlement_events from public, anon, authenticated, service_role;
-- Trusted server only. No delete grants; never expose service_role to clients.
grant select,insert on public.bgm_online_orders, public.bgm_online_application_requests,
  public.bgm_online_entitlement_events to service_role;
grant select,insert,update on public.bgm_online_entitlements to service_role;
grant update(status,revision) on public.bgm_online_application_requests to service_role;
revoke all on function public.bgm_online_order_reference(text) from public, anon, authenticated;
grant execute on function public.bgm_online_order_reference(text) to service_role;

-- Verify the complete membership portion of an original order and reserve ONE
-- matching slot in one transaction. Each JSON array element represents one
-- purchased membership, not one participant. Input array order must match
-- the original order line order; repeated identical elements are legitimate.
-- p_actor is supplied ONLY from authenticated server session, not client JSON.
create function public.bgm_online_verify_and_reserve(
  p_application_id uuid, p_actor uuid, p_items jsonb, p_membership_total_cents bigint,
  p_order_reference text, p_expected_revision bigint, p_original_paid_confirmation_checked boolean
) returns uuid language plpgsql security invoker set search_path = ''
as $$
declare
  a public.bgm_online_application_requests%rowtype;
  u public.bgm_system_users%rowtype;
  o public.bgm_online_orders%rowtype;
  e public.bgm_online_entitlements%rowtype;
  ref text;
  item jsonb;
  normalized jsonb := '[]'::jsonb;
  item_type text;
  item_duration text;
  item_scope text;
  item_gym text;
  cents integer;
  total bigint := 0;
  n integer := 0;
  participant_total integer;
begin
  select * into u from public.bgm_system_users where id=p_actor and active=true;
  if not found or u.role <> 'gym_staff' or u.is_super_admin then
    raise exception 'An active gym staff account is required.';
  end if;
  perform public.bgm_online_require_enabled(u.gym_id);
  -- Settings first, then application, order, entitlement. Future RPCs must
  -- follow this lock order. Two gyms cannot independently create the same order.
  select * into a from public.bgm_online_application_requests where application_id=p_application_id for update;
  if not found or a.enrollment_gym_id is distinct from u.gym_id
    or a.status not in ('submitted','verified') then
    raise exception 'Application is not eligible for online redemption at this gym.';
  end if;
  ref := a.order_reference;
  if p_original_paid_confirmation_checked is distinct from true or p_order_reference is null
    or public.bgm_online_order_reference(p_order_reference) is distinct from ref then
    raise exception 'Original paid order confirmation and matching reference required.';
  end if;
  if p_expected_revision is null or p_expected_revision < 0 or
    (a.revision<>p_expected_revision and not (a.status='verified' and a.revision=p_expected_revision+1)) then
    raise exception 'Application changed. Reload before verification.';
  end if;
  if p_items is null or jsonb_typeof(p_items)<>'array' then raise exception 'Verified order items required.'; end if;
  if jsonb_array_length(p_items) not between 1 and 100 or p_membership_total_cents is null then
    raise exception 'Verified order items and total required.';
  end if;
  for item in select value from jsonb_array_elements(p_items) loop
    n := n+1;
    item_type := item->>'membership_type';
    item_duration := item->>'duration_key';
    item_scope := item->>'access_scope';
    item_gym := nullif(item->>'access_gym_id','');
    if jsonb_typeof(item)<>'object' or item_type is null or item_type not in ('single','student','couples')
      or item_duration is null or item_duration not in ('1_session','1_week','2_weeks','1_month','3_months','6_months','1_year')
      or (item_type='couples' and item_duration not in ('3_months','6_months','1_year'))
      or (item_type='student' and item_duration='2_weeks')
      or item_scope is null or item_scope not in ('network','neptunes_only','single_gym')
      or (item_scope='network' and item_gym is not null)
      or (item_scope<>'network' and item_gym is null)
      or (item_scope='neptunes_only' and item_gym<>'bgm-neptunes')
      or coalesce(jsonb_typeof(item->'paid_cents'),'')<>'number'
      or coalesce(item->>'paid_cents','') !~ '^[0-9]{1,9}$' then
      raise exception 'Invalid verified membership item.';
    end if;
    cents := (item->>'paid_cents')::integer;
    if cents>100000000 then raise exception 'Invalid verified paid value.'; end if;
    total := total+cents;
    normalized := normalized || jsonb_build_array(jsonb_build_object(
      'membership_type',item_type,'duration_key',item_duration,'access_scope',item_scope,
      'access_gym_id',item_gym,'paid_cents',cents));
  end loop;
  if total<>p_membership_total_cents then raise exception 'Verified membership total does not match items.'; end if;

  -- Serialize by normalized reference without granting UPDATE on immutable orders.
  perform pg_advisory_xact_lock(hashtextextended('bgm-online-order:' || ref, 0));
  insert into public.bgm_online_orders(order_reference,verified_by,verified_gym_id,verified_items,membership_total_cents)
    values(ref,p_actor,u.gym_id,normalized,total)
    on conflict(order_reference) do nothing;
  select * into strict o from public.bgm_online_orders where order_reference=ref;
  if o.verified_items is distinct from normalized or o.membership_total_cents<>total then
    raise exception 'Order verification differs from existing ledger. Refer to Super Admin.';
  end if;
  -- Existing verification is immutable. No second staff member may increase
  -- purchased quantity by entering a different order snapshot.
  insert into public.bgm_online_entitlements(order_id,slot_number,membership_type,duration_key,access_scope,access_gym_id,paid_cents,participant_count)
    select o.id, ord::integer, j->>'membership_type',j->>'duration_key',j->>'access_scope',
      j->>'access_gym_id',(j->>'paid_cents')::integer,
      case when j->>'membership_type'='couples' then 2 else 1 end
    from jsonb_array_elements(o.verified_items) with ordinality as x(j,ord)
    on conflict(order_id,slot_number) do nothing;

  participant_total := jsonb_array_length(a.participant_payload);
  select * into e from public.bgm_online_entitlements where application_id=a.application_id for update;
  if found then
    if e.order_id<>o.id or e.membership_type<>a.membership_type or e.duration_key<>a.duration_key
      or e.access_scope<>a.access_scope or e.access_gym_id is distinct from a.access_gym_id
      or e.participant_count<>participant_total or e.redeemed_at is not null then
      raise exception 'Existing reservation does not match application.';
    end if;
    return e.id;
  end if;
  select * into e from public.bgm_online_entitlements
    where order_id=o.id and application_id is null and redeemed_at is null
      and membership_type=a.membership_type and duration_key=a.duration_key
      and access_scope=a.access_scope and access_gym_id is not distinct from a.access_gym_id
      and participant_count=participant_total
    order by slot_number limit 1 for update;
  if not found then raise exception 'No matching unused membership remains for this order.'; end if;
  update public.bgm_online_entitlements set application_id=a.application_id,reserved_at=clock_timestamp(),reserved_by=p_actor where id=e.id;
  insert into public.bgm_online_entitlement_events(entitlement_id,application_id,event_type,actor_id,gym_id)
    values(e.id,a.application_id,'reserved',p_actor,u.gym_id);
  update public.bgm_online_application_requests set status='verified',revision=revision+1 where application_id=a.application_id;
  return e.id;
end;
$$;
revoke all on function public.bgm_online_verify_and_reserve(uuid,uuid,jsonb,bigint,text,bigint,boolean) from public, anon, authenticated;
grant execute on function public.bgm_online_verify_and_reserve(uuid,uuid,jsonb,bigint,text,bigint,boolean) to service_role;

-- Deliberately no redemption/activation or release function yet. Never set
-- redeemed_at independently of the actual membership activation transaction.
-- Separate final activation bridge is not yet implemented. No ordinary
-- membership application, payment or card table is touched by reservation.
commit;
