-- =============================================================================
-- KANTIN CERDAS — BOW WOW
-- Multi-Conversation Management & Message Pagination RPCs (Additive Migration)
--
-- Scope:
--   1. public.kc_ai_list_conversations_page:
--      - Retained-only authorized listing (excludes deleted, 0-turn failed claims,
--        and 30-day expired conversations).
--      - Deterministic escaped case-insensitive title search across ALL retained
--        conversations of the customer before keyset pagination.
--      - Keyset cursor pagination ordered strictly by (updated_at desc, id desc).
--   2. public.kc_ai_get_conversation_messages_page:
--      - Ownership, non-deleted (KC_AI_CONVERSATION_DELETED), and retained-only
--        direct-API protection (expired conversations cannot be reopened).
--      - Exact tuple keyset pagination (turn_index, role_rank, id) preventing
--        skipped/duplicated messages even for odd page limits (MC-001), while
--        preserving backward compatibility for before_turn_index-only callers.
--      - Exposes per-message expires_at so client caches enforce server TTL (MC-004).
--   3. public.kc_ai_rename_conversation:
--      - Ownership, non-deleted, and retained-only validation.
--      - Unicode-consistent 1..80 code-point title validation without control chars.
--      - Updates title ONLY and preserves updated_at (Decision 1 / CHAT-015).
--
-- Privileges:
--   - All new RPCs are service_role-only (explicitly revoked from public, anon,
--     authenticated, and ai_reader).
-- =============================================================================

begin;

create function public.kc_ai_list_conversations_page(
  p_customer_id uuid,
  p_search text default null,
  p_limit integer default 20,
  p_before_updated_at timestamptz default null,
  p_before_id uuid default null,
  p_now timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_limit integer := least(greatest(coalesce(p_limit, 20), 1), 50);
  v_search text := null;
  v_escaped text := null;
  v_total_count integer := 0;
  v_has_more boolean := false;
  v_items jsonb := '[]'::jsonb;
  v_last_updated_at timestamptz := null;
  v_last_id uuid := null;
begin
  perform public.kc_ai_require_customer(p_customer_id);

  if (p_before_updated_at is null) <> (p_before_id is null) then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  if p_search is not null then
    if p_search ~ '[\x00-\x1F\x7F]' then
      raise exception 'KC_AI_INVALID_INPUT'
        using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
    end if;
    v_search := nullif(btrim(p_search), '');
    if v_search is not null then
      if char_length(v_search) > 100 then
        raise exception 'KC_AI_INVALID_INPUT'
          using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
      end if;
      v_escaped := replace(replace(replace(v_search, '\', '\\'), '%', '\%'), '_', '\_');
    end if;
  end if;

  -- Enforce per-customer retention purge before listing retained conversations.
  perform public.kc_ai_purge_expired_content(p_customer_id, v_now);

  -- Count all authorized retained conversations matching search across all pages.
  select count(*)::integer
  into v_total_count
  from public.ai_conversations c
  where c.customer_id = p_customer_id
    and not c.is_deleted
    and c.turn_count > 0
    and exists (
      select 1
      from public.ai_conversation_messages m
      where m.conversation_id = c.id
        and m.customer_id = p_customer_id
        and m.expires_at > v_now
    )
    and (v_escaped is null or coalesce(c.title, '') ilike ('%' || v_escaped || '%') escape '\');

  with matched as (
    select c.id, c.title, c.turn_count, c.created_at, c.updated_at
    from public.ai_conversations c
    where c.customer_id = p_customer_id
      and not c.is_deleted
      and c.turn_count > 0
      and exists (
        select 1
        from public.ai_conversation_messages m
        where m.conversation_id = c.id
          and m.customer_id = p_customer_id
          and m.expires_at > v_now
      )
      and (v_escaped is null or coalesce(c.title, '') ilike ('%' || v_escaped || '%') escape '\')
      and (
        p_before_updated_at is null
        or (c.updated_at, c.id) < (p_before_updated_at, p_before_id)
      )
    order by c.updated_at desc, c.id desc
    limit v_limit + 1
  ),
  trimmed as (
    select id, title, turn_count, created_at, updated_at
    from matched
    order by updated_at desc, id desc
    limit v_limit
  ),
  oldest_in_page as (
    select updated_at, id
    from trimmed
    order by updated_at asc, id asc
    limit 1
  )
  select
    ((select count(*) from matched) > v_limit),
    coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'id', t.id,
            'title', t.title,
            'turn_count', t.turn_count,
            'created_at', t.created_at,
            'updated_at', t.updated_at
          )
          order by t.updated_at desc, t.id desc
        )
        from trimmed t
      ),
      '[]'::jsonb
    ),
    (select o.updated_at from oldest_in_page o),
    (select o.id from oldest_in_page o)
  into v_has_more, v_items, v_last_updated_at, v_last_id;

  return jsonb_build_object(
    'conversations', v_items,
    'has_more', v_has_more,
    'total_count', v_total_count,
    'next_cursor', case
      when v_has_more and v_last_updated_at is not null and v_last_id is not null then
        jsonb_build_object(
          'updated_at', v_last_updated_at,
          'id', v_last_id
        )
      else null
    end
  );
end;
$$;

create function public.kc_ai_get_conversation_messages_page(
  p_customer_id uuid,
  p_conversation_id uuid,
  p_limit integer default 40,
  p_before_turn_index integer default null,
  p_before_role text default null,
  p_before_id uuid default null,
  p_now timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_limit integer := least(greatest(coalesce(p_limit, 40), 1), 100);
  v_conv public.ai_conversations%rowtype;
  v_has_more boolean := false;
  v_messages jsonb := '[]'::jsonb;
  v_oldest_turn integer := null;
  v_oldest_role text := null;
  v_oldest_id uuid := null;
  v_before_role_rank integer := null;
begin
  perform public.kc_ai_require_customer(p_customer_id);

  if p_before_turn_index is null and (p_before_role is not null or p_before_id is not null) then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  if (p_before_role is null) <> (p_before_id is null) then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  if p_before_turn_index is not null and p_before_turn_index < 1 then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  if p_before_role is not null then
    if p_before_role not in ('user', 'assistant') then
      raise exception 'KC_AI_INVALID_INPUT'
        using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
    end if;
    v_before_role_rank := case when p_before_role = 'user' then 0 else 1 end;
  end if;

  -- Enforce per-customer retention purge before checking retained availability.
  perform public.kc_ai_purge_expired_content(p_customer_id, v_now);

  select *
  into v_conv
  from public.ai_conversations c
  where c.id = p_conversation_id
    and c.customer_id = p_customer_id;

  if not found then
    raise exception 'KC_AI_CONVERSATION_NOT_FOUND'
      using errcode = 'P0001', detail = 'KC_AI_CONVERSATION_NOT_FOUND';
  end if;

  if v_conv.is_deleted then
    raise exception 'KC_AI_CONVERSATION_DELETED'
      using errcode = 'P0001', detail = 'KC_AI_CONVERSATION_DELETED';
  end if;

  -- Block direct-API reopening of 0-turn failed or 30-day expired conversations.
  if v_conv.turn_count <= 0 or not exists (
    select 1
    from public.ai_conversation_messages m
    where m.conversation_id = v_conv.id
      and m.customer_id = p_customer_id
      and m.expires_at > v_now
  ) then
    raise exception 'KC_AI_CONVERSATION_NOT_FOUND'
      using errcode = 'P0001', detail = 'KC_AI_CONVERSATION_NOT_FOUND';
  end if;

  with page_desc as (
    select
      m.id,
      m.turn_index,
      m.role,
      case when m.role = 'user' then 0 else 1 end as role_rank,
      m.content,
      m.recommendations,
      m.created_at,
      m.expires_at
    from public.ai_conversation_messages m
    where m.conversation_id = v_conv.id
      and m.customer_id = p_customer_id
      and m.expires_at > v_now
      and (
        p_before_turn_index is null
        or (
          p_before_role is null
          and m.turn_index < p_before_turn_index
        )
        or (
          p_before_role is not null
          and (m.turn_index, case when m.role = 'user' then 0 else 1 end, m.id)
              < (p_before_turn_index, v_before_role_rank, p_before_id)
        )
      )
    order by m.turn_index desc,
      case when m.role = 'user' then 0 else 1 end desc,
      m.id desc
    limit v_limit + 1
  ),
  trimmed as (
    select id, turn_index, role, role_rank, content, recommendations, created_at, expires_at
    from page_desc
    order by turn_index desc, role_rank desc, id desc
    limit v_limit
  ),
  oldest_in_page as (
    select turn_index, role, id
    from trimmed
    order by turn_index asc, role_rank asc, id asc
    limit 1
  )
  select
    ((select count(*) from page_desc) > v_limit),
    coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'id', t.id,
            'turn_index', t.turn_index,
            'role', t.role,
            'content', t.content,
            'recommendations', t.recommendations,
            'created_at', t.created_at,
            'expires_at', t.expires_at
          )
          order by t.turn_index asc, t.role_rank asc, t.id asc
        )
        from trimmed t
      ),
      '[]'::jsonb
    ),
    (select o.turn_index from oldest_in_page o),
    (select o.role from oldest_in_page o),
    (select o.id from oldest_in_page o)
  into v_has_more, v_messages, v_oldest_turn, v_oldest_role, v_oldest_id;

  return jsonb_build_object(
    'conversation', jsonb_build_object(
      'id', v_conv.id,
      'title', v_conv.title,
      'turn_count', v_conv.turn_count,
      'created_at', v_conv.created_at,
      'updated_at', v_conv.updated_at
    ),
    'messages', v_messages,
    'has_more', v_has_more,
    'next_cursor', case
      when v_has_more and v_oldest_turn is not null and v_oldest_role is not null and v_oldest_id is not null then
        jsonb_build_object(
          'before_turn_index', v_oldest_turn,
          'before_role', v_oldest_role,
          'before_id', v_oldest_id
        )
      else null
    end
  );
end;
$$;

create function public.kc_ai_rename_conversation(
  p_customer_id uuid,
  p_conversation_id uuid,
  p_title text,
  p_now timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_clean_title text;
  v_conv public.ai_conversations%rowtype;
begin
  perform public.kc_ai_require_customer(p_customer_id);

  if p_title is null or p_title ~ '[\x00-\x1F\x7F]' then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  v_clean_title := btrim(regexp_replace(p_title, '\s+', ' ', 'g'));
  if char_length(v_clean_title) < 1 or char_length(v_clean_title) > 80 then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  perform public.kc_ai_purge_expired_content(p_customer_id, v_now);

  select *
  into v_conv
  from public.ai_conversations c
  where c.id = p_conversation_id
    and c.customer_id = p_customer_id
  for update;

  if not found then
    raise exception 'KC_AI_CONVERSATION_NOT_FOUND'
      using errcode = 'P0001', detail = 'KC_AI_CONVERSATION_NOT_FOUND';
  end if;

  if v_conv.is_deleted then
    raise exception 'KC_AI_CONVERSATION_DELETED'
      using errcode = 'P0001', detail = 'KC_AI_CONVERSATION_DELETED';
  end if;

  if v_conv.turn_count <= 0 or not exists (
    select 1
    from public.ai_conversation_messages m
    where m.conversation_id = v_conv.id
      and m.customer_id = p_customer_id
      and m.expires_at > v_now
  ) then
    raise exception 'KC_AI_CONVERSATION_NOT_FOUND'
      using errcode = 'P0001', detail = 'KC_AI_CONVERSATION_NOT_FOUND';
  end if;

  -- Decision 1 (CHAT-015): Update title ONLY and preserve updated_at so ordering
  -- and date grouping reflect latest conversational activity.
  update public.ai_conversations
  set title = v_clean_title
  where id = v_conv.id
  returning * into v_conv;

  return jsonb_build_object(
    'conversation', jsonb_build_object(
      'id', v_conv.id,
      'title', v_conv.title,
      'turn_count', v_conv.turn_count,
      'created_at', v_conv.created_at,
      'updated_at', v_conv.updated_at
    )
  );
end;
$$;

-- Strict service_role-only privileges (explicitly revoked from public, anon, authenticated, ai_reader).
revoke all on function
  public.kc_ai_list_conversations_page(uuid, text, integer, timestamptz, uuid, timestamptz),
  public.kc_ai_get_conversation_messages_page(uuid, uuid, integer, integer, text, uuid, timestamptz),
  public.kc_ai_rename_conversation(uuid, uuid, text, timestamptz)
from public, anon, authenticated, ai_reader;

grant execute on function
  public.kc_ai_list_conversations_page(uuid, text, integer, timestamptz, uuid, timestamptz),
  public.kc_ai_get_conversation_messages_page(uuid, uuid, integer, integer, text, uuid, timestamptz),
  public.kc_ai_rename_conversation(uuid, uuid, text, timestamptz)
to service_role;

commit;
