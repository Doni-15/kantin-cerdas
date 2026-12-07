-- =============================================================================
-- Bow Wow Multi-Conversation Management & Pagination SQL Verification Suite
-- Covers:
--   - CHAT-004, CHAT-007, CHAT-008, CHAT-009, CHAT-010, CHAT-011, CHAT-014,
--     CHAT-015, CHAT-019, CHAT-020, CHAT-021, CHAT-025, CHAT-026, CHAT-027,
--     CHAT-030, CHAT-031, CHAT-032
--   - MC-001 (exact message keyset pagination including odd limits & expires_at)
--   - MC-004 (expired & deleted conversations blocked from direct reopening/rename)
--   - Decision 1 (rename preserves updated_at & activity ordering)
--   - Decision 3 (Unicode 1..80 char_length consistency)
--   - Security: service_role-only privileges; anon/authenticated/ai_reader denied.
-- =============================================================================

begin;

-- 1. Privilege Enforcement: anon, authenticated, ai_reader MUST NOT have EXECUTE
do $$
declare
  v_role text;
  v_sig text;
begin
  foreach v_role in array array['anon', 'authenticated', 'ai_reader'] loop
    foreach v_sig in array array[
      'public.kc_ai_list_conversations_page(uuid,text,integer,timestamp with time zone,uuid,timestamp with time zone)',
      'public.kc_ai_get_conversation_messages_page(uuid,uuid,integer,integer,text,uuid,timestamp with time zone)',
      'public.kc_ai_rename_conversation(uuid,uuid,text,timestamp with time zone)'
    ] loop
      if has_function_privilege(v_role, v_sig, 'EXECUTE') then
        raise exception 'Security breach: role % has EXECUTE on %', v_role, v_sig;
      end if;
    end loop;
  end loop;

  if not has_function_privilege(
    'service_role',
    'public.kc_ai_list_conversations_page(uuid,text,integer,timestamp with time zone,uuid,timestamp with time zone)',
    'EXECUTE'
  ) or not has_function_privilege(
    'service_role',
    'public.kc_ai_get_conversation_messages_page(uuid,uuid,integer,integer,text,uuid,timestamp with time zone)',
    'EXECUTE'
  ) or not has_function_privilege(
    'service_role',
    'public.kc_ai_rename_conversation(uuid,uuid,text,timestamp with time zone)',
    'EXECUTE'
  ) then
    raise exception 'service_role missing EXECUTE on new conversation management RPCs';
  end if;
end;
$$;

-- 2. Seed synthetic customers as owner role, then execute all behavioral tests strictly as service_role
insert into auth.users (id, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data) values
  ('31111111-1111-4111-8111-111111111111', 'conv_cust1@kampus.test', 'HASH_MC_1', now(), '{"provider":"email"}', '{"display_name":"Mahasiswa MultiChat 1"}'),
  ('32222222-2222-4222-8222-222222222222', 'conv_cust2@kampus.test', 'HASH_MC_2', now(), '{"provider":"email"}', '{"display_name":"Mahasiswa MultiChat 2"}')
on conflict (id) do nothing;

set local role service_role;

-- End-to-End Behavioral, Pagination, Search, Rename, Expiry & Isolation Suite
do $$
declare
  v_cust1 uuid := '31111111-1111-4111-8111-111111111111';
  v_cust2 uuid := '32222222-2222-4222-8222-222222222222';
  v_t0 timestamptz := '2026-12-07 05:00:00+00'; -- 12:00 WIB
  v_t1 timestamptz := '2026-12-07 06:00:00+00';
  v_t2 timestamptz := '2026-12-07 07:00:00+00';
  v_t3 timestamptz := '2026-12-07 08:00:00+00';
  v_t_31d timestamptz := '2027-01-08 05:00:00+00';
  v_claim jsonb;
  v_budget jsonb;
  v_settle jsonb;
  v_conv_a uuid;
  v_conv_b uuid;
  v_conv_c uuid;
  v_conv_empty uuid;
  v_page1 jsonb;
  v_page2 jsonb;
  v_search jsonb;
  v_renamed jsonb;
  v_msg_p1 jsonb;
  v_msg_p2 jsonb;
  v_msg_p3 jsonb;
  v_all_ids uuid[];
  v_expected_ids uuid[];
  v_orig_updated_a timestamptz;
  v_err text;
  v_i integer;
begin
  -- Helper sequence: create 3 conversations for cust1 at distinct timestamps
  -- Conv A at v_t0 (with 3 turns = 6 messages to test MC-001 odd-limit pagination!)
  v_claim := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'mc-conv-a-t1', repeat('1', 64), null, true, 4000, 100000, 1024, 90, 20, v_t0
  );
  v_conv_a := (v_claim->>'conversation_id')::uuid;
  v_budget := public.kc_ai_reserve_turn_budget(
    v_cust1, 'mc-conv-a-t1', (v_claim->>'claim_token')::uuid, 'gemini-3.5-flash-lite', 20, 4000, 100000, 1024, 90, v_t0
  );
  v_settle := public.kc_ai_settle_chat_turn(
    v_cust1, (v_budget->>'reservation_id')::uuid, (v_claim->>'claim_token')::uuid,
    'Rekomendasi makan siang 100% hemat', 'Ini menu hemat 1.', '[]'::jsonb,
    30, 0, 1, 4000, 100000, v_t0
  );
  if not (v_settle->>'settled')::boolean then
    raise exception 'Failed settling conv A turn 1: %', v_settle;
  end if;

  for v_i in 2..3 loop
    v_claim := public.kc_ai_lookup_or_claim_chat_turn(
      v_cust1, 'mc-conv-a-t' || v_i, repeat(v_i::text, 64), v_conv_a, true, 4000, 100000, 1024, 90, 20,
      v_t0 + make_interval(mins => v_i)
    );
    v_budget := public.kc_ai_reserve_turn_budget(
      v_cust1, 'mc-conv-a-t' || v_i, (v_claim->>'claim_token')::uuid, 'gemini-3.5-flash-lite', 15, 4000, 100000, 1024, 90,
      v_t0 + make_interval(mins => v_i)
    );
    v_settle := public.kc_ai_settle_chat_turn(
      v_cust1, (v_budget->>'reservation_id')::uuid, (v_claim->>'claim_token')::uuid,
      'Pertanyaan lanjutan A turn ' || v_i, 'Jawaban A turn ' || v_i, '[]'::jsonb,
      25, 0, 1, 4000, 100000, v_t0 + make_interval(mins => v_i)
    );
  end loop;
  select updated_at into v_orig_updated_a from public.ai_conversations where id = v_conv_a;

  -- Conv B at v_t1
  v_claim := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'mc-conv-b-t1', repeat('4', 64), null, true, 4000, 100000, 1024, 90, 20, v_t1
  );
  v_conv_b := (v_claim->>'conversation_id')::uuid;
  v_budget := public.kc_ai_reserve_turn_budget(
    v_cust1, 'mc-conv-b-t1', (v_claim->>'claim_token')::uuid, 'gemini-3.5-flash-lite', 20, 4000, 100000, 1024, 90, v_t1
  );
  perform public.kc_ai_settle_chat_turn(
    v_cust1, (v_budget->>'reservation_id')::uuid, (v_claim->>'claim_token')::uuid,
    'Minuman segar bawah Rp10.000', 'Ada Es Teh dan Jus Jeruk.', '[]'::jsonb,
    30, 0, 1, 4000, 100000, v_t1
  );

  -- Conv C at v_t2
  v_claim := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'mc-conv-c-t1', repeat('5', 64), null, true, 4000, 100000, 1024, 90, 20, v_t2
  );
  v_conv_c := (v_claim->>'conversation_id')::uuid;
  v_budget := public.kc_ai_reserve_turn_budget(
    v_cust1, 'mc-conv-c-t1', (v_claim->>'claim_token')::uuid, 'gemini-3.5-flash-lite', 20, 4000, 100000, 1024, 90, v_t2
  );
  perform public.kc_ai_settle_chat_turn(
    v_cust1, (v_budget->>'reservation_id')::uuid, (v_claim->>'claim_token')::uuid,
    'Kantin blok B yang buka', 'Kantin Bu Ani buka.', '[]'::jsonb,
    30, 0, 1, 4000, 100000, v_t2
  );

  -- Create a 0-turn failed conversation (claimed then released) -> MUST NOT appear in list! (CHAT-031)
  v_claim := public.kc_ai_lookup_or_claim_chat_turn(
    v_cust1, 'mc-conv-failed-t1', repeat('6', 64), null, true, 4000, 100000, 1024, 90, 20, v_t3
  );
  v_conv_empty := (v_claim->>'conversation_id')::uuid;
  perform public.kc_ai_release_chat_turn(
    v_cust1, 'mc-conv-failed-t1', (v_claim->>'claim_token')::uuid, null, 'provider_error', 4000, 100000, v_t3
  );

  -- 2A. List pagination + latest-activity ordering (CHAT-015, CHAT-032) + excludes 0-turn failed row
  v_page1 := public.kc_ai_list_conversations_page(v_cust1, null, 2, null, null, v_t3);
  if (v_page1->>'total_count')::integer <> 3
     or not (v_page1->>'has_more')::boolean
     or jsonb_array_length(v_page1->'conversations') <> 2
     or (v_page1->'conversations'->0->>'id')::uuid <> v_conv_c
     or (v_page1->'conversations'->1->>'id')::uuid <> v_conv_b then
    raise exception 'Unexpected list page 1: %', v_page1;
  end if;

  v_page2 := public.kc_ai_list_conversations_page(
    v_cust1, null, 2,
    (v_page1->'next_cursor'->>'updated_at')::timestamptz,
    (v_page1->'next_cursor'->>'id')::uuid,
    v_t3
  );
  if (v_page2->>'has_more')::boolean
     or jsonb_array_length(v_page2->'conversations') <> 1
     or (v_page2->'conversations'->0->>'id')::uuid <> v_conv_a then
    raise exception 'Unexpected list page 2: %', v_page2;
  end if;

  -- 2B. Escaped literal ILIKE search across ALL pages (CHAT-014, CHAT-032)
  -- Searching '100%' MUST match Conv A (which is on page 2!) literally, NOT act as wildcard!
  v_search := public.kc_ai_list_conversations_page(v_cust1, '100%', 1, null, null, v_t3);
  if (v_search->>'total_count')::integer <> 1
     or jsonb_array_length(v_search->'conversations') <> 1
     or (v_search->'conversations'->0->>'id')::uuid <> v_conv_a then
    raise exception 'Expected literal escaped search across pages to match only Conv A: %', v_search;
  end if;

  -- 2C. Rename Conv A with Unicode (80 code points exact boundary) + preserves updated_at! (CHAT-009, Decision 1, Decision 3)
  v_renamed := public.kc_ai_rename_conversation(
    v_cust1, v_conv_a, '  🍜 ' || repeat('a', 78) || '  ', v_t3
  );
  if char_length(v_renamed->'conversation'->>'title') <> 80 then
    raise exception 'Expected exact 80 Unicode code point title, got len=%',
      char_length(v_renamed->'conversation'->>'title');
  end if;
  if (v_renamed->'conversation'->>'updated_at')::timestamptz <> v_orig_updated_a then
    raise exception 'Decision 1 violation: rename mutated updated_at!';
  end if;

  -- Verify Conv A stays at bottom after rename (does NOT jump above Conv C / Conv B!)
  v_page1 := public.kc_ai_list_conversations_page(v_cust1, null, 3, null, null, v_t3);
  if (v_page1->'conversations'->0->>'id')::uuid <> v_conv_c
     or (v_page1->'conversations'->2->>'id')::uuid <> v_conv_a then
    raise exception 'Decision 1 violation: rename altered activity ordering: %', v_page1;
  end if;

  -- 2D. Reject invalid titles: empty, whitespace-only, >80 code points, control chars (CHAT-010)
  foreach v_err in array array['', '   ', repeat('🍜', 81), E'Judul\nBaru', E'Tab\tJudul'] loop
    begin
      perform public.kc_ai_rename_conversation(v_cust1, v_conv_a, v_err, v_t3);
      raise exception 'Expected KC_AI_INVALID_INPUT for title=%', v_err;
    exception
      when sqlstate 'P0001' then
        if sqlerrm <> 'KC_AI_INVALID_INPUT' then
          raise exception 'Expected KC_AI_INVALID_INPUT, got %', sqlerrm;
        end if;
    end;
  end loop;

  -- 2E. Cross-user authorization checks (CHAT-019, CHAT-020, CHAT-021)
  if jsonb_array_length((public.kc_ai_list_conversations_page(v_cust2, null, 20, null, null, v_t3))->'conversations') <> 0 then
    raise exception 'CHAT-019 violation: cust2 saw cust1 conversations';
  end if;

  begin
    perform public.kc_ai_get_conversation_messages_page(v_cust2, v_conv_a, 10, null, null, null, v_t3);
    raise exception 'CHAT-019 violation: cust2 read cust1 messages';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'KC_AI_CONVERSATION_NOT_FOUND' then raise exception 'Unexpected error: %', sqlerrm; end if;
  end;

  begin
    perform public.kc_ai_rename_conversation(v_cust2, v_conv_a, 'Hacked', v_t3);
    raise exception 'CHAT-020 violation: cust2 renamed cust1 conversation';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'KC_AI_CONVERSATION_NOT_FOUND' then raise exception 'Unexpected error: %', sqlerrm; end if;
  end;

  begin
    perform public.kc_ai_delete_conversation_history(v_cust2, v_conv_a, v_t3);
    raise exception 'CHAT-021 violation: cust2 deleted cust1 conversation';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'KC_AI_CONVERSATION_NOT_FOUND' then raise exception 'Unexpected error: %', sqlerrm; end if;
  end;

  -- 2F. MC-001 Exact Message Keyset Pagination with ODD page limit (limit = 3 across 6 messages -> 2 pages, 0 skipped, 0 dupes!)
  v_msg_p1 := public.kc_ai_get_conversation_messages_page(v_cust1, v_conv_a, 3, null, null, null, v_t3);
  if not (v_msg_p1->>'has_more')::boolean
     or jsonb_array_length(v_msg_p1->'messages') <> 3
     or (v_msg_p1->'messages'->0->>'expires_at') is null then
    raise exception 'Unexpected msg page 1: %', v_msg_p1;
  end if;
  -- Page 1 must contain [(2, assistant), (3, user), (3, assistant)] in chronological order
  if (v_msg_p1->'messages'->0->>'turn_index')::integer <> 2
     or (v_msg_p1->'messages'->0->>'role') <> 'assistant'
     or (v_msg_p1->'messages'->2->>'turn_index')::integer <> 3
     or (v_msg_p1->'messages'->2->>'role') <> 'assistant' then
    raise exception 'Wrong boundary ordering on msg page 1: %', v_msg_p1;
  end if;

  v_msg_p2 := public.kc_ai_get_conversation_messages_page(
    v_cust1, v_conv_a, 3,
    (v_msg_p1->'next_cursor'->>'before_turn_index')::integer,
    (v_msg_p1->'next_cursor'->>'before_role'),
    (v_msg_p1->'next_cursor'->>'before_id')::uuid,
    v_t3
  );
  if (v_msg_p2->>'has_more')::boolean
     or jsonb_array_length(v_msg_p2->'messages') <> 3 then
    raise exception 'Unexpected msg page 2: %', v_msg_p2;
  end if;
  -- Page 2 must contain [(1, user), (1, assistant), (2, user)] — ZERO skipped (2, user)!
  if (v_msg_p2->'messages'->0->>'turn_index')::integer <> 1
     or (v_msg_p2->'messages'->0->>'role') <> 'user'
     or (v_msg_p2->'messages'->2->>'turn_index')::integer <> 2
     or (v_msg_p2->'messages'->2->>'role') <> 'user' then
    raise exception 'MC-001 skipped/corrupted message on odd boundary page 2: %', v_msg_p2;
  end if;

  select array_agg((el->>'id')::uuid order by ord)
  into v_all_ids
  from (
    select el, row_number() over () as ord
    from (
      select el from jsonb_array_elements(v_msg_p2->'messages') el
      union all
      select el from jsonb_array_elements(v_msg_p1->'messages') el
    ) combined
  ) numbered;

  select array_agg(id order by turn_index asc, case when role = 'user' then 0 else 1 end asc, id asc)
  into v_expected_ids
  from public.ai_conversation_messages
  where conversation_id = v_conv_a;

  if v_all_ids <> v_expected_ids then
    raise exception 'MC-001 combined pages did not match exact chronological order: got %, expected %', v_all_ids, v_expected_ids;
  end if;

  -- Also verify backward-compatible before_turn_index-only call works cleanly
  v_msg_p3 := public.kc_ai_get_conversation_messages_page(v_cust1, v_conv_a, 10, 3, null, null, v_t3);
  if jsonb_array_length(v_msg_p3->'messages') <> 4 then
    raise exception 'Expected 4 messages before turn 3, got %', v_msg_p3;
  end if;

  -- 2G. Deleted & 0-turn conversations cannot be reopened or renamed via direct API (Section 5)
  perform public.kc_ai_delete_conversation_history(v_cust1, v_conv_b, v_t3);
  begin
    perform public.kc_ai_get_conversation_messages_page(v_cust1, v_conv_b, 20, null, null, null, v_t3);
    raise exception 'Expected KC_AI_CONVERSATION_DELETED on reopening deleted conv';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'KC_AI_CONVERSATION_DELETED' then raise exception 'Unexpected error: %', sqlerrm; end if;
  end;

  begin
    perform public.kc_ai_rename_conversation(v_cust1, v_conv_b, 'New Name', v_t3);
    raise exception 'Expected KC_AI_CONVERSATION_DELETED on renaming deleted conv';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'KC_AI_CONVERSATION_DELETED' then raise exception 'Unexpected error: %', sqlerrm; end if;
  end;

  begin
    perform public.kc_ai_get_conversation_messages_page(v_cust1, v_conv_empty, 20, null, null, null, v_t3);
    raise exception 'Expected KC_AI_CONVERSATION_NOT_FOUND on opening 0-turn failed conv';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'KC_AI_CONVERSATION_NOT_FOUND' then raise exception 'Unexpected error: %', sqlerrm; end if;
  end;

  -- 2H. Delete Conv B did NOT delete Conv A/C and did NOT refund settled quota (CHAT-011, CHAT-025, CHAT-027)
  if (select settled_user_tokens from public.ai_token_daily_usage where customer_id = v_cust1 and jakarta_date = '2026-12-07') <> 230 then
    raise exception 'Quota accounting changed after rename/delete/list/read!';
  end if;

  -- 2I. 30-day Expired conversations disappear from list AND cannot be reopened or renamed (CHAT-030, MC-004, Section 5)
  v_page1 := public.kc_ai_list_conversations_page(v_cust1, null, 20, null, null, v_t_31d);
  if (v_page1->>'total_count')::integer <> 0
     or jsonb_array_length(v_page1->'conversations') <> 0 then
    raise exception 'CHAT-030 violation: expired conversations still returned: %', v_page1;
  end if;

  begin
    perform public.kc_ai_get_conversation_messages_page(v_cust1, v_conv_a, 20, null, null, null, v_t_31d);
    raise exception 'Section 5 violation: expired conversation reopened via direct RPC';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'KC_AI_CONVERSATION_NOT_FOUND' then raise exception 'Unexpected error: %', sqlerrm; end if;
  end;

  begin
    perform public.kc_ai_rename_conversation(v_cust1, v_conv_a, 'Revive?', v_t_31d);
    raise exception 'Section 5 violation: expired conversation renamed via direct RPC';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'KC_AI_CONVERSATION_NOT_FOUND' then raise exception 'Unexpected error: %', sqlerrm; end if;
  end;
end;
$$;

rollback;
