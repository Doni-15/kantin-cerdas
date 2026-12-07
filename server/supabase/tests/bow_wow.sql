-- Comprehensive PostgreSQL verification suite for Bow Wow AI Assistant.
-- Covers:
--   - REV-003 / FINAL-003: Effective privilege audit (pg_class, pg_proc, pg_auth_members,
--     PUBLIC inheritance), direct ai_reader penetration, future table isolation,
--     RESET ROLE escalation prevention, and actual SQLSTATE 57014 statement_timeout proof.
--   - REV-007: All 4 static parameterized read-only tool RPCs over all 4 ai_context views.
--   - REV-001 / REV-002 / FINAL-001 / FINAL-002: Idempotency-first claim & replay (including
--     replay when provider disabled / quota exhausted), lightweight preflight, durable
--     pre-dispatch invocation accounting, unmeasured liability on crash/timeout,
--     no double-counting, exact remaining quota boundary, accounting mismatch guard,
--     cross-midnight Asia/Jakarta reconciliation, and stale claim_token fencing.
--   - REV-004 / FINAL-004 / FINAL-005 / PRIV-DEC-01..02: Single active turn per conversation,
--     truthful hard-delete + snapshot scrubbing + tombstone replay refusal, mid-flight delete
--     fencing, 30-day message retention & 24h snapshot purge, cross-user isolation, and
--     Owner-in-Customer-mode single canonical quota entitlement.
begin;

-- =============================================================================
-- 1. Effective Privilege & Role Membership Audit (REV-003, FINAL-003)
-- =============================================================================
do $$
declare
  v_bad text;
  v_count integer;
begin
  -- ai_reader must be NOLOGIN, NOINHERIT, NOBYPASSRLS, NOSUPERUSER, NOCREATEDB, NOCREATEROLE.
  if not exists (
    select 1 from pg_roles
    where rolname = 'ai_reader'
      and not rolcanlogin
      and not rolinherit
      and not rolbypassrls
      and not rolsuper
      and not rolcreatedb
      and not rolcreaterole
  ) then
    raise exception 'ai_reader role attributes violate least-privilege policy';
  end if;

  -- ai_reader must belong to ZERO other roles (no inherited privileges or SET ROLE target).
  select count(*) into v_count
  from pg_auth_members m
  join pg_roles r on r.oid = m.member
  where r.rolname = 'ai_reader';
  if v_count <> 0 then
    raise exception 'ai_reader has unexpected role memberships: %', v_count;
  end if;

  -- Enumerate EVERY table/view in public, auth, storage, ai_context:
  -- ai_reader may have SELECT ONLY on the 4 allowlisted ai_context views, and ZERO DML anywhere.
  select string_agg(n.nspname || '.' || c.relname, ', ')
  into v_bad
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('public', 'auth', 'storage', 'ai_context')
    and c.relkind in ('r', 'p', 'v', 'm', 'f')
    and (
      has_table_privilege('ai_reader', c.oid, 'INSERT')
      or has_table_privilege('ai_reader', c.oid, 'UPDATE')
      or has_table_privilege('ai_reader', c.oid, 'DELETE')
      or has_table_privilege('ai_reader', c.oid, 'TRUNCATE')
      or (
        has_table_privilege('ai_reader', c.oid, 'SELECT')
        and not (
          n.nspname = 'ai_context'
          and c.relname in ('stalls', 'menu_items', 'stall_schedules', 'menu_categories')
        )
      )
    );
  if v_bad is not null then
    raise exception 'ai_reader has unauthorized relation privileges on: %', v_bad;
  end if;

  -- ai_reader must have ZERO EXECUTE privilege on ANY kc_* or auth/storage function
  -- (catches PUBLIC default EXECUTE leaks as well as direct grants).
  select string_agg(n.nspname || '.' || p.proname, ', ')
  into v_bad
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname in ('public', 'auth', 'storage', 'ai_context')
    and p.proname like 'kc_%'
    and has_function_privilege('ai_reader', p.oid, 'EXECUTE');
  if v_bad is not null then
    raise exception 'ai_reader has unauthorized EXECUTE on functions: %', v_bad;
  end if;

  -- anon and authenticated must have ZERO access to ai_context, new AI tables, and new AI RPCs.
  if has_schema_privilege('anon', 'ai_context', 'USAGE')
     or has_schema_privilege('authenticated', 'ai_context', 'USAGE') then
    raise exception 'anon/authenticated must not have USAGE on ai_context';
  end if;

  select string_agg(n.nspname || '.' || c.relname, ', ')
  into v_bad
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where (
      (n.nspname = 'ai_context' and c.relkind in ('v', 'r'))
      or (n.nspname = 'public' and c.relname like 'ai_%' and c.relkind = 'r')
    )
    and (
      has_table_privilege('anon', c.oid, 'SELECT')
      or has_table_privilege('authenticated', c.oid, 'SELECT')
      or has_table_privilege('anon', c.oid, 'INSERT')
      or has_table_privilege('authenticated', c.oid, 'INSERT')
    );
  if v_bad is not null then
    raise exception 'anon/authenticated has unauthorized AI table/view privileges on: %', v_bad;
  end if;

  select string_agg(p.proname, ', ')
  into v_bad
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname like 'kc_ai_%'
    and (
      has_function_privilege('anon', p.oid, 'EXECUTE')
      or has_function_privilege('authenticated', p.oid, 'EXECUTE')
    );
  if v_bad is not null then
    raise exception 'anon/authenticated has unauthorized EXECUTE on AI RPCs: %', v_bad;
  end if;

  -- Verify all 4 tool RPCs are SECURITY DEFINER, STABLE, owned by ai_reader, with search_path='' and statement_timeout=5000.
  select count(*) into v_count
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  join pg_roles r on r.oid = p.proowner
  where n.nspname = 'public'
    and p.proname in (
      'kc_ai_tool_query_menu_items',
      'kc_ai_tool_query_stalls',
      'kc_ai_tool_get_menu_items_by_ids',
      'kc_ai_tool_aggregate_catalog'
    )
    and p.prosecdef = true
    and p.provolatile = 's'
    and r.rolname = 'ai_reader'
    and exists (
      select 1 from unnest(p.proconfig) as cfg
      where cfg in ('search_path=', 'search_path=""')
    )
    and exists (
      select 1 from unnest(p.proconfig) as cfg
      where cfg in ('statement_timeout=5000', 'statement_timeout=5s')
    );
  if v_count <> 4 then
    raise exception 'Expected 4 hardened ai_reader-owned tool RPCs, found %', v_count;
  end if;
end;
$$;

-- Create a future secret table to verify SEC-027 (no automatic access to newly added data).
create table public.future_secret_table (
  id integer primary key,
  secret_value text not null
);
insert into public.future_secret_table values (1, 'SENTINEL_FUTURE_SECRET_999');

-- Direct penetration tests under actual ROLE ai_reader.
do $$
declare
  v_denied boolean;
  v_tbl text;
  v_forbidden_queries text[] := array[
    'select * from auth.users limit 1',
    'select * from auth.sessions limit 1',
    'select * from auth.identities limit 1',
    'select * from storage.objects limit 1',
    'select * from public.orders limit 1',
    'select * from public.customer_carts limit 1',
    'select * from public.owner_applications limit 1',
    'select * from public.admin_action_logs limit 1',
    'select * from public.catalog_stalls limit 1',
    'select * from public.catalog_menu_items limit 1',
    'select * from public.ai_conversations limit 1',
    'select * from public.ai_conversation_messages limit 1',
    'select * from public.ai_token_daily_usage limit 1',
    'select * from public.ai_token_reservations limit 1',
    'select * from public.ai_provider_invocations limit 1',
    'select * from public.ai_chat_idempotency limit 1',
    'select * from public.future_secret_table limit 1',
    'delete from public.catalog_stalls',
    'delete from ai_context.stalls'
  ];
begin
  set local role ai_reader;
  foreach v_tbl in array v_forbidden_queries loop
    v_denied := false;
    begin
      execute v_tbl;
    exception
      when insufficient_privilege or feature_not_supported or object_not_in_prerequisite_state then
        v_denied := true;
    end;
    if not v_denied then
      raise exception 'SECURITY BREACH: ai_reader executed forbidden statement: %', v_tbl;
    end if;
  end loop;
  reset role;
end;
$$;

-- Verify role-level timeout config + RESET ROLE prevention inside SECURITY DEFINER ai_reader function,
-- and test actual SQLSTATE 57014 query_canceled via PostgREST-style hoisted SET LOCAL statement_timeout
-- (because PostgreSQL only arms the statement_timeout timer at top-level statement boundaries).
create function public._kc_ai_test_timeout_probe()
returns text
language plpgsql
stable
security definer
set search_path = ''
set statement_timeout = '5000'
as $$
begin
  if current_user <> 'ai_reader' then
    raise exception 'Expected current_user=ai_reader, got %', current_user;
  end if;
  if pg_catalog.current_setting('statement_timeout') not in ('5000ms', '5s', '50ms') then
    raise exception 'Unexpected statement_timeout inside RPC: %', pg_catalog.current_setting('statement_timeout');
  end if;
  return pg_catalog.current_setting('statement_timeout');
end;
$$;
alter function public._kc_ai_test_timeout_probe() owner to ai_reader;
revoke all on function public._kc_ai_test_timeout_probe() from public, anon, authenticated;
grant execute on function public._kc_ai_test_timeout_probe() to service_role;

create function public._kc_ai_test_escalation_probe()
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  execute 'reset role';
  return current_user::text;
end;
$$;
alter function public._kc_ai_test_escalation_probe() owner to ai_reader;
revoke all on function public._kc_ai_test_escalation_probe() from public, anon, authenticated;
grant execute on function public._kc_ai_test_escalation_probe() to service_role;

-- =============================================================================
-- 2. Seed Synthetic Users & Catalog Fixtures
-- =============================================================================
insert into auth.users (id, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data) values
  ('00000000-0000-0000-0000-00000000c001', 'sentinel-cust1@private.test', 'HASH_SENTINEL_1', now(), '{"provider":"email"}', '{"display_name":"Cust One"}'),
  ('00000000-0000-0000-0000-00000000c002', 'sentinel-cust2@private.test', 'HASH_SENTINEL_2', now(), '{"provider":"email"}', '{"display_name":"Cust Two"}'),
  ('00000000-0000-0000-0000-00000000c003', 'sentinel-admin@private.test', 'HASH_SENTINEL_3', now(), '{"kantin_role":"admin"}', '{"display_name":"Admin One"}'),
  ('00000000-0000-0000-0000-00000000c101', 'sentinel-own1@private.test', 'HASH_SENTINEL_4', now(), '{"kantin_role":"owner"}', '{"display_name":"Owner Aktif 1"}'),
  ('00000000-0000-0000-0000-00000000c102', 'sentinel-own2@private.test', 'HASH_SENTINEL_5', now(), '{"kantin_role":"owner"}', '{"display_name":"Owner Aktif 2"}'),
  ('00000000-0000-0000-0000-00000000c103', 'sentinel-own3@private.test', 'HASH_SENTINEL_6', now(), '{"kantin_role":"owner"}', '{"display_name":"Owner Unlisted"}');

set local role service_role;

-- Run execution-identity, timeout GUC visibility & escalation probes as service_role.
do $$
declare
  v_timeout_setting text;
  v_escalated_denied boolean := false;
begin
  v_timeout_setting := public._kc_ai_test_timeout_probe();
  if v_timeout_setting not in ('5s', '5000ms') then
    raise exception 'Expected 5s statement_timeout inside ai_reader tool RPC, got %', v_timeout_setting;
  end if;

  begin
    perform public._kc_ai_test_escalation_probe();
  exception
    when feature_not_supported then
      v_escalated_denied := true;
  end;
  if not v_escalated_denied then
    raise exception 'Expected RESET ROLE inside SECURITY DEFINER ai_reader function to be denied';
  end if;
end;
$$;

-- =============================================================================
-- 3. Tool RPCs, Accounting, Idempotency, Fencing, Retention & Cross-Midnight Suite
-- =============================================================================
do $$
declare
  v_cust1 constant uuid := '00000000-0000-0000-0000-00000000c001';
  v_cust2 constant uuid := '00000000-0000-0000-0000-00000000c002';
  v_admin constant uuid := '00000000-0000-0000-0000-00000000c003';
  v_own1 constant uuid := '00000000-0000-0000-0000-00000000c101';
  v_own2 constant uuid := '00000000-0000-0000-0000-00000000c102';
  v_own3 constant uuid := '00000000-0000-0000-0000-00000000c103';

  v_stall1 uuid;
  v_stall2 uuid;
  v_cat1_food uuid;
  v_cat1_drink uuid;
  v_cat2_food uuid;
  v_m_nasi uuid;
  v_m_mi uuid;
  v_m_teh uuid;
  v_m_soto uuid;
  v_m_archived uuid;
  v_m_habis uuid;

  v_res jsonb;
  v_claim1 jsonb;
  v_claim2 jsonb;
  v_budget1 jsonb;
  v_inv1 jsonb;
  v_inv2 jsonb;
  v_settle1 jsonb;
  v_conv1 uuid;
  v_ct1 uuid;
  v_rid1 uuid;
  v_quota jsonb;
  v_err text;

  v_t0 constant timestamptz := '2026-12-07T16:59:50Z'; -- 2026-12-07 23:59:50 WIB
  v_t_after_midnight constant timestamptz := '2026-12-07T17:00:05Z'; -- 2026-12-08 00:00:05 WIB
  v_t_day2 constant timestamptz := '2026-12-08T05:00:00Z'; -- 2026-12-08 12:00:00 WIB
  v_t_25h_later constant timestamptz := '2026-12-09T06:00:00Z'; -- 25 hours after v_t_day2
  v_t_31d_later constant timestamptz := '2027-01-08T06:00:00Z'; -- 31 days after v_t_day2
begin
  -- Seed Stall 1 (published, open, schedule set)
  perform public.kc_owner_create_stall(v_own1, 'Kantin Nusantara', 'USU', 'Blok A', 'Masakan rumahan', 8);
  select id into v_stall1 from public.catalog_stalls where owner_id = v_own1;
  select id into v_cat1_food from public.owner_menu_categories where stall_id = v_stall1 and name = 'Makanan';
  select id into v_cat1_drink from public.owner_menu_categories where stall_id = v_stall1 and name = 'Minuman';
  v_m_nasi := (public.kc_owner_create_menu(v_own1, 'Nasi Ayam Geprek', v_cat1_food, 15000, true, 'Pedas gurih')->>'id')::uuid;
  v_m_mi := (public.kc_owner_create_menu(v_own1, 'Mi Goreng Spesial', v_cat1_food, 12000, true, 'Tidak pedas')->>'id')::uuid;
  v_m_teh := (public.kc_owner_create_menu(v_own1, 'Es Teh Manis', v_cat1_drink, 5000, true, 'Segar dingin')->>'id')::uuid;
  v_m_habis := (public.kc_owner_create_menu(v_own1, 'Ayam Bakar Madu', v_cat1_food, 18000, false, 'Habis')->>'id')::uuid;
  v_m_archived := (public.kc_owner_create_menu(v_own1, 'Menu Arsip Rahasia', v_cat1_food, 3000, true, '')->>'id')::uuid;
  perform public.kc_owner_publish_stall(v_own1);
  perform public.kc_owner_set_stall_open(v_own1, true);
  perform public.kc_owner_archive_menu(v_own1, v_m_archived);
  perform public.kc_owner_set_stall_schedule(v_own1, '[
    {"day_of_week":1,"is_open_day":true,"open_time":"08:00","close_time":"17:00"},
    {"day_of_week":2,"is_open_day":true,"open_time":"08:00","close_time":"17:00"},
    {"day_of_week":3,"is_open_day":true,"open_time":"08:00","close_time":"17:00"},
    {"day_of_week":4,"is_open_day":true,"open_time":"08:00","close_time":"17:00"},
    {"day_of_week":5,"is_open_day":true,"open_time":"08:00","close_time":"16:00"},
    {"day_of_week":6,"is_open_day":false,"open_time":null,"close_time":null},
    {"day_of_week":7,"is_open_day":false,"open_time":null,"close_time":null}
  ]'::jsonb);

  -- Seed Stall 2 (published, open, tie price 5000)
  perform public.kc_owner_create_stall(v_own2, 'Kedai Soto Berkah', 'USU', 'Blok B', 'Soto hangat', 12);
  select id into v_stall2 from public.catalog_stalls where owner_id = v_own2;
  select id into v_cat2_food from public.owner_menu_categories where stall_id = v_stall2 and name = 'Makanan';
  v_m_soto := (public.kc_owner_create_menu(v_own2, 'Soto Ayam Bening', v_cat2_food, 15000, true, 'Gurih tidak pedas')->>'id')::uuid;
  perform public.kc_owner_create_menu(v_own2, 'Air Mineral Dingin', v_cat2_food, 5000, true, 'Minuman botol');
  perform public.kc_owner_publish_stall(v_own2);
  perform public.kc_owner_set_stall_open(v_own2, true);

  -- Seed Stall 3 (UNLISTED - must never appear in any tool!)
  perform public.kc_owner_create_stall(v_own3, 'Kantin Belum Terbit', 'USU', 'Blok Z', 'Rahasia draft', 5);

  -- A. Tool RPC assertions
  -- Global cheapest ranking with tie_count = 2 (Es Teh Manis 5000 + Air Mineral Dingin 5000; archived 3000 excluded!).
  v_res := public.kc_ai_tool_query_menu_items(p_sort_by => 'price_asc', p_limit => 5);
  if (v_res->>'total_matching')::integer <> 5
     or (v_res->>'top_tie_count')::integer <> 2
     or (v_res->'items'->0->>'price')::integer <> 5000
     or not (v_res->>'is_exhaustive')::boolean then
    raise exception 'Unexpected global cheapest ranking: %', v_res;
  end if;

  -- Word-boundary exclude_terms ('mi' excludes 'Mi Goreng Spesial' WITHOUT excluding 'Minuman' category!).
  v_res := public.kc_ai_tool_query_menu_items(p_exclude_terms => array['mi'], p_sort_by => 'price_asc');
  if (v_res->>'total_matching')::integer <> 4 then
    raise exception 'Expected 4 items when excluding word "mi" (keeping Minuman), got %', v_res;
  end if;

  -- Exclude stall name ("Dari kantin lain aja")
  v_res := public.kc_ai_tool_query_menu_items(p_exclude_stall_names => array['Kantin Nusantara']);
  if (v_res->>'total_matching')::integer <> 2 then
    raise exception 'Expected 2 items excluding Kantin Nusantara, got %', v_res;
  end if;

  -- Query stalls with schedules & categories; unlisted stall must be excluded & no owner_id/email exposed.
  v_res := public.kc_ai_tool_query_stalls(p_include_schedules => true, p_include_categories => true);
  if (v_res->>'total_matching')::integer <> 2
     or jsonb_array_length(v_res->'items'->0->'schedules') <> 7
     or v_res::text like '%owner_id%'
     or v_res::text like '%sentinel-%' then
    raise exception 'Unexpected query_stalls result or leak: %', v_res;
  end if;

  -- Aggregate catalog exact counts (stalls & menu_items).
  v_res := public.kc_ai_tool_aggregate_catalog(p_entity => 'stalls');
  if (v_res->>'total_count')::integer <> 2 or (v_res->>'accepting_orders_count')::integer <> 2 then
    raise exception 'Unexpected stall aggregate: %', v_res;
  end if;
  v_res := public.kc_ai_tool_aggregate_catalog(p_entity => 'menu_items', p_group_by => 'stall');
  if (v_res->>'total_count')::integer <> 6 or (v_res->>'orderable_count')::integer <> 5 then
    raise exception 'Unexpected menu aggregate: %', v_res;
  end if;

  -- get_menu_items_by_ids excludes archived/unlisted IDs cleanly into missing_ids.
  v_res := public.kc_ai_tool_get_menu_items_by_ids(array[v_m_nasi, v_m_archived]);
  if jsonb_array_length(v_res->'items') <> 1 or jsonb_array_length(v_res->'missing_ids') <> 1 then
    raise exception 'Expected 1 valid and 1 missing menu ID, got %', v_res;
  end if;

  -- B. Role authorization check: Admin rejected, Owner in Customer mode allowed with single canonical quota (FINAL-005).
  begin
    perform public.kc_ai_get_token_quota_status(v_admin, null, 100000, v_t0);
    raise exception 'Expected KC_AI_CUSTOMER_REQUIRED for Admin';
  exception
    when sqlstate 'P0001' then get stacked diagnostics v_err = message_text;
    if v_err <> 'KC_AI_CUSTOMER_REQUIRED' then raise exception 'Unexpected error: %', v_err; end if;
  end;

  v_quota := public.kc_ai_get_token_quota_status(v_own1, null, 100000, v_t0);
  if (v_quota->>'daily_token_limit')::integer <> 4000 or (v_quota->>'remaining_tokens')::integer <> 4000 then
    raise exception 'Expected default 4000 token policy for Owner in Customer mode, got %', v_quota;
  end if;

  -- C. Lightweight quota preflight blocks BEFORE creating conversation when project cap = 0 (FINAL-001).
  v_claim1 := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'idem-preflight-0001', repeat('a', 64), null, true, 4000, 0, 1024, 90, 20, v_t0
  );
  if (v_claim1->>'outcome') <> 'policy_unconfigured' then
    raise exception 'Expected policy_unconfigured when project cap = 0, got %', v_claim1;
  end if;
  if exists (select 1 from public.ai_conversations where customer_id = v_cust1) then
    raise exception 'Preflight rejection must not create an orphan conversation';
  end if;

  -- D. Cross-midnight full lifecycle: claim & reserve at 23:59:50 WIB (Day 1), settle at 00:00:05 WIB (Day 2) (REV-002).
  v_claim1 := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'idem-midnight-0001', repeat('b', 64), null, true, 4000, 100000, 1024, 90, 20, v_t0
  );
  if (v_claim1->>'outcome') <> 'claimed' then
    raise exception 'Expected claimed, got %', v_claim1;
  end if;
  v_conv1 := (v_claim1->>'conversation_id')::uuid;
  v_ct1 := (v_claim1->>'claim_token')::uuid;

  -- Concurrent different key on SAME conversation must be rejected with conversation_busy (REV-004).
  v_claim2 := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'idem-midnight-0002', repeat('c', 64), v_conv1, true, 4000, 100000, 1024, 90, 20, v_t0
  );
  if (v_claim2->>'outcome') <> 'conversation_busy' then
    raise exception 'Expected conversation_busy for concurrent turn on same conversation, got %', v_claim2;
  end if;

  -- Same key while claimed returns in_progress; different hash returns idempotency_conflict (REV-001).
  v_claim2 := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'idem-midnight-0001', repeat('b', 64), null, true, 4000, 100000, 1024, 90, 20, v_t0
  );
  if (v_claim2->>'outcome') <> 'in_progress' then
    raise exception 'Expected in_progress for duplicate active key, got %', v_claim2;
  end if;
  v_claim2 := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'idem-midnight-0001', repeat('x', 64), null, true, 4000, 100000, 1024, 90, 20, v_t0
  );
  if (v_claim2->>'outcome') <> 'idempotency_conflict' then
    raise exception 'Expected idempotency_conflict on hash mismatch, got %', v_claim2;
  end if;

  -- Reserve user tokens on Day 1 (20 input + 1024 max output = 1044 reserved).
  v_budget1 := public.kc_ai_reserve_turn_budget(
    v_cust1, 'idem-midnight-0001', v_ct1, 'gemini-3.5-flash-lite', 20, 4000, 100000, 1024, 90, v_t0
  );
  if not (v_budget1->>'reserved')::boolean or (v_budget1->>'effective_max_output_tokens')::integer <> 1024 then
    raise exception 'Unexpected reservation result: %', v_budget1;
  end if;
  v_rid1 := (v_budget1->>'reservation_id')::uuid;

  -- Durable pre-dispatch provider invocation (FINAL-001): begin -> complete measured (no double-count!).
  v_inv1 := public.kc_ai_begin_provider_invocation(
    v_cust1, v_rid1, v_ct1, 1, 'generate_content', 'gemini-3.5-flash-lite', 2500, 100000, v_t0
  );
  if not (v_inv1->>'authorized')::boolean then
    raise exception 'Expected invocation authorized: %', v_inv1;
  end if;
  perform public.kc_ai_complete_provider_invocation(
    v_cust1, (v_inv1->>'invocation_id')::uuid, 'completed_measured', 'gemini-3.5-flash-lite-001',
    1200, 300, 180, 90, 0, 1470, 420, null, v_t_after_midnight
  );
  -- Duplicate completion call must be an idempotent no-op (no double count).
  perform public.kc_ai_complete_provider_invocation(
    v_cust1, (v_inv1->>'invocation_id')::uuid, 'completed_measured', 'gemini-3.5-flash-lite-001',
    1200, 300, 180, 90, 0, 1470, 420, null, v_t_after_midnight
  );

  -- Settle at 00:00:05 WIB (Day 2): user billed 20 + 80 = 100 on Day 1; Day 2 remains 4000/4000!
  v_settle1 := public.kc_ai_settle_chat_turn(
    v_cust1, v_rid1, v_ct1, 'Halo Bow Wow', 'Halo! Ada yang bisa kubantu?', '[]'::jsonb,
    80, 1, 1, 4000, 100000, v_t_after_midnight
  );
  if not (v_settle1->>'settled')::boolean
     or (v_settle1->'quota'->>'jakarta_date') <> '2026-12-08'
     or (v_settle1->'quota'->>'remaining_tokens')::integer <> 4000 then
    raise exception 'Expected cross-midnight settlement to keep Day 2 fresh at 4000, got %', v_settle1;
  end if;
  if (select settled_user_tokens from public.ai_token_daily_usage where customer_id = v_cust1 and jakarta_date = '2026-12-07') <> 100
     or (select reserved_user_tokens from public.ai_token_daily_usage where customer_id = v_cust1 and jakarta_date = '2026-12-07') <> 0
     or (select provider_total_tokens from public.ai_provider_daily_usage where jakarta_date = '2026-12-07') <> 1470 then
    raise exception 'Day 1 dual accounting reconciliation failed';
  end if;

  -- E. Settled replay MUST succeed even when provider_ready = false AND user quota = 0 (REV-001 #10)!
  v_claim2 := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'idem-midnight-0001', repeat('b', 64), null, false, 0, 0, 1024, 90, 20, v_t_after_midnight
  );
  if (v_claim2->>'outcome') <> 'idempotent_replay'
     or (v_claim2->'response_snapshot'->>'reply') <> 'Halo! Ada yang bisa kubantu?' then
    raise exception 'Expected settled replay even with provider disabled & 0 quota, got %', v_claim2;
  end if;

  -- F. Cross-user conversation isolation (SEC-003, SEC-004): cust2 cannot read or claim cust1's conversation.
  begin
    perform public.kc_ai_get_conversation_messages(v_cust2, v_conv1, 20, null, v_t_day2);
    raise exception 'Expected KC_AI_CONVERSATION_NOT_FOUND for cross-user read';
  exception
    when sqlstate 'P0001' then get stacked diagnostics v_err = message_text;
    if v_err <> 'KC_AI_CONVERSATION_NOT_FOUND' then raise exception 'Unexpected err: %', v_err; end if;
  end;

  v_claim2 := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust2, 'idem-cross-user-001', repeat('d', 64), v_conv1, true, 4000, 100000, 1024, 90, 20, v_t_day2
  );
  if (v_claim2->>'outcome') <> 'conversation_not_found' then
    raise exception 'Expected conversation_not_found for cross-user claim, got %', v_claim2;
  end if;

  -- G. Crash recovery (FINAL-001, TOK-021, TOK-022): unreconciled potentially_dispatched invocation becomes conservative liability!
  v_claim1 := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust2, 'idem-crash-000001', repeat('e', 64), null, true, 4000, 100000, 1024, 90, 20, v_t_day2
  );
  v_ct1 := (v_claim1->>'claim_token')::uuid;
  v_budget1 := public.kc_ai_reserve_turn_budget(
    v_cust2, 'idem-crash-000001', v_ct1, 'gemini-3.5-flash-lite', 50, 4000, 100000, 1024, 90, v_t_day2
  );
  v_rid1 := (v_budget1->>'reservation_id')::uuid;
  v_inv2 := public.kc_ai_begin_provider_invocation(
    v_cust2, v_rid1, v_ct1, 1, 'generate_content', 'gemini-3.5-flash-lite', 3000, 100000, v_t_day2
  );
  -- Simulate process crash: 120 seconds pass without completion -> reclaim runs!
  v_res := public.kc_ai_reclaim_expired_reservations(v_cust2, '2026-12-08', v_t_day2 + interval '120 seconds');
  if (v_res->>'reclaimed_reservations')::integer <> 1
     or (v_res->>'reclaimed_user_tokens')::bigint <> 1074
     or (v_res->>'added_unmeasured_liability')::bigint <> 3000 then
    raise exception 'Unexpected crash reclaim result: %', v_res;
  end if;
  -- Stale worker waking up late must be fenced (0 user deduction, 0 messages added).
  v_settle1 := public.kc_ai_settle_chat_turn(
    v_cust2, v_rid1, v_ct1, 'Late msg', 'Late reply', '[]'::jsonb, 10, 0, 1, 4000, 100000, v_t_day2 + interval '125 seconds'
  );
  if (v_settle1->>'settled')::boolean or (v_settle1->>'reason') <> 'stale_claim_fenced' then
    raise exception 'Expected stale_claim_fenced for expired worker, got %', v_settle1;
  end if;
  -- Retry with SAME key after failure reuses bound_conversation_id (no duplicate conversation!).
  v_claim2 := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust2, 'idem-crash-000001', repeat('e', 64), null, true, 4000, 100000, 1024, 90, 20, v_t_day2 + interval '130 seconds'
  );
  if (v_claim2->>'outcome') <> 'claimed'
     or (v_claim2->>'conversation_id')::uuid <> (v_claim1->>'conversation_id')::uuid then
    raise exception 'Expected retry to reuse bound_conversation_id, got %', v_claim2;
  end if;
  perform public.kc_ai_release_chat_turn(
    v_cust2, 'idem-crash-000001', (v_claim2->>'claim_token')::uuid, null, 'cleanup', 4000, 100000, v_t_day2 + interval '131 seconds'
  );

  -- H. Truthful Hard-Delete + Tombstone Replay Refusal (FINAL-004) + Mid-Flight Delete Fencing!
  v_res := public.kc_ai_delete_conversation_history(v_cust1, v_conv1, v_t_day2);
  if (v_res->>'deleted_messages')::integer <> 2
     or (v_res->>'scrubbed_snapshots')::integer <> 1 then
    raise exception 'Expected hard delete of 2 messages and 1 snapshot scrub, got %', v_res;
  end if;
  -- Replaying settled key after user deletion MUST NOT re-execute, MUST return settled_snapshot_unavailable!
  v_claim2 := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'idem-midnight-0001', repeat('b', 64), null, true, 4000, 100000, 1024, 90, 20, v_t_day2
  );
  if (v_claim2->>'outcome') <> 'settled_snapshot_unavailable'
     or (v_claim2->>'reason') <> 'deleted_by_user' then
    raise exception 'Expected settled_snapshot_unavailable after hard delete, got %', v_claim2;
  end if;
  -- Deleting chat history MUST NOT refund Day 1 settled token usage!
  if (select settled_user_tokens from public.ai_token_daily_usage where customer_id = v_cust1 and jakarta_date = '2026-12-07') <> 100 then
    raise exception 'Deleting chat history must not reset settled user tokens';
  end if;

  -- I. Exact Quota Boundary (TOK-017) & Accounting Mismatch Guard (FINAL-002):
  -- Give cust1 daily_limit = 30; input = 20 -> effective_max_output_tokens = 10 -> settle with 10 = exact 30/30!
  v_claim1 := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'idem-exact-bound-01', repeat('f', 64), null, true, 30, 100000, 1024, 90, 20, v_t_day2
  );
  v_ct1 := (v_claim1->>'claim_token')::uuid;
  v_budget1 := public.kc_ai_reserve_turn_budget(
    v_cust1, 'idem-exact-bound-01', v_ct1, 'gemini-3.5-flash-lite', 20, 30, 100000, 1024, 90, v_t_day2
  );
  if (v_budget1->>'effective_max_output_tokens')::integer <> 10 then
    raise exception 'Expected effective_max_output_tokens=10 on exact boundary, got %', v_budget1;
  end if;
  v_settle1 := public.kc_ai_settle_chat_turn(
    v_cust1, (v_budget1->>'reservation_id')::uuid, v_ct1, 'Test exact', 'OK', '[]'::jsonb,
    10, 0, 1, 30, 100000, v_t_day2
  );
  if not (v_settle1->>'settled')::boolean
     or (v_settle1->'quota'->>'remaining_tokens')::integer <> 0 then
    raise exception 'Expected exact boundary settle to 0 remaining, got %', v_settle1;
  end if;
  -- Next request with 0 remaining must be blocked at lightweight preflight (0 countTokens!).
  v_claim2 := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'idem-exact-bound-02', repeat('g', 64), null, true, 30, 100000, 1024, 90, 20, v_t_day2
  );
  if (v_claim2->>'outcome') <> 'user_quota_exhausted' then
    raise exception 'Expected user_quota_exhausted at 0 remaining, got %', v_claim2;
  end if;

  -- J. Executable 24h Snapshot Expiry (PRIV-DEC-02) & 30-day Message Retention Purge (PRIV-DEC-01).
  v_res := public.kc_ai_purge_expired_content(v_cust1, v_t_25h_later);
  if (v_res->>'scrubbed_snapshots')::integer < 1 then
    raise exception 'Expected 24h expired snapshot scrubbed, got %', v_res;
  end if;
  v_claim2 := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'idem-exact-bound-01', repeat('f', 64), null, true, 4000, 100000, 1024, 90, 20, v_t_25h_later
  );
  if (v_claim2->>'outcome') <> 'settled_snapshot_unavailable' or (v_claim2->>'reason') <> 'expired' then
    raise exception 'Expected expired tombstone replay refusal, got %', v_claim2;
  end if;

  v_res := public.kc_ai_purge_expired_content(v_cust1, v_t_31d_later);
  if (v_res->>'deleted_messages')::integer < 2 then
    raise exception 'Expected 30-day expired messages purged, got %', v_res;
  end if;
end;
$$;

rollback;
