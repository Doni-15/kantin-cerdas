-- Bow Wow AI Assistant forward-only architecture migration.
-- Preserves all 12 historical migrations and all historical AI usage records intact.
-- Establishes:
--   1. Dedicated least-privilege role `ai_reader` and schema `ai_context` with
--      security_barrier views over approved public catalog sources only.
--   2. Four static parameterized read-only retrieval RPCs owned by `ai_reader`
--      (`SECURITY DEFINER STABLE`, `search_path = ''`, `statement_timeout = '5000'`).
--   3. Server-authoritative user-isolated conversations with single-active-turn
--      leases, hard-delete history semantics (FINAL-004), and executable 30-day
--      message retention + 24-hour snapshot retention cleanup (PRIV-DEC-01/02).
--   4. Configurable quota policy (default 4,000 user-visible tokens/day, reset
--      00:00 WIB Asia/Jakarta, non-rollover), unconditional PK idempotency ledger,
--      dual user/provider token accounting, durable pre-dispatch provider
--      invocation tracking (FINAL-001), conservative unmeasured liability,
--      claim_token fencing, and cross-midnight reconciliation.
begin;

-- =============================================================================
-- 1. Dedicated Least-Privilege AI Retrieval Role & Schema (FINAL-003, REV-003)
-- =============================================================================
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'ai_reader') then
    create role ai_reader nologin noinherit nobypassrls nosuperuser nocreatedb nocreaterole;
  else
    alter role ai_reader nologin noinherit nobypassrls nosuperuser nocreatedb nocreaterole;
  end if;
end;
$$;

-- Role-level statement_timeout defense-in-depth (alongside PostgREST hoisted function-level SET statement_timeout).
alter role ai_reader set statement_timeout = '5000';

create schema if not exists ai_context;

revoke all on schema ai_context from public, anon, authenticated;
grant usage on schema ai_context to ai_reader;

-- Defense-in-depth revocations on sensitive schemas without disturbing other roles.
revoke all on schema auth, storage from ai_reader;
revoke create on schema public from ai_reader;

-- =============================================================================
-- 2. Explicitly Allowlisted Public Catalog Views in `ai_context`
-- =============================================================================
-- Owned by the migration role; SELECT granted ONLY to `ai_reader`.
-- Excludes owner_id, photo_path, unlisted stalls, and archived/unlisted menus.
create or replace view ai_context.stalls
with (security_barrier = true) as
select
  s.id,
  s.name,
  s.campus,
  s.block,
  s.description,
  s.wait_minutes,
  s.is_open,
  (s.photo_path is not null) as has_photo,
  (u.banned_until is null or u.banned_until <= now()) as owner_is_active,
  (s.is_listed and s.is_open and (u.banned_until is null or u.banned_until <= now())) as is_accepting_orders
from public.catalog_stalls s
join auth.users u on u.id = s.owner_id
where s.is_listed;

create or replace view ai_context.menu_items
with (security_barrier = true) as
select
  m.id,
  m.stall_id,
  s.name as stall_name,
  s.campus as stall_campus,
  s.block as stall_block,
  s.wait_minutes as stall_wait_minutes,
  s.is_open as stall_is_open,
  (u.banned_until is null or u.banned_until <= now()) as owner_is_active,
  m.name,
  m.category_id,
  m.category,
  m.description,
  m.price,
  (m.photo_path is not null) as has_photo,
  m.is_available,
  (
    s.is_listed
    and s.is_open
    and (u.banned_until is null or u.banned_until <= now())
    and m.is_listed
    and not m.is_archived
    and m.is_available
  ) as is_orderable,
  case
    when not (u.banned_until is null or u.banned_until <= now()) then 'owner_inactive'
    when not s.is_open then 'stall_closed'
    when not m.is_available then 'menu_unavailable'
    else null
  end as unavailable_reason
from public.catalog_menu_items m
join public.catalog_stalls s on s.id = m.stall_id
join auth.users u on u.id = s.owner_id
where s.is_listed
  and m.is_listed
  and not m.is_archived;

create or replace view ai_context.stall_schedules
with (security_barrier = true) as
select
  sch.stall_id,
  s.name as stall_name,
  sch.day_of_week,
  case sch.day_of_week
    when 1 then 'Senin'
    when 2 then 'Selasa'
    when 3 then 'Rabu'
    when 4 then 'Kamis'
    when 5 then 'Jumat'
    when 6 then 'Sabtu'
    when 7 then 'Minggu'
    else ''
  end as day_name_id,
  sch.is_open_day,
  to_char(sch.open_time, 'HH24:MI') as open_time,
  to_char(sch.close_time, 'HH24:MI') as close_time
from public.owner_stall_schedules sch
join public.catalog_stalls s on s.id = sch.stall_id
where s.is_listed;

create or replace view ai_context.menu_categories
with (security_barrier = true) as
select
  c.id,
  c.stall_id,
  s.name as stall_name,
  c.name,
  c.sort_order,
  coalesce(stats.active_menu_count, 0)::integer as active_menu_count,
  coalesce(stats.orderable_menu_count, 0)::integer as orderable_menu_count
from public.owner_menu_categories c
join public.catalog_stalls s on s.id = c.stall_id
join auth.users u on u.id = s.owner_id
left join lateral (
  select
    count(*) filter (where m.is_listed and not m.is_archived) as active_menu_count,
    count(*) filter (
      where m.is_listed
        and not m.is_archived
        and m.is_available
        and s.is_open
        and (u.banned_until is null or u.banned_until <= now())
    ) as orderable_menu_count
  from public.catalog_menu_items m
  where m.category_id = c.id
) stats on true
where s.is_listed;

revoke all on
  ai_context.stalls,
  ai_context.menu_items,
  ai_context.stall_schedules,
  ai_context.menu_categories
from public, anon, authenticated;

grant select on
  ai_context.stalls,
  ai_context.menu_items,
  ai_context.stall_schedules,
  ai_context.menu_categories
to ai_reader;

-- Performance indexes for global price ranking and stall filtering.
create index if not exists catalog_menu_items_ai_price_idx
  on public.catalog_menu_items (price asc, id asc)
  where is_listed and not is_archived;

create index if not exists catalog_menu_items_ai_stall_price_idx
  on public.catalog_menu_items (stall_id, price asc, id asc)
  where is_listed and not is_archived;

-- =============================================================================
-- 3. Four Static Parameterized Read-Only Tool RPCs Owned by `ai_reader`
-- =============================================================================
-- Every function below is `SECURITY DEFINER STABLE`, owned by `ai_reader`,
-- sets `search_path = ''` and `statement_timeout = '5000'`, uses 100% static
-- SQL, and grants EXECUTE strictly to `service_role`.

create function public.kc_ai_tool_query_menu_items(
  p_search_text text default null,
  p_search_mode text default 'all_tokens',
  p_exclude_terms text[] default null,
  p_stall_id uuid default null,
  p_stall_name text default null,
  p_exclude_stall_ids uuid[] default null,
  p_exclude_stall_names text[] default null,
  p_category text default null,
  p_exclude_categories text[] default null,
  p_campus text default null,
  p_block text default null,
  p_min_price integer default null,
  p_max_price integer default null,
  p_max_wait_minutes integer default null,
  p_availability text default 'orderable_only',
  p_sort_by text default 'price_asc',
  p_limit integer default 20,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
set statement_timeout = '5000'
as $$
declare
  v_search text := btrim(lower(coalesce(p_search_text, '')));
  v_search_mode text := coalesce(nullif(btrim(p_search_mode), ''), 'all_tokens');
  v_availability text := coalesce(nullif(btrim(p_availability), ''), 'orderable_only');
  v_sort text := coalesce(nullif(btrim(p_sort_by), ''), 'price_asc');
  v_limit integer := coalesce(p_limit, 20);
  v_offset integer := coalesce(p_offset, 0);
  v_tokens text[];
  v_result jsonb;
begin
  if v_search_mode not in ('all_tokens', 'any_token')
     or v_availability not in ('orderable_only', 'all', 'unavailable_only')
     or v_sort not in ('price_asc', 'price_desc', 'name_asc', 'wait_minutes_asc')
     or v_limit not between 1 and 50
     or v_offset not between 0 and 500
     or char_length(v_search) > 200
     or (p_stall_name is not null and char_length(p_stall_name) > 120)
     or (p_category is not null and char_length(p_category) > 80)
     or (p_campus is not null and char_length(p_campus) > 120)
     or (p_block is not null and char_length(p_block) > 60)
     or (p_min_price is not null and (p_min_price < 0 or p_min_price > 1000000000))
     or (p_max_price is not null and (p_max_price < 0 or p_max_price > 1000000000))
     or (p_min_price is not null and p_max_price is not null and p_min_price > p_max_price)
     or (p_max_wait_minutes is not null and (p_max_wait_minutes < 0 or p_max_wait_minutes > 240))
     or (p_exclude_terms is not null and coalesce(array_length(p_exclude_terms, 1), 0) > 10)
     or (p_exclude_stall_ids is not null and coalesce(array_length(p_exclude_stall_ids, 1), 0) > 20)
     or (p_exclude_stall_names is not null and coalesce(array_length(p_exclude_stall_names, 1), 0) > 10)
     or (p_exclude_categories is not null and coalesce(array_length(p_exclude_categories, 1), 0) > 10) then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  if v_search <> '' then
    select coalesce(array_agg(tok), array[]::text[])
    into v_tokens
    from (
      select distinct btrim(t) as tok
      from unnest(regexp_split_to_array(v_search, '\s+')) as t
      where char_length(btrim(t)) >= 1
      limit 12
    ) s;
  else
    v_tokens := array[]::text[];
  end if;

  with matched as (
    select
      m.id,
      m.stall_id,
      m.stall_name,
      m.stall_campus,
      m.stall_block,
      m.stall_wait_minutes,
      m.stall_is_open,
      m.owner_is_active,
      m.name,
      m.category_id,
      m.category,
      m.description,
      m.price,
      m.has_photo,
      m.is_available,
      m.is_orderable,
      m.unavailable_reason
    from ai_context.menu_items m
    where (
        (v_availability = 'orderable_only' and m.is_orderable)
        or v_availability = 'all'
        or (v_availability = 'unavailable_only' and not m.is_orderable)
      )
      and (p_stall_id is null or m.stall_id = p_stall_id)
      and (
        p_stall_name is null
        or btrim(p_stall_name) = ''
        or strpos(lower(m.stall_name), lower(btrim(p_stall_name))) > 0
      )
      and (
        p_exclude_stall_ids is null
        or not (m.stall_id = any(p_exclude_stall_ids))
      )
      and (
        p_exclude_stall_names is null
        or not exists (
          select 1
          from unnest(p_exclude_stall_names) as es(val)
          where es.val is not null
            and btrim(es.val) <> ''
            and strpos(lower(m.stall_name), lower(btrim(es.val))) > 0
        )
      )
      and (
        p_category is null
        or btrim(p_category) = ''
        or strpos(lower(m.category), lower(btrim(p_category))) > 0
      )
      and (
        p_exclude_categories is null
        or not exists (
          select 1
          from unnest(p_exclude_categories) as ec(val)
          where ec.val is not null
            and btrim(ec.val) <> ''
            and strpos(lower(m.category), lower(btrim(ec.val))) > 0
        )
      )
      and (
        p_campus is null
        or btrim(p_campus) = ''
        or strpos(lower(m.stall_campus), lower(btrim(p_campus))) > 0
      )
      and (
        p_block is null
        or btrim(p_block) = ''
        or strpos(lower(m.stall_block), lower(btrim(p_block))) > 0
      )
      and (p_min_price is null or m.price >= p_min_price)
      and (p_max_price is null or m.price <= p_max_price)
      and (p_max_wait_minutes is null or m.stall_wait_minutes <= p_max_wait_minutes)
      and (
        cardinality(v_tokens) = 0
        or (
          v_search_mode = 'all_tokens'
          and not exists (
            select 1
            from unnest(v_tokens) as tok(val)
            where strpos(
              lower(m.name || ' ' || m.category || ' ' || m.description || ' ' || m.stall_name),
              tok.val
            ) = 0
          )
        )
        or (
          v_search_mode = 'any_token'
          and exists (
            select 1
            from unnest(v_tokens) as tok(val)
            where strpos(
              lower(m.name || ' ' || m.category || ' ' || m.description || ' ' || m.stall_name),
              tok.val
            ) > 0
          )
        )
      )
      and (
        p_exclude_terms is null
        or not exists (
          select 1
          from unnest(p_exclude_terms) as ex(term)
          where ex.term is not null
            and char_length(btrim(ex.term)) between 1 and 60
            and case
              when char_length(btrim(ex.term)) <= 3 then
                lower(m.name || ' ' || m.category || ' ' || m.description || ' ' || m.stall_name)
                  ~ ('\m' || regexp_replace(lower(btrim(ex.term)), '([.^$*+?()\[\]{}|\\])', '\\\1', 'g') || '\M')
              else
                strpos(
                  lower(m.name || ' ' || m.category || ' ' || m.description || ' ' || m.stall_name),
                  lower(btrim(ex.term))
                ) > 0
            end
        )
      )
  ),
  ranked as (
    select
      m.*,
      row_number() over (
        order by
          case when v_sort = 'price_asc' then m.price end asc,
          case when v_sort = 'price_desc' then m.price end desc,
          case when v_sort = 'name_asc' then lower(m.name) end asc,
          case when v_sort = 'wait_minutes_asc' then m.stall_wait_minutes end asc,
          m.price asc,
          m.id asc
      ) as rn,
      count(*) over (partition by m.price) as price_tie_count
    from matched m
  ),
  page as (
    select *
    from ranked
    where rn > v_offset and rn <= v_offset + v_limit
  )
  select jsonb_build_object(
    'total_matching', (select count(*)::integer from matched),
    'returned_count', (select count(*)::integer from page),
    'offset', v_offset,
    'limit', v_limit,
    'has_more', ((select count(*)::integer from matched) > v_offset + (select count(*)::integer from page)),
    'is_exhaustive', (v_offset = 0 and (select count(*)::integer from page) = (select count(*)::integer from matched)),
    'top_tie_count', case
      when v_sort in ('price_asc', 'price_desc')
        then coalesce((select price_tie_count::integer from ranked where rn = 1), 0)
      else null
    end,
    'items', coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'id', p.id,
            'name', p.name,
            'description', p.description,
            'category', p.category,
            'category_id', p.category_id,
            'price', p.price,
            'has_photo', p.has_photo,
            'is_available', p.is_available,
            'is_orderable', p.is_orderable,
            'unavailable_reason', p.unavailable_reason,
            'stall', jsonb_build_object(
              'id', p.stall_id,
              'name', p.stall_name,
              'campus', p.stall_campus,
              'block', p.stall_block,
              'wait_minutes', p.stall_wait_minutes,
              'is_open', p.stall_is_open,
              'owner_is_active', p.owner_is_active
            )
          )
          order by p.rn
        )
        from page p
      ),
      '[]'::jsonb
    )
  )
  into v_result;

  return v_result;
end;
$$;

create function public.kc_ai_tool_query_stalls(
  p_search_text text default null,
  p_campus text default null,
  p_block text default null,
  p_is_open boolean default null,
  p_accepting_orders_only boolean default null,
  p_include_schedules boolean default false,
  p_include_categories boolean default false,
  p_sort_by text default 'name_asc',
  p_limit integer default 20,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
set statement_timeout = '5000'
as $$
declare
  v_search text := btrim(lower(coalesce(p_search_text, '')));
  v_sort text := coalesce(nullif(btrim(p_sort_by), ''), 'name_asc');
  v_limit integer := coalesce(p_limit, 20);
  v_offset integer := coalesce(p_offset, 0);
  v_include_schedules boolean := coalesce(p_include_schedules, false);
  v_include_categories boolean := coalesce(p_include_categories, false);
  v_result jsonb;
begin
  if v_sort not in ('name_asc', 'wait_minutes_asc', 'menu_count_desc')
     or v_limit not between 1 and 50
     or v_offset not between 0 and 500
     or char_length(v_search) > 200
     or (p_campus is not null and char_length(p_campus) > 120)
     or (p_block is not null and char_length(p_block) > 60) then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  with matched as (
    select
      s.id,
      s.name,
      s.campus,
      s.block,
      s.description,
      s.wait_minutes,
      s.is_open,
      s.has_photo,
      s.owner_is_active,
      s.is_accepting_orders,
      coalesce(mstats.total_menu_count, 0)::integer as total_menu_count,
      coalesce(mstats.orderable_menu_count, 0)::integer as orderable_menu_count,
      mstats.min_price,
      mstats.max_price
    from ai_context.stalls s
    left join lateral (
      select
        count(*) as total_menu_count,
        count(*) filter (where m.is_orderable) as orderable_menu_count,
        min(m.price) as min_price,
        max(m.price) as max_price
      from ai_context.menu_items m
      where m.stall_id = s.id
    ) mstats on true
    where (p_is_open is null or s.is_open = p_is_open)
      and (
        p_accepting_orders_only is null
        or (p_accepting_orders_only and s.is_accepting_orders)
        or (not p_accepting_orders_only)
      )
      and (
        p_campus is null
        or btrim(p_campus) = ''
        or strpos(lower(s.campus), lower(btrim(p_campus))) > 0
      )
      and (
        p_block is null
        or btrim(p_block) = ''
        or strpos(lower(s.block), lower(btrim(p_block))) > 0
      )
      and (
        v_search = ''
        or strpos(
          lower(s.name || ' ' || s.campus || ' ' || s.block || ' ' || s.description),
          v_search
        ) > 0
      )
  ),
  ranked as (
    select
      m.*,
      row_number() over (
        order by
          case when v_sort = 'name_asc' then lower(m.name) end asc,
          case when v_sort = 'wait_minutes_asc' then m.wait_minutes end asc,
          case when v_sort = 'menu_count_desc' then m.orderable_menu_count end desc,
          lower(m.name) asc,
          m.id asc
      ) as rn
    from matched m
  ),
  page as (
    select *
    from ranked
    where rn > v_offset and rn <= v_offset + v_limit
  )
  select jsonb_build_object(
    'total_matching', (select count(*)::integer from matched),
    'returned_count', (select count(*)::integer from page),
    'offset', v_offset,
    'limit', v_limit,
    'has_more', ((select count(*)::integer from matched) > v_offset + (select count(*)::integer from page)),
    'is_exhaustive', (v_offset = 0 and (select count(*)::integer from page) = (select count(*)::integer from matched)),
    'items', coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'id', p.id,
            'name', p.name,
            'campus', p.campus,
            'block', p.block,
            'description', p.description,
            'wait_minutes', p.wait_minutes,
            'is_open', p.is_open,
            'has_photo', p.has_photo,
            'owner_is_active', p.owner_is_active,
            'is_accepting_orders', p.is_accepting_orders,
            'total_menu_count', p.total_menu_count,
            'orderable_menu_count', p.orderable_menu_count,
            'min_price', p.min_price,
            'max_price', p.max_price
          )
          || case
            when v_include_schedules then jsonb_build_object(
              'schedules_note', 'Jam operasional bersifat informatif (Asia/Jakarta); status buka aktual mengikuti is_open.',
              'schedules', coalesce(
                (
                  select jsonb_agg(
                    jsonb_build_object(
                      'day_of_week', sch.day_of_week,
                      'day_name_id', sch.day_name_id,
                      'is_open_day', sch.is_open_day,
                      'open_time', sch.open_time,
                      'close_time', sch.close_time
                    )
                    order by sch.day_of_week asc
                  )
                  from ai_context.stall_schedules sch
                  where sch.stall_id = p.id
                ),
                '[]'::jsonb
              )
            )
            else '{}'::jsonb
          end
          || case
            when v_include_categories then jsonb_build_object(
              'categories', coalesce(
                (
                  select jsonb_agg(
                    jsonb_build_object(
                      'id', c.id,
                      'name', c.name,
                      'sort_order', c.sort_order,
                      'active_menu_count', c.active_menu_count,
                      'orderable_menu_count', c.orderable_menu_count
                    )
                    order by c.sort_order asc, lower(c.name) asc, c.id asc
                  )
                  from ai_context.menu_categories c
                  where c.stall_id = p.id
                ),
                '[]'::jsonb
              )
            )
            else '{}'::jsonb
          end
          order by p.rn
        )
        from page p
      ),
      '[]'::jsonb
    )
  )
  into v_result;

  return v_result;
end;
$$;

create function public.kc_ai_tool_get_menu_items_by_ids(
  p_menu_ids uuid[]
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
set statement_timeout = '5000'
as $$
declare
  v_result jsonb;
begin
  if p_menu_ids is null
     or coalesce(array_length(p_menu_ids, 1), 0) = 0
     or coalesce(array_length(p_menu_ids, 1), 0) > 25 then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  with requested as (
    select
      req.menu_id,
      min(req.ord) as first_ord
    from unnest(p_menu_ids) with ordinality as req(menu_id, ord)
    where req.menu_id is not null
    group by req.menu_id
  ),
  found_items as (
    select
      m.id,
      m.stall_id,
      m.stall_name,
      m.stall_campus,
      m.stall_block,
      m.stall_wait_minutes,
      m.stall_is_open,
      m.owner_is_active,
      m.name,
      m.category_id,
      m.category,
      m.description,
      m.price,
      m.has_photo,
      m.is_available,
      m.is_orderable,
      m.unavailable_reason,
      r.first_ord
    from requested r
    join ai_context.menu_items m on m.id = r.menu_id
  ),
  missing as (
    select r.menu_id, r.first_ord
    from requested r
    left join ai_context.menu_items m on m.id = r.menu_id
    where m.id is null
  )
  select jsonb_build_object(
    'items', coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'id', f.id,
            'name', f.name,
            'description', f.description,
            'category', f.category,
            'category_id', f.category_id,
            'price', f.price,
            'has_photo', f.has_photo,
            'is_available', f.is_available,
            'is_orderable', f.is_orderable,
            'unavailable_reason', f.unavailable_reason,
            'stall', jsonb_build_object(
              'id', f.stall_id,
              'name', f.stall_name,
              'campus', f.stall_campus,
              'block', f.stall_block,
              'wait_minutes', f.stall_wait_minutes,
              'is_open', f.stall_is_open,
              'owner_is_active', f.owner_is_active
            )
          )
          order by f.first_ord asc
        )
        from found_items f
      ),
      '[]'::jsonb
    ),
    'missing_ids', coalesce(
      (
        select jsonb_agg(ms.menu_id order by ms.first_ord asc)
        from missing ms
      ),
      '[]'::jsonb
    )
  )
  into v_result;

  return v_result;
end;
$$;

create function public.kc_ai_tool_aggregate_catalog(
  p_entity text,
  p_group_by text default 'none',
  p_availability text default 'all',
  p_stall_id uuid default null,
  p_stall_name text default null,
  p_category text default null,
  p_campus text default null,
  p_block text default null,
  p_min_price integer default null,
  p_max_price integer default null,
  p_search_text text default null,
  p_exclude_terms text[] default null,
  p_is_open boolean default null,
  p_limit integer default 30
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
set statement_timeout = '5000'
as $$
declare
  v_entity text := btrim(coalesce(p_entity, ''));
  v_group_by text := coalesce(nullif(btrim(p_group_by), ''), 'none');
  v_availability text := coalesce(nullif(btrim(p_availability), ''), 'all');
  v_search text := btrim(lower(coalesce(p_search_text, '')));
  v_limit integer := coalesce(p_limit, 30);
  v_result jsonb;
begin
  if v_entity not in ('menu_items', 'stalls')
     or v_group_by not in ('none', 'stall', 'category', 'campus', 'block', 'availability')
     or v_availability not in ('orderable_only', 'all', 'unavailable_only')
     or v_limit not between 1 and 50
     or char_length(v_search) > 200
     or (p_min_price is not null and (p_min_price < 0 or p_min_price > 1000000000))
     or (p_max_price is not null and (p_max_price < 0 or p_max_price > 1000000000))
     or (p_min_price is not null and p_max_price is not null and p_min_price > p_max_price)
     or (p_exclude_terms is not null and coalesce(array_length(p_exclude_terms, 1), 0) > 10) then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  if v_entity = 'menu_items' then
    with filtered as (
      select m.*
      from ai_context.menu_items m
      where (
          (v_availability = 'orderable_only' and m.is_orderable)
          or v_availability = 'all'
          or (v_availability = 'unavailable_only' and not m.is_orderable)
        )
        and (p_stall_id is null or m.stall_id = p_stall_id)
        and (p_stall_name is null or btrim(p_stall_name) = '' or strpos(lower(m.stall_name), lower(btrim(p_stall_name))) > 0)
        and (p_category is null or btrim(p_category) = '' or strpos(lower(m.category), lower(btrim(p_category))) > 0)
        and (p_campus is null or btrim(p_campus) = '' or strpos(lower(m.stall_campus), lower(btrim(p_campus))) > 0)
        and (p_block is null or btrim(p_block) = '' or strpos(lower(m.stall_block), lower(btrim(p_block))) > 0)
        and (p_min_price is null or m.price >= p_min_price)
        and (p_max_price is null or m.price <= p_max_price)
        and (
          v_search = ''
          or strpos(lower(m.name || ' ' || m.category || ' ' || m.description || ' ' || m.stall_name), v_search) > 0
        )
        and (
          p_exclude_terms is null
          or not exists (
            select 1
            from unnest(p_exclude_terms) as ex(term)
            where ex.term is not null
              and char_length(btrim(ex.term)) between 1 and 60
              and strpos(lower(m.name || ' ' || m.category || ' ' || m.description || ' ' || m.stall_name), lower(btrim(ex.term))) > 0
          )
        )
    ),
    grouped as (
      select
        case v_group_by
          when 'stall' then f.stall_name
          when 'category' then f.category
          when 'campus' then f.stall_campus
          when 'block' then f.stall_block
          when 'availability' then case when f.is_orderable then 'orderable' else coalesce(f.unavailable_reason, 'unavailable') end
          else 'all'
        end as group_key,
        count(*)::integer as item_count,
        count(*) filter (where f.is_orderable)::integer as orderable_count,
        min(f.price) as min_price,
        max(f.price) as max_price,
        round(avg(f.price))::integer as avg_price
      from filtered f
      where v_group_by <> 'none'
      group by 1
    ),
    top_groups as (
      select *
      from grouped
      order by item_count desc, lower(group_key) asc
      limit v_limit
    )
    select jsonb_build_object(
      'entity', 'menu_items',
      'is_exhaustive_scope', true,
      'group_by', v_group_by,
      'total_count', (select count(*)::integer from filtered),
      'orderable_count', (select count(*) filter (where is_orderable)::integer from filtered),
      'unavailable_count', (select count(*) filter (where not is_orderable)::integer from filtered),
      'min_price', (select min(price) from filtered),
      'max_price', (select max(price) from filtered),
      'avg_price', (select round(avg(price))::integer from filtered),
      'distinct_stalls', (select count(distinct stall_id)::integer from filtered),
      'distinct_categories', (select count(distinct lower(btrim(category)))::integer from filtered),
      'groups_truncated', ((select count(*) from grouped) > v_limit),
      'groups', case
        when v_group_by = 'none' then '[]'::jsonb
        else coalesce(
          (
            select jsonb_agg(
              jsonb_build_object(
                'group_key', g.group_key,
                'count', g.item_count,
                'orderable_count', g.orderable_count,
                'min_price', g.min_price,
                'max_price', g.max_price,
                'avg_price', g.avg_price
              )
              order by g.item_count desc, lower(g.group_key) asc
            )
            from top_groups g
          ),
          '[]'::jsonb
        )
      end
    )
    into v_result;
  else
    with filtered as (
      select s.*
      from ai_context.stalls s
      where (p_is_open is null or s.is_open = p_is_open)
        and (
          (v_availability = 'orderable_only' and s.is_accepting_orders)
          or v_availability = 'all'
          or (v_availability = 'unavailable_only' and not s.is_accepting_orders)
        )
        and (p_campus is null or btrim(p_campus) = '' or strpos(lower(s.campus), lower(btrim(p_campus))) > 0)
        and (p_block is null or btrim(p_block) = '' or strpos(lower(s.block), lower(btrim(p_block))) > 0)
        and (
          v_search = ''
          or strpos(lower(s.name || ' ' || s.campus || ' ' || s.block || ' ' || s.description), v_search) > 0
        )
    ),
    grouped as (
      select
        case v_group_by
          when 'campus' then f.campus
          when 'block' then f.block
          when 'availability' then case
            when f.is_accepting_orders then 'accepting_orders'
            when not f.owner_is_active then 'owner_inactive'
            else 'closed'
          end
          else f.name
        end as group_key,
        count(*)::integer as stall_count,
        count(*) filter (where f.is_accepting_orders)::integer as accepting_orders_count,
        min(f.wait_minutes) as min_wait_minutes,
        max(f.wait_minutes) as max_wait_minutes,
        round(avg(f.wait_minutes))::integer as avg_wait_minutes
      from filtered f
      where v_group_by <> 'none'
      group by 1
    ),
    top_groups as (
      select *
      from grouped
      order by stall_count desc, lower(group_key) asc
      limit v_limit
    )
    select jsonb_build_object(
      'entity', 'stalls',
      'is_exhaustive_scope', true,
      'group_by', v_group_by,
      'total_count', (select count(*)::integer from filtered),
      'open_count', (select count(*) filter (where is_open)::integer from filtered),
      'closed_count', (select count(*) filter (where not is_open)::integer from filtered),
      'accepting_orders_count', (select count(*) filter (where is_accepting_orders)::integer from filtered),
      'inactive_owner_count', (select count(*) filter (where not owner_is_active)::integer from filtered),
      'min_wait_minutes', (select min(wait_minutes) from filtered),
      'max_wait_minutes', (select max(wait_minutes) from filtered),
      'avg_wait_minutes', (select round(avg(wait_minutes))::integer from filtered),
      'groups_truncated', ((select count(*) from grouped) > v_limit),
      'groups', case
        when v_group_by = 'none' then '[]'::jsonb
        else coalesce(
          (
            select jsonb_agg(
              jsonb_build_object(
                'group_key', g.group_key,
                'count', g.stall_count,
                'accepting_orders_count', g.accepting_orders_count,
                'min_wait_minutes', g.min_wait_minutes,
                'max_wait_minutes', g.max_wait_minutes,
                'avg_wait_minutes', g.avg_wait_minutes
              )
              order by g.stall_count desc, lower(g.group_key) asc
            )
            from top_groups g
          ),
          '[]'::jsonb
        )
      end
    )
    into v_result;
  end if;

  return v_result;
end;
$$;

-- Temporarily authorize ownership transfer on managed PostgreSQL.
do $$
begin
  if not (
    select rolsuper
    from pg_roles
    where rolname = current_user
  ) then
    grant ai_reader to current_user
      with inherit false, set true
      granted by current_user;
  end if;
end;
$$;

grant usage, create on schema public to ai_reader;

-- Transfer ownership of the 4 read-only tool RPCs to `ai_reader` so PostgreSQL
-- enforces `current_user = 'ai_reader'` inside every SECURITY DEFINER execution.
alter function public.kc_ai_tool_query_menu_items(
  text, text, text[], uuid, text, uuid[], text[], text, text[], text, text,
  integer, integer, integer, text, text, integer, integer
) owner to ai_reader;

alter function public.kc_ai_tool_query_stalls(
  text, text, text, boolean, boolean, boolean, boolean, text, integer, integer
) owner to ai_reader;

alter function public.kc_ai_tool_get_menu_items_by_ids(uuid[]) owner to ai_reader;

alter function public.kc_ai_tool_aggregate_catalog(
  text, text, text, uuid, text, text, text, text, integer, integer, text, text[], boolean, integer
) owner to ai_reader;

set local role ai_reader;

revoke all on function
  public.kc_ai_tool_query_menu_items(
    text, text, text[], uuid, text, uuid[], text[], text, text[], text, text,
    integer, integer, integer, text, text, integer, integer
  ),
  public.kc_ai_tool_query_stalls(
    text, text, text, boolean, boolean, boolean, boolean, text, integer, integer
  ),
  public.kc_ai_tool_get_menu_items_by_ids(uuid[]),
  public.kc_ai_tool_aggregate_catalog(
    text, text, text, uuid, text, text, text, text, integer, integer, text, text[], boolean, integer
  )
from public, anon, authenticated, ai_reader;

grant execute on function
  public.kc_ai_tool_query_menu_items(
    text, text, text[], uuid, text, uuid[], text[], text, text[], text, text,
    integer, integer, integer, text, text, integer, integer
  ),
  public.kc_ai_tool_query_stalls(
    text, text, text, boolean, boolean, boolean, boolean, text, integer, integer
  ),
  public.kc_ai_tool_get_menu_items_by_ids(uuid[]),
  public.kc_ai_tool_aggregate_catalog(
    text, text, text, uuid, text, text, text, text, integer, integer, text, text[], boolean, integer
  )
to service_role;

-- Restore migration role and remove temporary privileges.
reset role;

revoke usage, create on schema public from ai_reader;

do $$
begin
  if not (
    select rolsuper
    from pg_roles
    where rolname = current_user
  ) then
    revoke ai_reader from current_user
      granted by current_user;
  end if;
end;
$$;

-- =============================================================================
-- 4. Server-Authoritative Conversations & Retention Tables (service_role only)
-- =============================================================================
create table public.ai_conversations (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references auth.users(id) on delete cascade,
  title text null check (title is null or char_length(btrim(title)) between 1 and 80),
  turn_count integer not null default 0 check (turn_count >= 0),
  active_claim_token uuid null,
  active_claim_expires_at timestamptz null,
  is_deleted boolean not null default false,
  deleted_at timestamptz null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index ai_conversations_customer_active_idx
  on public.ai_conversations (customer_id, is_deleted, updated_at desc, id desc);

create table public.ai_conversation_messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.ai_conversations(id) on delete cascade,
  customer_id uuid not null references auth.users(id) on delete cascade,
  turn_index integer not null check (turn_index >= 1),
  role text not null check (role in ('user', 'assistant')),
  content text not null check (char_length(content) between 1 and 16000),
  recommendations jsonb not null default '[]'::jsonb,
  reservation_id uuid null,
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  constraint ai_conversation_messages_turn_role_uq unique (conversation_id, turn_index, role)
);

create index ai_conversation_messages_order_idx
  on public.ai_conversation_messages (conversation_id, turn_index asc, id asc);

create index ai_conversation_messages_expires_idx
  on public.ai_conversation_messages (expires_at);

-- =============================================================================
-- 5. Quota Policy, Idempotency & Dual Token Accounting Tables (service_role only)
-- =============================================================================
create table public.ai_quota_policies (
  policy_key text primary key,
  daily_user_token_limit integer not null default 4000 check (daily_user_token_limit >= 0),
  project_daily_provider_token_cap bigint not null default 0 check (project_daily_provider_token_cap >= 0),
  max_output_tokens_per_turn integer not null default 1024 check (max_output_tokens_per_turn between 64 and 8192),
  reservation_ttl_seconds integer not null default 90 check (reservation_ttl_seconds between 30 and 600),
  message_retention_days integer not null default 30 check (message_retention_days between 1 and 365),
  snapshot_ttl_seconds integer not null default 86400 check (snapshot_ttl_seconds between 60 and 604800),
  updated_at timestamptz not null default now()
);

-- Seed initial approved policy (A1: 4,000 user-visible tokens/day; project cap 0 fail-closed;
-- PRIV-DEC-01: 30 days message retention; PRIV-DEC-02: 24h snapshot TTL).
insert into public.ai_quota_policies (
  policy_key,
  daily_user_token_limit,
  project_daily_provider_token_cap,
  max_output_tokens_per_turn,
  reservation_ttl_seconds,
  message_retention_days,
  snapshot_ttl_seconds
)
values ('default', 4000, 0, 1024, 90, 30, 86400)
on conflict (policy_key) do nothing;

create table public.ai_token_daily_usage (
  customer_id uuid not null references auth.users(id) on delete cascade,
  jakarta_date date not null,
  settled_user_tokens integer not null default 0 check (settled_user_tokens >= 0),
  reserved_user_tokens integer not null default 0 check (reserved_user_tokens >= 0),
  request_count integer not null default 0 check (request_count >= 0),
  updated_at timestamptz not null default now(),
  primary key (customer_id, jakarta_date)
);

create table public.ai_provider_daily_usage (
  jakarta_date date primary key,
  provider_prompt_tokens bigint not null default 0 check (provider_prompt_tokens >= 0),
  provider_cached_tokens bigint not null default 0 check (provider_cached_tokens >= 0),
  provider_candidates_tokens bigint not null default 0 check (provider_candidates_tokens >= 0),
  provider_thoughts_tokens bigint not null default 0 check (provider_thoughts_tokens >= 0),
  provider_tool_use_prompt_tokens bigint not null default 0 check (provider_tool_use_prompt_tokens >= 0),
  provider_total_tokens bigint not null default 0 check (provider_total_tokens >= 0),
  reserved_provider_tokens bigint not null default 0 check (reserved_provider_tokens >= 0),
  estimated_unmeasured_provider_tokens bigint not null default 0 check (estimated_unmeasured_provider_tokens >= 0),
  provider_invocation_count integer not null default 0 check (provider_invocation_count >= 0),
  count_tokens_invocation_count integer not null default 0 check (count_tokens_invocation_count >= 0),
  settled_user_tokens bigint not null default 0 check (settled_user_tokens >= 0),
  updated_at timestamptz not null default now()
);

create table public.ai_chat_idempotency (
  customer_id uuid not null references auth.users(id) on delete cascade,
  idempotency_key text not null check (idempotency_key ~ '^[A-Za-z0-9._:-]{8,128}$'),
  request_hash text not null check (char_length(request_hash) = 64),
  bound_conversation_id uuid not null references public.ai_conversations(id) on delete cascade,
  state text not null check (state in ('claimed', 'settled', 'failed_retryable')),
  active_reservation_id uuid null,
  claim_token uuid not null,
  claim_expires_at timestamptz not null,
  response_snapshot jsonb null,
  response_snapshot_expires_at timestamptz null,
  snapshot_purged_reason text null check (
    snapshot_purged_reason is null
    or snapshot_purged_reason in ('deleted_by_user', 'expired')
  ),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (customer_id, idempotency_key)
);

create index ai_chat_idempotency_conv_idx
  on public.ai_chat_idempotency (bound_conversation_id, customer_id);

create index ai_chat_idempotency_snapshot_exp_idx
  on public.ai_chat_idempotency (response_snapshot_expires_at)
  where response_snapshot is not null;

create table public.ai_token_reservations (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references auth.users(id) on delete cascade,
  conversation_id uuid not null references public.ai_conversations(id) on delete cascade,
  idempotency_key text not null,
  claim_token uuid not null,
  jakarta_date date not null,
  status text not null check (status in ('reserved', 'settled', 'released', 'expired')),
  configured_model text not null check (char_length(btrim(configured_model)) between 1 and 80),
  actual_model_version text null check (
    actual_model_version is null or char_length(btrim(actual_model_version)) between 1 and 120
  ),
  user_input_tokens integer not null check (user_input_tokens > 0),
  reserved_user_tokens integer not null check (reserved_user_tokens >= user_input_tokens),
  reserved_provider_tokens bigint not null default 0 check (reserved_provider_tokens >= 0),
  user_output_tokens integer null check (user_output_tokens >= 0),
  actual_user_tokens integer null check (actual_user_tokens >= 0),
  billed_user_tokens integer null check (billed_user_tokens >= 0),
  provider_invocation_count integer not null default 0 check (provider_invocation_count >= 0),
  provider_prompt_tokens bigint not null default 0 check (provider_prompt_tokens >= 0),
  provider_cached_tokens bigint not null default 0 check (provider_cached_tokens >= 0),
  provider_candidates_tokens bigint not null default 0 check (provider_candidates_tokens >= 0),
  provider_thoughts_tokens bigint not null default 0 check (provider_thoughts_tokens >= 0),
  provider_tool_use_prompt_tokens bigint not null default 0 check (provider_tool_use_prompt_tokens >= 0),
  provider_total_tokens bigint not null default 0 check (provider_total_tokens >= 0),
  estimated_unmeasured_provider_tokens bigint not null default 0 check (estimated_unmeasured_provider_tokens >= 0),
  provider_usage_status text not null default 'not_invoked' check (
    provider_usage_status in ('not_invoked', 'measured', 'partial', 'unknown')
  ),
  tool_invocation_count integer not null default 0 check (tool_invocation_count >= 0),
  orchestration_iterations integer not null default 0 check (orchestration_iterations >= 0),
  failure_reason text null,
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index ai_token_reservations_active_user_exp_idx
  on public.ai_token_reservations (customer_id, jakarta_date, expires_at)
  where status = 'reserved';

create index ai_token_reservations_active_date_exp_idx
  on public.ai_token_reservations (jakarta_date, expires_at)
  where status = 'reserved';

create table public.ai_provider_invocations (
  id uuid primary key default gen_random_uuid(),
  reservation_id uuid not null references public.ai_token_reservations(id) on delete cascade,
  customer_id uuid not null references auth.users(id) on delete cascade,
  jakarta_date date not null,
  iteration_index integer not null check (iteration_index >= 0),
  invocation_kind text not null check (invocation_kind in ('generate_content', 'count_tokens')),
  execution_state text not null check (
    execution_state in (
      'authorized',
      'potentially_dispatched',
      'completed_measured',
      'completed_partial',
      'unknown_outcome',
      'not_dispatched'
    )
  ),
  configured_model text not null check (char_length(btrim(configured_model)) between 1 and 80),
  actual_model_version text null check (
    actual_model_version is null or char_length(btrim(actual_model_version)) between 1 and 120
  ),
  conservative_reserve_tokens bigint not null default 0 check (conservative_reserve_tokens >= 0),
  measured_prompt_tokens bigint null check (measured_prompt_tokens >= 0),
  measured_cached_tokens bigint null check (measured_cached_tokens >= 0),
  measured_candidates_tokens bigint null check (measured_candidates_tokens >= 0),
  measured_thoughts_tokens bigint null check (measured_thoughts_tokens >= 0),
  measured_tool_use_prompt_tokens bigint null check (measured_tool_use_prompt_tokens >= 0),
  measured_total_tokens bigint null check (measured_total_tokens >= 0),
  accounted_liability_tokens bigint not null default 0 check (accounted_liability_tokens >= 0),
  reconciled boolean not null default false,
  latency_ms integer null check (latency_ms >= 0),
  error_code text null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index ai_provider_invocations_res_idx
  on public.ai_provider_invocations (reservation_id, iteration_index asc, created_at asc);

-- Enable RLS and enforce service_role-only access on every new private table.
alter table public.ai_conversations enable row level security;
alter table public.ai_conversation_messages enable row level security;
alter table public.ai_quota_policies enable row level security;
alter table public.ai_token_daily_usage enable row level security;
alter table public.ai_provider_daily_usage enable row level security;
alter table public.ai_chat_idempotency enable row level security;
alter table public.ai_token_reservations enable row level security;
alter table public.ai_provider_invocations enable row level security;

revoke all on
  public.ai_conversations,
  public.ai_conversation_messages,
  public.ai_quota_policies,
  public.ai_token_daily_usage,
  public.ai_provider_daily_usage,
  public.ai_chat_idempotency,
  public.ai_token_reservations,
  public.ai_provider_invocations
from public, anon, authenticated, ai_reader;

grant select, insert, update, delete on
  public.ai_conversations,
  public.ai_conversation_messages,
  public.ai_quota_policies,
  public.ai_token_daily_usage,
  public.ai_provider_daily_usage,
  public.ai_chat_idempotency,
  public.ai_token_reservations,
  public.ai_provider_invocations
to service_role;

-- =============================================================================
-- 6. Policy Resolution, Next Reset, Retention Purge & Reclaim Helpers
-- =============================================================================
create function public.kc_ai_next_jakarta_reset_at(p_jakarta_date date)
returns timestamptz
language sql
immutable
security invoker
set search_path = ''
as $$
  select ((p_jakarta_date + 1)::timestamp at time zone 'Asia/Jakarta');
$$;

-- Single source of truth for effective quota & retention policy.
-- Explicit precedence: explicit non-null runtime override -> public.ai_quota_policies('default') -> 0 (fail-closed).
create function public.kc_ai_resolve_quota_policy(
  p_daily_user_token_limit_override integer default null,
  p_project_daily_token_cap_override bigint default null,
  p_max_output_tokens_override integer default null,
  p_reservation_ttl_seconds_override integer default null
)
returns table (
  daily_user_token_limit integer,
  project_daily_provider_token_cap bigint,
  max_output_tokens_per_turn integer,
  reservation_ttl_seconds integer,
  message_retention_days integer,
  snapshot_ttl_seconds integer
)
language sql
stable
security definer
set search_path = ''
as $$
  with pol as (
    select *
    from public.ai_quota_policies
    where policy_key = 'default'
    limit 1
  )
  select
    greatest(coalesce(p_daily_user_token_limit_override, (select p.daily_user_token_limit from pol p), 0), 0)::integer,
    greatest(coalesce(p_project_daily_token_cap_override, (select p.project_daily_provider_token_cap from pol p), 0), 0)::bigint,
    least(greatest(coalesce(p_max_output_tokens_override, (select p.max_output_tokens_per_turn from pol p), 1024), 64), 8192)::integer,
    least(greatest(coalesce(p_reservation_ttl_seconds_override, (select p.reservation_ttl_seconds from pol p), 90), 30), 600)::integer,
    least(greatest(coalesce((select p.message_retention_days from pol p), 30), 1), 365)::integer,
    least(greatest(coalesce((select p.snapshot_ttl_seconds from pol p), 86400), 60), 604800)::integer;
$$;

create function public.kc_ai_purge_expired_content(
  p_customer_id uuid default null,
  p_now timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_deleted_messages integer := 0;
  v_scrubbed_snapshots integer := 0;
  v_scrubbed_titles integer := 0;
  v_retention_days integer := 30;
begin
  select r.message_retention_days
  into v_retention_days
  from public.kc_ai_resolve_quota_policy() r;

  delete from public.ai_conversation_messages m
  where m.expires_at <= v_now
    and (p_customer_id is null or m.customer_id = p_customer_id);
  get diagnostics v_deleted_messages = row_count;

  -- Scrub titles on conversations whose messages are all purged and past retention.
  update public.ai_conversations c
  set title = null,
      updated_at = v_now
  where c.title is not null
    and (p_customer_id is null or c.customer_id = p_customer_id)
    and c.updated_at <= v_now - pg_catalog.make_interval(days => v_retention_days)
    and not exists (
      select 1 from public.ai_conversation_messages m where m.conversation_id = c.id
    );
  get diagnostics v_scrubbed_titles = row_count;

  -- Scrub expired idempotent response snapshots while retaining tombstones (PRIV-DEC-02, FINAL-004).
  update public.ai_chat_idempotency idem
  set response_snapshot = null,
      snapshot_purged_reason = coalesce(idem.snapshot_purged_reason, 'expired'),
      updated_at = v_now
  where idem.response_snapshot is not null
    and idem.response_snapshot_expires_at is not null
    and idem.response_snapshot_expires_at <= v_now
    and (p_customer_id is null or idem.customer_id = p_customer_id);
  get diagnostics v_scrubbed_snapshots = row_count;

  return jsonb_build_object(
    'deleted_messages', v_deleted_messages,
    'scrubbed_titles', v_scrubbed_titles,
    'scrubbed_snapshots', v_scrubbed_snapshots
  );
end;
$$;

-- Reclaims expired reservations & claims atomically.
-- Reconciles any unreconciled in-flight provider invocations conservatively into
-- `estimated_unmeasured_provider_tokens` so crashed calls are NEVER counted as 0 (FINAL-001).
create function public.kc_ai_reclaim_expired_reservations(
  p_customer_id uuid default null,
  p_jakarta_date date default null,
  p_now timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_res record;
  v_reclaimed_reservations integer := 0;
  v_reclaimed_user_tokens bigint := 0;
  v_reclaimed_provider_reserve bigint := 0;
  v_added_unmeasured_liability bigint := 0;
  v_unrec_sum bigint := 0;
  v_unrec_count integer := 0;
begin
  for v_res in
    select r.id, r.customer_id, r.conversation_id, r.idempotency_key,
           r.claim_token, r.jakarta_date, r.reserved_user_tokens, r.reserved_provider_tokens
    from public.ai_token_reservations r
    where r.status = 'reserved'
      and r.expires_at <= v_now
      and (p_customer_id is null or r.customer_id = p_customer_id)
      and (p_jakarta_date is null or r.jakarta_date = p_jakarta_date)
    order by r.jakarta_date asc, r.customer_id asc, r.id asc
  loop
    -- Deadlock-free lock order: provider_daily -> user_daily -> idempotency -> reservation -> conversation.
    perform 1
    from public.ai_provider_daily_usage p
    where p.jakarta_date = v_res.jakarta_date
    for update;

    perform 1
    from public.ai_token_daily_usage u
    where u.customer_id = v_res.customer_id
      and u.jakarta_date = v_res.jakarta_date
    for update;

    perform 1
    from public.ai_chat_idempotency idem
    where idem.customer_id = v_res.customer_id
      and idem.idempotency_key = v_res.idempotency_key
    for update;

    perform 1
    from public.ai_token_reservations r
    where r.id = v_res.id
      and r.status = 'reserved'
      and r.expires_at <= v_now
    for update;

    if not found then
      continue;
    end if;

    -- Reconcile any potentially dispatched invocations that crashed before completion.
    with unreconciled as (
      update public.ai_provider_invocations inv
      set execution_state = 'unknown_outcome',
          accounted_liability_tokens = inv.conservative_reserve_tokens,
          reconciled = true,
          error_code = coalesce(inv.error_code, 'reservation_expired'),
          updated_at = v_now
      where inv.reservation_id = v_res.id
        and not inv.reconciled
        and inv.execution_state in ('authorized', 'potentially_dispatched')
      returning inv.conservative_reserve_tokens
    )
    select coalesce(sum(conservative_reserve_tokens), 0)::bigint, count(*)::integer
    into v_unrec_sum, v_unrec_count
    from unreconciled;

    update public.ai_token_reservations
    set status = 'expired',
        reserved_provider_tokens = 0,
        estimated_unmeasured_provider_tokens = estimated_unmeasured_provider_tokens + v_unrec_sum,
        provider_usage_status = case
          when v_unrec_count > 0 and provider_total_tokens > 0 then 'partial'
          when v_unrec_count > 0 then 'unknown'
          else provider_usage_status
        end,
        failure_reason = coalesce(failure_reason, 'reservation_expired'),
        updated_at = v_now
    where id = v_res.id;

    update public.ai_token_daily_usage
    set reserved_user_tokens = greatest(reserved_user_tokens - v_res.reserved_user_tokens, 0),
        updated_at = v_now
    where customer_id = v_res.customer_id
      and jakarta_date = v_res.jakarta_date;

    update public.ai_provider_daily_usage
    set reserved_provider_tokens = greatest(reserved_provider_tokens - v_res.reserved_provider_tokens, 0),
        estimated_unmeasured_provider_tokens = estimated_unmeasured_provider_tokens + v_unrec_sum,
        updated_at = v_now
    where jakarta_date = v_res.jakarta_date;

    update public.ai_chat_idempotency
    set state = 'failed_retryable',
        active_reservation_id = null,
        updated_at = v_now
    where customer_id = v_res.customer_id
      and idempotency_key = v_res.idempotency_key
      and state = 'claimed'
      and claim_token = v_res.claim_token;

    update public.ai_conversations
    set active_claim_token = null,
        active_claim_expires_at = null,
        updated_at = v_now
    where id = v_res.conversation_id
      and active_claim_token = v_res.claim_token;

    v_reclaimed_reservations := v_reclaimed_reservations + 1;
    v_reclaimed_user_tokens := v_reclaimed_user_tokens + v_res.reserved_user_tokens;
    v_reclaimed_provider_reserve := v_reclaimed_provider_reserve + v_res.reserved_provider_tokens;
    v_added_unmeasured_liability := v_added_unmeasured_liability + v_unrec_sum;
  end loop;

  -- Also clear expired pre-reservation claims (e.g., process crashed during initial countTokens).
  update public.ai_conversations c
  set active_claim_token = null,
      active_claim_expires_at = null,
      updated_at = v_now
  where c.active_claim_token is not null
    and c.active_claim_expires_at is not null
    and c.active_claim_expires_at <= v_now
    and (p_customer_id is null or c.customer_id = p_customer_id);

  update public.ai_chat_idempotency idem
  set state = 'failed_retryable',
      active_reservation_id = null,
      updated_at = v_now
  where idem.state = 'claimed'
    and idem.claim_expires_at <= v_now
    and idem.active_reservation_id is null
    and (p_customer_id is null or idem.customer_id = p_customer_id);

  return jsonb_build_object(
    'reclaimed_reservations', v_reclaimed_reservations,
    'reclaimed_user_tokens', v_reclaimed_user_tokens,
    'reclaimed_provider_reserve', v_reclaimed_provider_reserve,
    'added_unmeasured_liability', v_added_unmeasured_liability
  );
end;
$$;

-- Helper building the canonical token quota JSON snapshot (single consistent contract).
create function public.kc_ai_build_token_quota_json(
  p_jakarta_date date,
  p_daily_user_limit integer,
  p_user_settled integer,
  p_user_reserved integer,
  p_project_cap bigint,
  p_project_consumed bigint
)
returns jsonb
language sql
immutable
security invoker
set search_path = ''
as $$
  select jsonb_build_object(
    'jakarta_date', to_char(p_jakarta_date, 'YYYY-MM-DD'),
    'unit', 'tokens',
    'daily_token_limit', p_daily_user_limit,
    'used_tokens', p_user_settled,
    'reserved_tokens', p_user_reserved,
    'remaining_tokens', greatest(p_daily_user_limit - p_user_settled - p_user_reserved, 0),
    'reset_schedule', '00:00 WIB (Asia/Jakarta)',
    'next_reset_at', to_char(public.kc_ai_next_jakarta_reset_at(p_jakarta_date) at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'project_cap_configured', (p_project_cap > 0),
    'project_quota_known', (p_project_cap > 0),
    'project_daily_token_cap', case when p_project_cap > 0 then p_project_cap else null end,
    'project_remaining_tokens', case when p_project_cap > 0 then greatest(p_project_cap - p_project_consumed, 0) else null end
  );
$$;

-- =============================================================================
-- 7. Authoritative Token Quota Status RPC
-- =============================================================================
create function public.kc_ai_get_token_quota_status(
  p_customer_id uuid,
  p_daily_user_token_limit_override integer default null,
  p_project_daily_token_cap_override bigint default null,
  p_now timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_date date := public.kc_ai_jakarta_today(v_now);
  v_pol record;
  v_user_settled integer := 0;
  v_user_reserved integer := 0;
  v_proj_consumed bigint := 0;
begin
  perform public.kc_ai_require_customer(p_customer_id);
  perform public.kc_ai_reclaim_expired_reservations(p_customer_id, v_date, v_now);
  perform public.kc_ai_purge_expired_content(p_customer_id, v_now);

  select *
  into v_pol
  from public.kc_ai_resolve_quota_policy(
    p_daily_user_token_limit_override,
    p_project_daily_token_cap_override,
    null,
    null
  );

  select coalesce(u.settled_user_tokens, 0), coalesce(u.reserved_user_tokens, 0)
  into v_user_settled, v_user_reserved
  from public.ai_token_daily_usage u
  where u.customer_id = p_customer_id
    and u.jakarta_date = v_date;

  select coalesce(
    p.provider_total_tokens + p.reserved_provider_tokens + p.estimated_unmeasured_provider_tokens,
    0
  )
  into v_proj_consumed
  from public.ai_provider_daily_usage p
  where p.jakarta_date = v_date;

  return public.kc_ai_build_token_quota_json(
    v_date,
    v_pol.daily_user_token_limit,
    coalesce(v_user_settled, 0),
    coalesce(v_user_reserved, 0),
    v_pol.project_daily_provider_token_cap,
    coalesce(v_proj_consumed, 0)
  );
end;
$$;

-- =============================================================================
-- 8. Step 4: Atomic Idempotency Lookup / Claim & Lightweight Preflight (REV-001, FINAL-001)
-- =============================================================================
create function public.kc_ai_lookup_or_claim_chat_turn(
  p_customer_id uuid,
  p_idempotency_key text,
  p_request_hash text,
  p_conversation_id uuid default null,
  p_provider_ready boolean default false,
  p_daily_user_token_limit_override integer default null,
  p_project_daily_token_cap_override bigint default null,
  p_max_output_tokens_override integer default null,
  p_reservation_ttl_seconds_override integer default null,
  p_history_limit integer default 20,
  p_now timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_date date := public.kc_ai_jakarta_today(v_now);
  v_pol record;
  v_idem public.ai_chat_idempotency%rowtype;
  v_conv public.ai_conversations%rowtype;
  v_user_settled integer := 0;
  v_user_reserved integer := 0;
  v_proj_consumed bigint := 0;
  v_user_remaining integer := 0;
  v_proj_remaining bigint := 0;
  v_quota jsonb;
  v_claim_token uuid := gen_random_uuid();
  v_claim_expires timestamptz;
  v_target_conv_id uuid;
  v_history jsonb := '[]'::jsonb;
  v_hist_limit integer := least(greatest(coalesce(p_history_limit, 20), 0), 50);
begin
  perform public.kc_ai_require_customer(p_customer_id);

  if p_idempotency_key is null
     or p_idempotency_key !~ '^[A-Za-z0-9._:-]{8,128}$'
     or p_request_hash is null
     or char_length(p_request_hash) <> 64 then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  -- Reclaim expired claims/reservations & purge expired snapshots/messages before inspecting state.
  perform public.kc_ai_reclaim_expired_reservations(p_customer_id, v_date, v_now);
  perform public.kc_ai_purge_expired_content(p_customer_id, v_now);

  select *
  into v_pol
  from public.kc_ai_resolve_quota_policy(
    p_daily_user_token_limit_override,
    p_project_daily_token_cap_override,
    p_max_output_tokens_override,
    p_reservation_ttl_seconds_override
  );

  -- Lock usage rows in canonical deadlock-free order: provider_daily -> user_daily.
  insert into public.ai_provider_daily_usage (jakarta_date)
  values (v_date)
  on conflict (jakarta_date) do nothing;

  select (p.provider_total_tokens + p.reserved_provider_tokens + p.estimated_unmeasured_provider_tokens)
  into v_proj_consumed
  from public.ai_provider_daily_usage p
  where p.jakarta_date = v_date
  for update;

  insert into public.ai_token_daily_usage (customer_id, jakarta_date)
  values (p_customer_id, v_date)
  on conflict (customer_id, jakarta_date) do nothing;

  select u.settled_user_tokens, u.reserved_user_tokens
  into v_user_settled, v_user_reserved
  from public.ai_token_daily_usage u
  where u.customer_id = p_customer_id
    and u.jakarta_date = v_date
  for update;

  v_quota := public.kc_ai_build_token_quota_json(
    v_date,
    v_pol.daily_user_token_limit,
    v_user_settled,
    v_user_reserved,
    v_pol.project_daily_provider_token_cap,
    v_proj_consumed
  );

  -- 1. Check existing idempotency state FIRST (REV-001 #4, #5, #10; FINAL-004).
  -- Settled replay MUST work even if provider was later disabled or quota is now 0!
  select *
  into v_idem
  from public.ai_chat_idempotency idem
  where idem.customer_id = p_customer_id
    and idem.idempotency_key = p_idempotency_key
  for update;

  if found then
    if v_idem.request_hash <> p_request_hash then
      return jsonb_build_object(
        'outcome', 'idempotency_conflict',
        'quota', v_quota
      );
    end if;

    if v_idem.state = 'settled' then
      if v_idem.response_snapshot is not null
         and (v_idem.response_snapshot_expires_at is null or v_idem.response_snapshot_expires_at > v_now) then
        return jsonb_build_object(
          'outcome', 'idempotent_replay',
          'conversation_id', v_idem.bound_conversation_id,
          'response_snapshot', v_idem.response_snapshot,
          'quota', v_quota
        );
      else
        -- Snapshot purged (deleted_by_user or 24h TTL expired): NEVER re-execute (FINAL-004, PRIV-DEC-02).
        return jsonb_build_object(
          'outcome', 'settled_snapshot_unavailable',
          'reason', coalesce(v_idem.snapshot_purged_reason, 'expired'),
          'conversation_id', v_idem.bound_conversation_id,
          'quota', v_quota
        );
      end if;
    end if;

    if v_idem.state = 'claimed' and v_idem.claim_expires_at > v_now then
      return jsonb_build_object(
        'outcome', 'in_progress',
        'conversation_id', v_idem.bound_conversation_id,
        'quota', v_quota
      );
    end if;
  end if;

  -- 2. Provider readiness & lightweight quota preflight BEFORE conversation creation or countTokens (FINAL-001).
  if not coalesce(p_provider_ready, false) then
    return jsonb_build_object(
      'outcome', 'provider_unavailable',
      'reason', 'provider_not_ready',
      'quota', v_quota
    );
  end if;

  if v_pol.daily_user_token_limit <= 0 then
    return jsonb_build_object(
      'outcome', 'policy_unconfigured',
      'reason', 'quota_policy_unconfigured',
      'quota', v_quota
    );
  end if;

  if v_pol.project_daily_provider_token_cap <= 0 then
    return jsonb_build_object(
      'outcome', 'policy_unconfigured',
      'reason', 'project_cap_unverified',
      'quota', v_quota
    );
  end if;

  v_user_remaining := greatest(v_pol.daily_user_token_limit - v_user_settled - v_user_reserved, 0);
  v_proj_remaining := greatest(v_pol.project_daily_provider_token_cap - v_proj_consumed, 0);

  if v_user_remaining < 2 then
    return jsonb_build_object(
      'outcome', 'user_quota_exhausted',
      'reason', 'user_quota_exhausted',
      'quota', v_quota
    );
  end if;

  if v_proj_remaining <= 0 then
    return jsonb_build_object(
      'outcome', 'project_quota_exhausted',
      'reason', 'project_quota_exhausted',
      'quota', v_quota
    );
  end if;

  -- 3. Resolve & lock target conversation (reusing bound_conversation_id on retry so retry never spawns duplicate conversations!).
  v_claim_expires := v_now + pg_catalog.make_interval(secs => v_pol.reservation_ttl_seconds);
  if v_idem.customer_id is not null then
    v_target_conv_id := v_idem.bound_conversation_id;
  else
    v_target_conv_id := p_conversation_id;
  end if;

  if v_target_conv_id is not null then
    select *
    into v_conv
    from public.ai_conversations c
    where c.id = v_target_conv_id
      and c.customer_id = p_customer_id
    for update;

    if not found then
      return jsonb_build_object(
        'outcome', 'conversation_not_found',
        'quota', v_quota
      );
    end if;

    if v_conv.is_deleted then
      return jsonb_build_object(
        'outcome', 'conversation_deleted',
        'quota', v_quota
      );
    end if;

    -- Enforce single active execution per conversation (REV-004).
    if v_conv.active_claim_token is not null
       and v_conv.active_claim_expires_at is not null
       and v_conv.active_claim_expires_at > v_now
       and (v_idem.customer_id is null or v_conv.active_claim_token <> v_idem.claim_token) then
      return jsonb_build_object(
        'outcome', 'conversation_busy',
        'conversation_id', v_conv.id,
        'quota', v_quota
      );
    end if;

    update public.ai_conversations
    set active_claim_token = v_claim_token,
        active_claim_expires_at = v_claim_expires,
        updated_at = v_now
    where id = v_conv.id;
  else
    insert into public.ai_conversations (
      customer_id,
      active_claim_token,
      active_claim_expires_at,
      created_at,
      updated_at
    )
    values (
      p_customer_id,
      v_claim_token,
      v_claim_expires,
      v_now,
      v_now
    )
    returning * into v_conv;
  end if;

  -- 4. Upsert atomic idempotency claim row (unconditional PK guarantees single winner).
  if v_idem.customer_id is not null then
    update public.ai_chat_idempotency
    set state = 'claimed',
        active_reservation_id = null,
        claim_token = v_claim_token,
        claim_expires_at = v_claim_expires,
        updated_at = v_now
    where customer_id = p_customer_id
      and idempotency_key = p_idempotency_key;
  else
    begin
      insert into public.ai_chat_idempotency (
        customer_id,
        idempotency_key,
        request_hash,
        bound_conversation_id,
        state,
        claim_token,
        claim_expires_at,
        created_at,
        updated_at
      )
      values (
        p_customer_id,
        p_idempotency_key,
        p_request_hash,
        v_conv.id,
        'claimed',
        v_claim_token,
        v_claim_expires,
        v_now,
        v_now
      );
    exception
      when unique_violation then
        -- Concurrent winner raced between initial SELECT and INSERT; re-inspect cleanly.
        select *
        into v_idem
        from public.ai_chat_idempotency idem
        where idem.customer_id = p_customer_id
          and idem.idempotency_key = p_idempotency_key;

        -- Clean up orphan conversation if we just created one during the lost race.
        if p_conversation_id is null then
          delete from public.ai_conversations where id = v_conv.id;
        end if;

        if v_idem.request_hash <> p_request_hash then
          return jsonb_build_object('outcome', 'idempotency_conflict', 'quota', v_quota);
        elsif v_idem.state = 'settled' and v_idem.response_snapshot is not null then
          return jsonb_build_object(
            'outcome', 'idempotent_replay',
            'conversation_id', v_idem.bound_conversation_id,
            'response_snapshot', v_idem.response_snapshot,
            'quota', v_quota
          );
        elsif v_idem.state = 'settled' then
          return jsonb_build_object(
            'outcome', 'settled_snapshot_unavailable',
            'reason', coalesce(v_idem.snapshot_purged_reason, 'expired'),
            'conversation_id', v_idem.bound_conversation_id,
            'quota', v_quota
          );
        else
          return jsonb_build_object(
            'outcome', 'in_progress',
            'conversation_id', v_idem.bound_conversation_id,
            'quota', v_quota
          );
        end if;
    end;
  end if;

  -- Load bounded non-expired chronological conversation history for LLM context.
  if v_hist_limit > 0 then
    with recent as (
      select m.id, m.turn_index, m.role, m.content, m.recommendations, m.created_at
      from public.ai_conversation_messages m
      where m.conversation_id = v_conv.id
        and m.customer_id = p_customer_id
        and m.expires_at > v_now
      order by m.turn_index desc,
        case when m.role = 'assistant' then 0 else 1 end asc,
        m.id desc
      limit v_hist_limit
    )
    select coalesce(
      jsonb_agg(
        jsonb_build_object(
          'id', r.id,
          'turn_index', r.turn_index,
          'role', r.role,
          'content', r.content,
          'recommendations', r.recommendations,
          'created_at', r.created_at
        )
        order by r.turn_index asc,
          case when r.role = 'user' then 0 else 1 end asc,
          r.id asc
      ),
      '[]'::jsonb
    )
    into v_history
    from recent r;
  end if;

  return jsonb_build_object(
    'outcome', 'claimed',
    'claim_token', v_claim_token,
    'claim_expires_at', v_claim_expires,
    'conversation_id', v_conv.id,
    'jakarta_date', to_char(v_date, 'YYYY-MM-DD'),
    'history', v_history,
    'quota', v_quota
  );
end;
$$;

-- =============================================================================
-- 9. Step 6: Atomic User Token Budget Reservation (Fenced by claim_token)
-- =============================================================================
create function public.kc_ai_reserve_turn_budget(
  p_customer_id uuid,
  p_idempotency_key text,
  p_claim_token uuid,
  p_configured_model text,
  p_user_input_tokens integer,
  p_daily_user_token_limit_override integer default null,
  p_project_daily_token_cap_override bigint default null,
  p_max_output_tokens_override integer default null,
  p_reservation_ttl_seconds_override integer default null,
  p_now timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_date date := public.kc_ai_jakarta_today(v_now);
  v_pol record;
  v_idem public.ai_chat_idempotency%rowtype;
  v_conv public.ai_conversations%rowtype;
  v_user_settled integer := 0;
  v_user_reserved integer := 0;
  v_proj_consumed bigint := 0;
  v_user_remaining integer := 0;
  v_proj_remaining bigint := 0;
  v_reserved_user integer := 0;
  v_effective_max_output integer := 0;
  v_res_id uuid;
  v_expires timestamptz;
  v_quota jsonb;
begin
  perform public.kc_ai_require_customer(p_customer_id);

  if p_user_input_tokens is null or p_user_input_tokens <= 0
     or p_configured_model is null or char_length(btrim(p_configured_model)) = 0 then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  perform public.kc_ai_reclaim_expired_reservations(p_customer_id, v_date, v_now);

  select *
  into v_pol
  from public.kc_ai_resolve_quota_policy(
    p_daily_user_token_limit_override,
    p_project_daily_token_cap_override,
    p_max_output_tokens_override,
    p_reservation_ttl_seconds_override
  );

  -- Canonical lock order: provider_daily -> user_daily -> idempotency -> conversation.
  insert into public.ai_provider_daily_usage (jakarta_date)
  values (v_date)
  on conflict (jakarta_date) do nothing;

  select (p.provider_total_tokens + p.reserved_provider_tokens + p.estimated_unmeasured_provider_tokens)
  into v_proj_consumed
  from public.ai_provider_daily_usage p
  where p.jakarta_date = v_date
  for update;

  insert into public.ai_token_daily_usage (customer_id, jakarta_date)
  values (p_customer_id, v_date)
  on conflict (customer_id, jakarta_date) do nothing;

  select u.settled_user_tokens, u.reserved_user_tokens
  into v_user_settled, v_user_reserved
  from public.ai_token_daily_usage u
  where u.customer_id = p_customer_id
    and u.jakarta_date = v_date
  for update;

  select *
  into v_idem
  from public.ai_chat_idempotency idem
  where idem.customer_id = p_customer_id
    and idem.idempotency_key = p_idempotency_key
  for update;

  if not found
     or v_idem.state <> 'claimed'
     or v_idem.claim_token <> p_claim_token
     or v_idem.claim_expires_at <= v_now then
    v_quota := public.kc_ai_build_token_quota_json(
      v_date, v_pol.daily_user_token_limit, v_user_settled, v_user_reserved,
      v_pol.project_daily_provider_token_cap, v_proj_consumed
    );
    return jsonb_build_object('reserved', false, 'reason', 'stale_claim_fenced', 'quota', v_quota);
  end if;

  select *
  into v_conv
  from public.ai_conversations c
  where c.id = v_idem.bound_conversation_id
    and c.customer_id = p_customer_id
  for update;

  if not found or v_conv.is_deleted or v_conv.active_claim_token <> p_claim_token then
    v_quota := public.kc_ai_build_token_quota_json(
      v_date, v_pol.daily_user_token_limit, v_user_settled, v_user_reserved,
      v_pol.project_daily_provider_token_cap, v_proj_consumed
    );
    return jsonb_build_object('reserved', false, 'reason', 'conversation_deleted', 'quota', v_quota);
  end if;

  if v_pol.daily_user_token_limit <= 0 then
    v_quota := public.kc_ai_build_token_quota_json(
      v_date, 0, v_user_settled, v_user_reserved,
      v_pol.project_daily_provider_token_cap, v_proj_consumed
    );
    return jsonb_build_object('reserved', false, 'reason', 'quota_policy_unconfigured', 'quota', v_quota);
  end if;

  if v_pol.project_daily_provider_token_cap <= 0 then
    v_quota := public.kc_ai_build_token_quota_json(
      v_date, v_pol.daily_user_token_limit, v_user_settled, v_user_reserved, 0, v_proj_consumed
    );
    return jsonb_build_object('reserved', false, 'reason', 'project_cap_unverified', 'quota', v_quota);
  end if;

  v_user_remaining := greatest(v_pol.daily_user_token_limit - v_user_settled - v_user_reserved, 0);
  v_proj_remaining := greatest(v_pol.project_daily_provider_token_cap - v_proj_consumed, 0);

  -- Must have room for user input tokens + at least 1 output token (TOK-016, TOK-017).
  if v_user_remaining <= p_user_input_tokens then
    update public.ai_chat_idempotency
    set state = 'failed_retryable', active_reservation_id = null, updated_at = v_now
    where customer_id = p_customer_id and idempotency_key = p_idempotency_key;

    update public.ai_conversations
    set active_claim_token = null, active_claim_expires_at = null, updated_at = v_now
    where id = v_conv.id and active_claim_token = p_claim_token;

    v_quota := public.kc_ai_build_token_quota_json(
      v_date, v_pol.daily_user_token_limit, v_user_settled, v_user_reserved,
      v_pol.project_daily_provider_token_cap, v_proj_consumed
    );
    return jsonb_build_object('reserved', false, 'reason', 'user_quota_exhausted', 'quota', v_quota);
  end if;

  if v_proj_remaining <= 0 then
    update public.ai_chat_idempotency
    set state = 'failed_retryable', active_reservation_id = null, updated_at = v_now
    where customer_id = p_customer_id and idempotency_key = p_idempotency_key;

    update public.ai_conversations
    set active_claim_token = null, active_claim_expires_at = null, updated_at = v_now
    where id = v_conv.id and active_claim_token = p_claim_token;

    v_quota := public.kc_ai_build_token_quota_json(
      v_date, v_pol.daily_user_token_limit, v_user_settled, v_user_reserved,
      v_pol.project_daily_provider_token_cap, v_proj_consumed
    );
    return jsonb_build_object('reserved', false, 'reason', 'project_quota_exhausted', 'quota', v_quota);
  end if;

  v_reserved_user := least(v_user_remaining, p_user_input_tokens + v_pol.max_output_tokens_per_turn);
  v_effective_max_output := v_reserved_user - p_user_input_tokens;
  v_expires := v_now + pg_catalog.make_interval(secs => v_pol.reservation_ttl_seconds);

  update public.ai_token_daily_usage
  set reserved_user_tokens = reserved_user_tokens + v_reserved_user,
      updated_at = v_now
  where customer_id = p_customer_id
    and jakarta_date = v_date
  returning settled_user_tokens, reserved_user_tokens
  into v_user_settled, v_user_reserved;

  insert into public.ai_token_reservations (
    customer_id,
    conversation_id,
    idempotency_key,
    claim_token,
    jakarta_date,
    status,
    configured_model,
    user_input_tokens,
    reserved_user_tokens,
    reserved_provider_tokens,
    expires_at,
    created_at,
    updated_at
  )
  values (
    p_customer_id,
    v_conv.id,
    p_idempotency_key,
    p_claim_token,
    v_date,
    'reserved',
    btrim(p_configured_model),
    p_user_input_tokens,
    v_reserved_user,
    0,
    v_expires,
    v_now,
    v_now
  )
  returning id into v_res_id;

  update public.ai_chat_idempotency
  set active_reservation_id = v_res_id,
      claim_expires_at = v_expires,
      updated_at = v_now
  where customer_id = p_customer_id
    and idempotency_key = p_idempotency_key;

  update public.ai_conversations
  set active_claim_expires_at = v_expires,
      updated_at = v_now
  where id = v_conv.id;

  v_quota := public.kc_ai_build_token_quota_json(
    v_date,
    v_pol.daily_user_token_limit,
    v_user_settled,
    v_user_reserved,
    v_pol.project_daily_provider_token_cap,
    v_proj_consumed
  );

  return jsonb_build_object(
    'reserved', true,
    'reason', 'reserved',
    'reservation_id', v_res_id,
    'jakarta_date', to_char(v_date, 'YYYY-MM-DD'),
    'reserved_user_tokens', v_reserved_user,
    'effective_max_output_tokens', v_effective_max_output,
    'expires_at', v_expires,
    'quota', v_quota
  );
end;
$$;

-- =============================================================================
-- 10. Durable Pre-Dispatch & Post-Dispatch Provider Invocation Accounting (FINAL-001, FINAL-002)
-- =============================================================================
create function public.kc_ai_begin_provider_invocation(
  p_customer_id uuid,
  p_reservation_id uuid,
  p_claim_token uuid,
  p_iteration_index integer,
  p_invocation_kind text,
  p_configured_model text,
  p_conservative_tokens bigint,
  p_project_daily_token_cap_override bigint default null,
  p_now timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_res public.ai_token_reservations%rowtype;
  v_conv public.ai_conversations%rowtype;
  v_pol record;
  v_proj_consumed bigint := 0;
  v_proj_remaining bigint := 0;
  v_inv_id uuid;
  v_reserve bigint := greatest(coalesce(p_conservative_tokens, 0), 0);
begin
  perform public.kc_ai_require_customer(p_customer_id);

  if p_invocation_kind not in ('generate_content', 'count_tokens')
     or p_iteration_index is null or p_iteration_index < 0
     or p_configured_model is null or char_length(btrim(p_configured_model)) = 0 then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  select *
  into v_pol
  from public.kc_ai_resolve_quota_policy(null, p_project_daily_token_cap_override, null, null);

  -- Look up reservation date first so we lock provider_daily in canonical order.
  select *
  into v_res
  from public.ai_token_reservations r
  where r.id = p_reservation_id
    and r.customer_id = p_customer_id;

  if not found then
    return jsonb_build_object('authorized', false, 'reason', 'reservation_not_found');
  end if;

  perform public.kc_ai_reclaim_expired_reservations(null, v_res.jakarta_date, v_now);

  -- Canonical lock order: provider_daily -> reservation -> conversation.
  insert into public.ai_provider_daily_usage (jakarta_date)
  values (v_res.jakarta_date)
  on conflict (jakarta_date) do nothing;

  select (p.provider_total_tokens + p.reserved_provider_tokens + p.estimated_unmeasured_provider_tokens)
  into v_proj_consumed
  from public.ai_provider_daily_usage p
  where p.jakarta_date = v_res.jakarta_date
  for update;

  select *
  into v_res
  from public.ai_token_reservations r
  where r.id = p_reservation_id
    and r.customer_id = p_customer_id
  for update;

  if not found
     or v_res.status <> 'reserved'
     or v_res.claim_token <> p_claim_token
     or v_res.expires_at <= v_now then
    return jsonb_build_object('authorized', false, 'reason', 'stale_claim_fenced');
  end if;

  select *
  into v_conv
  from public.ai_conversations c
  where c.id = v_res.conversation_id
  for update;

  if not found or v_conv.is_deleted or v_conv.active_claim_token <> p_claim_token then
    return jsonb_build_object('authorized', false, 'reason', 'conversation_deleted');
  end if;

  if p_invocation_kind = 'generate_content' then
    if v_pol.project_daily_provider_token_cap <= 0 then
      return jsonb_build_object('authorized', false, 'reason', 'project_cap_unverified');
    end if;

    v_proj_remaining := greatest(v_pol.project_daily_provider_token_cap - v_proj_consumed, 0);
    if v_proj_remaining < v_reserve then
      return jsonb_build_object(
        'authorized', false,
        'reason', 'project_quota_exhausted',
        'project_remaining_tokens', v_proj_remaining
      );
    end if;

    update public.ai_provider_daily_usage
    set reserved_provider_tokens = reserved_provider_tokens + v_reserve,
        updated_at = v_now
    where jakarta_date = v_res.jakarta_date;

    update public.ai_token_reservations
    set reserved_provider_tokens = reserved_provider_tokens + v_reserve,
        updated_at = v_now
    where id = v_res.id;
  else
    v_reserve := 0;
  end if;

  insert into public.ai_provider_invocations (
    reservation_id,
    customer_id,
    jakarta_date,
    iteration_index,
    invocation_kind,
    execution_state,
    configured_model,
    conservative_reserve_tokens,
    reconciled,
    created_at,
    updated_at
  )
  values (
    v_res.id,
    p_customer_id,
    v_res.jakarta_date,
    p_iteration_index,
    p_invocation_kind,
    'potentially_dispatched',
    btrim(p_configured_model),
    v_reserve,
    false,
    v_now,
    v_now
  )
  returning id into v_inv_id;

  return jsonb_build_object(
    'authorized', true,
    'invocation_id', v_inv_id,
    'conservative_reserve_tokens', v_reserve
  );
end;
$$;

create function public.kc_ai_complete_provider_invocation(
  p_customer_id uuid,
  p_invocation_id uuid,
  p_execution_state text,
  p_actual_model_version text default null,
  p_measured_prompt_tokens bigint default null,
  p_measured_cached_tokens bigint default null,
  p_measured_candidates_tokens bigint default null,
  p_measured_thoughts_tokens bigint default null,
  p_measured_tool_use_prompt_tokens bigint default null,
  p_measured_total_tokens bigint default null,
  p_latency_ms integer default null,
  p_error_code text default null,
  p_now timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_inv public.ai_provider_invocations%rowtype;
  v_res public.ai_token_reservations%rowtype;
  v_prompt bigint := greatest(coalesce(p_measured_prompt_tokens, 0), 0);
  v_cached bigint := greatest(coalesce(p_measured_cached_tokens, 0), 0);
  v_cands bigint := greatest(coalesce(p_measured_candidates_tokens, 0), 0);
  v_thoughts bigint := greatest(coalesce(p_measured_thoughts_tokens, 0), 0);
  v_tool_prompt bigint := greatest(coalesce(p_measured_tool_use_prompt_tokens, 0), 0);
  v_total bigint;
  v_liability bigint := 0;
  v_release_reserve bigint := 0;
  v_model_ver text := nullif(btrim(coalesce(p_actual_model_version, '')), '');
  v_next_status text;
begin
  perform public.kc_ai_require_customer(p_customer_id);

  if p_execution_state not in (
    'completed_measured',
    'completed_partial',
    'unknown_outcome',
    'not_dispatched'
  ) then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  select *
  into v_inv
  from public.ai_provider_invocations inv
  where inv.id = p_invocation_id
    and inv.customer_id = p_customer_id;

  if not found then
    return jsonb_build_object('reconciled', false, 'reason', 'invocation_not_found');
  end if;

  -- Canonical lock order: provider_daily -> reservation -> invocation.
  perform 1
  from public.ai_provider_daily_usage p
  where p.jakarta_date = v_inv.jakarta_date
  for update;

  select *
  into v_res
  from public.ai_token_reservations r
  where r.id = v_inv.reservation_id
  for update;

  select *
  into v_inv
  from public.ai_provider_invocations inv
  where inv.id = p_invocation_id
  for update;

  -- Never double-count measured usage and conservative liability for the same invocation (FINAL-001).
  if v_inv.reconciled then
    return jsonb_build_object(
      'reconciled', true,
      'already_reconciled', true,
      'execution_state', v_inv.execution_state
    );
  end if;

  v_release_reserve := v_inv.conservative_reserve_tokens;

  if v_inv.invocation_kind = 'count_tokens' then
    update public.ai_provider_invocations
    set execution_state = p_execution_state,
        actual_model_version = coalesce(v_model_ver, actual_model_version),
        reconciled = true,
        latency_ms = p_latency_ms,
        error_code = p_error_code,
        updated_at = v_now
    where id = v_inv.id;

    if p_execution_state <> 'not_dispatched' then
      update public.ai_provider_daily_usage
      set count_tokens_invocation_count = count_tokens_invocation_count + 1,
          updated_at = v_now
      where jakarta_date = v_inv.jakarta_date;
    end if;

    return jsonb_build_object('reconciled', true, 'execution_state', p_execution_state);
  end if;

  -- Non-overlapping total computation (cachedContentTokenCount is a subset of promptTokenCount).
  if p_measured_total_tokens is not null and p_measured_total_tokens >= 0 then
    v_total := p_measured_total_tokens;
  elsif p_execution_state in ('completed_measured', 'completed_partial') then
    v_total := v_prompt + v_cands + v_thoughts + v_tool_prompt;
  else
    v_total := 0;
  end if;

  if p_execution_state = 'completed_measured' then
    v_liability := 0;
  elsif p_execution_state = 'completed_partial' then
    v_liability := greatest(v_inv.conservative_reserve_tokens - v_total, 0);
  elsif p_execution_state = 'unknown_outcome' then
    v_prompt := 0;
    v_cached := 0;
    v_cands := 0;
    v_thoughts := 0;
    v_tool_prompt := 0;
    v_total := 0;
    v_liability := v_inv.conservative_reserve_tokens;
  else
    -- Definitively not dispatched -> 0 measured, 0 liability.
    v_prompt := 0;
    v_cached := 0;
    v_cands := 0;
    v_thoughts := 0;
    v_tool_prompt := 0;
    v_total := 0;
    v_liability := 0;
  end if;

  update public.ai_provider_invocations
  set execution_state = p_execution_state,
      actual_model_version = coalesce(v_model_ver, actual_model_version),
      measured_prompt_tokens = case when p_execution_state in ('completed_measured', 'completed_partial') then p_measured_prompt_tokens else null end,
      measured_cached_tokens = case when p_execution_state in ('completed_measured', 'completed_partial') then p_measured_cached_tokens else null end,
      measured_candidates_tokens = case when p_execution_state in ('completed_measured', 'completed_partial') then p_measured_candidates_tokens else null end,
      measured_thoughts_tokens = case when p_execution_state in ('completed_measured', 'completed_partial') then p_measured_thoughts_tokens else null end,
      measured_tool_use_prompt_tokens = case when p_execution_state in ('completed_measured', 'completed_partial') then p_measured_tool_use_prompt_tokens else null end,
      measured_total_tokens = case when p_execution_state in ('completed_measured', 'completed_partial') then v_total else null end,
      accounted_liability_tokens = v_liability,
      reconciled = true,
      latency_ms = p_latency_ms,
      error_code = p_error_code,
      updated_at = v_now
  where id = v_inv.id;

  v_next_status := case
    when p_execution_state = 'not_dispatched' then v_res.provider_usage_status
    when p_execution_state = 'completed_measured' and v_res.provider_usage_status in ('not_invoked', 'measured') then 'measured'
    when p_execution_state = 'unknown_outcome' and v_res.provider_usage_status in ('not_invoked', 'unknown') then 'unknown'
    else 'partial'
  end;

  update public.ai_token_reservations
  set reserved_provider_tokens = greatest(reserved_provider_tokens - v_release_reserve, 0),
      actual_model_version = coalesce(v_model_ver, actual_model_version),
      provider_invocation_count = provider_invocation_count + case when p_execution_state <> 'not_dispatched' then 1 else 0 end,
      provider_prompt_tokens = provider_prompt_tokens + v_prompt,
      provider_cached_tokens = provider_cached_tokens + v_cached,
      provider_candidates_tokens = provider_candidates_tokens + v_cands,
      provider_thoughts_tokens = provider_thoughts_tokens + v_thoughts,
      provider_tool_use_prompt_tokens = provider_tool_use_prompt_tokens + v_tool_prompt,
      provider_total_tokens = provider_total_tokens + v_total,
      estimated_unmeasured_provider_tokens = estimated_unmeasured_provider_tokens + v_liability,
      provider_usage_status = v_next_status,
      updated_at = v_now
  where id = v_res.id;

  update public.ai_provider_daily_usage
  set reserved_provider_tokens = greatest(reserved_provider_tokens - v_release_reserve, 0),
      provider_invocation_count = provider_invocation_count + case when p_execution_state <> 'not_dispatched' then 1 else 0 end,
      provider_prompt_tokens = provider_prompt_tokens + v_prompt,
      provider_cached_tokens = provider_cached_tokens + v_cached,
      provider_candidates_tokens = provider_candidates_tokens + v_cands,
      provider_thoughts_tokens = provider_thoughts_tokens + v_thoughts,
      provider_tool_use_prompt_tokens = provider_tool_use_prompt_tokens + v_tool_prompt,
      provider_total_tokens = provider_total_tokens + v_total,
      estimated_unmeasured_provider_tokens = estimated_unmeasured_provider_tokens + v_liability,
      updated_at = v_now
  where jakarta_date = v_inv.jakarta_date;

  return jsonb_build_object(
    'reconciled', true,
    'execution_state', p_execution_state,
    'measured_total_tokens', v_total,
    'accounted_liability_tokens', v_liability
  );
end;
$$;

-- =============================================================================
-- 11. Step 9: Fenced Atomic Settlement & Safe Release RPCs (REV-002, FINAL-002/004)
-- =============================================================================
create function public.kc_ai_settle_chat_turn(
  p_customer_id uuid,
  p_reservation_id uuid,
  p_claim_token uuid,
  p_user_message text,
  p_assistant_reply text,
  p_recommendations jsonb,
  p_user_output_tokens integer,
  p_tool_invocation_count integer default 0,
  p_orchestration_iterations integer default 1,
  p_daily_user_token_limit_override integer default null,
  p_project_daily_token_cap_override bigint default null,
  p_now timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_res public.ai_token_reservations%rowtype;
  v_idem public.ai_chat_idempotency%rowtype;
  v_conv public.ai_conversations%rowtype;
  v_pol record;
  v_user_settled integer := 0;
  v_user_reserved integer := 0;
  v_proj_consumed bigint := 0;
  v_actual_user integer;
  v_billed_user integer;
  v_next_turn integer;
  v_safe_title text;
  v_msg_expires timestamptz;
  v_snap_expires timestamptz;
  v_quota jsonb;
  v_snapshot jsonb;
  v_recs jsonb := coalesce(p_recommendations, '[]'::jsonb);
  v_unrec_sum bigint := 0;
begin
  perform public.kc_ai_require_customer(p_customer_id);

  if p_user_output_tokens is null or p_user_output_tokens < 0
     or p_user_message is null or char_length(btrim(p_user_message)) = 0
     or p_assistant_reply is null or char_length(btrim(p_assistant_reply)) = 0
     or jsonb_typeof(v_recs) <> 'array' then
    raise exception 'KC_AI_INVALID_INPUT'
      using errcode = 'P0001', detail = 'KC_AI_INVALID_INPUT';
  end if;

  select *
  into v_pol
  from public.kc_ai_resolve_quota_policy(
    p_daily_user_token_limit_override,
    p_project_daily_token_cap_override,
    null,
    null
  );

  select *
  into v_res
  from public.ai_token_reservations r
  where r.id = p_reservation_id
    and r.customer_id = p_customer_id;

  if not found then
    return jsonb_build_object('settled', false, 'reason', 'reservation_not_found');
  end if;

  -- Canonical lock order: provider_daily -> user_daily -> idempotency -> reservation -> conversation.
  -- Anchored strictly to v_res.jakarta_date (cross-midnight safe!).
  perform 1
  from public.ai_provider_daily_usage p
  where p.jakarta_date = v_res.jakarta_date
  for update;

  select u.settled_user_tokens, u.reserved_user_tokens
  into v_user_settled, v_user_reserved
  from public.ai_token_daily_usage u
  where u.customer_id = p_customer_id
    and u.jakarta_date = v_res.jakarta_date
  for update;

  select *
  into v_idem
  from public.ai_chat_idempotency idem
  where idem.customer_id = p_customer_id
    and idem.idempotency_key = v_res.idempotency_key
  for update;

  select *
  into v_res
  from public.ai_token_reservations r
  where r.id = p_reservation_id
  for update;

  select *
  into v_conv
  from public.ai_conversations c
  where c.id = v_res.conversation_id
  for update;

  -- Idempotent return if this exact reservation was already settled.
  if v_res.status = 'settled' and v_idem.state = 'settled' then
    select (p.provider_total_tokens + p.reserved_provider_tokens + p.estimated_unmeasured_provider_tokens)
    into v_proj_consumed
    from public.ai_provider_daily_usage p
    where p.jakarta_date = v_res.jakarta_date;

    v_quota := public.kc_ai_build_token_quota_json(
      v_res.jakarta_date, v_pol.daily_user_token_limit, v_user_settled, v_user_reserved,
      v_pol.project_daily_provider_token_cap, v_proj_consumed
    );
    return jsonb_build_object(
      'settled', true,
      'already_settled', true,
      'response_snapshot', v_idem.response_snapshot,
      'quota', v_quota
    );
  end if;

  -- Stale worker & deleted-conversation fencing (REV-002, REV-004, FINAL-004).
  if v_res.status <> 'reserved'
     or v_res.claim_token <> p_claim_token
     or v_res.expires_at <= v_now
     or not found
     or v_conv.is_deleted
     or v_conv.active_claim_token <> p_claim_token then
    select (p.provider_total_tokens + p.reserved_provider_tokens + p.estimated_unmeasured_provider_tokens)
    into v_proj_consumed
    from public.ai_provider_daily_usage p
    where p.jakarta_date = v_res.jakarta_date;

    v_quota := public.kc_ai_build_token_quota_json(
      v_res.jakarta_date, v_pol.daily_user_token_limit, v_user_settled, v_user_reserved,
      v_pol.project_daily_provider_token_cap, v_proj_consumed
    );
    return jsonb_build_object(
      'settled', false,
      'reason', case when v_conv.is_deleted then 'conversation_deleted' else 'stale_claim_fenced' end,
      'quota', v_quota
    );
  end if;

  -- Enforce user usage cannot exceed authorized reservation or cause negative balance (FINAL-002).
  v_actual_user := v_res.user_input_tokens + p_user_output_tokens;
  if v_actual_user > v_res.reserved_user_tokens then
    -- Accounting mismatch: refuse silent overcharging or negative balance (FINAL-002).
    -- Release user reservation safely and return explicit accounting_mismatch.
    update public.ai_token_reservations
    set status = 'released',
        user_output_tokens = p_user_output_tokens,
        actual_user_tokens = v_actual_user,
        billed_user_tokens = 0,
        failure_reason = 'output_exceeded_reservation',
        updated_at = v_now
    where id = v_res.id;

    update public.ai_token_daily_usage
    set reserved_user_tokens = greatest(reserved_user_tokens - v_res.reserved_user_tokens, 0),
        updated_at = v_now
    where customer_id = p_customer_id
      and jakarta_date = v_res.jakarta_date
    returning settled_user_tokens, reserved_user_tokens
    into v_user_settled, v_user_reserved;

    update public.ai_chat_idempotency
    set state = 'failed_retryable', active_reservation_id = null, updated_at = v_now
    where customer_id = p_customer_id and idempotency_key = v_res.idempotency_key;

    update public.ai_conversations
    set active_claim_token = null, active_claim_expires_at = null, updated_at = v_now
    where id = v_conv.id and active_claim_token = p_claim_token;

    select (p.provider_total_tokens + p.reserved_provider_tokens + p.estimated_unmeasured_provider_tokens)
    into v_proj_consumed
    from public.ai_provider_daily_usage p
    where p.jakarta_date = v_res.jakarta_date;

    v_quota := public.kc_ai_build_token_quota_json(
      v_res.jakarta_date, v_pol.daily_user_token_limit, v_user_settled, v_user_reserved,
      v_pol.project_daily_provider_token_cap, v_proj_consumed
    );
    return jsonb_build_object(
      'settled', false,
      'reason', 'accounting_mismatch_exceeded_reservation',
      'quota', v_quota
    );
  end if;

  v_billed_user := least(v_actual_user, greatest(v_pol.daily_user_token_limit - v_user_settled, 0));

  -- Reconcile any lingering unreconciled provider reserve cleanly (should normally be 0).
  with unreconciled as (
    update public.ai_provider_invocations inv
    set execution_state = 'unknown_outcome',
        accounted_liability_tokens = inv.conservative_reserve_tokens,
        reconciled = true,
        updated_at = v_now
    where inv.reservation_id = v_res.id
      and not inv.reconciled
      and inv.execution_state in ('authorized', 'potentially_dispatched')
    returning inv.conservative_reserve_tokens
  )
  select coalesce(sum(conservative_reserve_tokens), 0)::bigint into v_unrec_sum from unreconciled;

  update public.ai_token_daily_usage
  set settled_user_tokens = settled_user_tokens + v_billed_user,
      reserved_user_tokens = greatest(reserved_user_tokens - v_res.reserved_user_tokens, 0),
      request_count = request_count + 1,
      updated_at = v_now
  where customer_id = p_customer_id
    and jakarta_date = v_res.jakarta_date
  returning settled_user_tokens, reserved_user_tokens
  into v_user_settled, v_user_reserved;

  update public.ai_provider_daily_usage
  set reserved_provider_tokens = greatest(reserved_provider_tokens - v_res.reserved_provider_tokens, 0),
      estimated_unmeasured_provider_tokens = estimated_unmeasured_provider_tokens + v_unrec_sum,
      settled_user_tokens = settled_user_tokens + v_billed_user,
      updated_at = v_now
  where jakarta_date = v_res.jakarta_date
  returning (provider_total_tokens + reserved_provider_tokens + estimated_unmeasured_provider_tokens)
  into v_proj_consumed;

  -- Append user + assistant turn atomically with monotonic turn_index.
  v_next_turn := v_conv.turn_count + 1;
  v_msg_expires := v_now + pg_catalog.make_interval(days => v_pol.message_retention_days);
  v_snap_expires := v_now + pg_catalog.make_interval(secs => v_pol.snapshot_ttl_seconds);

  insert into public.ai_conversation_messages (
    conversation_id, customer_id, turn_index, role, content, recommendations, reservation_id, expires_at, created_at
  ) values
    (v_conv.id, p_customer_id, v_next_turn, 'user', btrim(p_user_message), '[]'::jsonb, v_res.id, v_msg_expires, v_now),
    (v_conv.id, p_customer_id, v_next_turn, 'assistant', btrim(p_assistant_reply), v_recs, v_res.id, v_msg_expires, v_now);

  -- Deterministic safe conversation title from first user message (no extra LLM call, REV-004).
  v_safe_title := v_conv.title;
  if v_safe_title is null then
    v_safe_title := left(
      btrim(regexp_replace(p_user_message, '[\x00-\x1F\x7F\s]+', ' ', 'g')),
      80
    );
    if char_length(v_safe_title) = 0 then
      v_safe_title := null;
    end if;
  end if;

  update public.ai_conversations
  set title = v_safe_title,
      turn_count = v_next_turn,
      active_claim_token = null,
      active_claim_expires_at = null,
      updated_at = v_now
  where id = v_conv.id;

  update public.ai_token_reservations
  set status = 'settled',
      reserved_provider_tokens = 0,
      user_output_tokens = p_user_output_tokens,
      actual_user_tokens = v_actual_user,
      billed_user_tokens = v_billed_user,
      estimated_unmeasured_provider_tokens = estimated_unmeasured_provider_tokens + v_unrec_sum,
      tool_invocation_count = greatest(coalesce(p_tool_invocation_count, 0), 0),
      orchestration_iterations = greatest(coalesce(p_orchestration_iterations, 1), 0),
      updated_at = v_now
  where id = v_res.id;

  -- Build quota snapshot for the *current* Jakarta date (if midnight passed, reflect fresh day cleanly).
  if public.kc_ai_jakarta_today(v_now) <> v_res.jakarta_date then
    v_quota := public.kc_ai_get_token_quota_status(
      p_customer_id,
      p_daily_user_token_limit_override,
      p_project_daily_token_cap_override,
      v_now
    );
  else
    v_quota := public.kc_ai_build_token_quota_json(
      v_res.jakarta_date,
      v_pol.daily_user_token_limit,
      v_user_settled,
      v_user_reserved,
      v_pol.project_daily_provider_token_cap,
      v_proj_consumed
    );
  end if;

  v_snapshot := jsonb_build_object(
    'status', 'ai_response',
    'assistant_name', 'Bow Wow',
    'conversation_id', v_conv.id,
    'turn_index', v_next_turn,
    'reply', btrim(p_assistant_reply),
    'recommendations', v_recs,
    'turn_usage', jsonb_build_object(
      'unit', 'tokens',
      'user_input_tokens', v_res.user_input_tokens,
      'user_output_tokens', p_user_output_tokens,
      'user_total_tokens', v_actual_user,
      'billed_user_tokens', v_billed_user
    ),
    'transaction_capabilities', jsonb_build_object(
      'can_modify_cart', false,
      'can_checkout', false,
      'action', 'view_detail_only'
    )
  );

  update public.ai_chat_idempotency
  set state = 'settled',
      active_reservation_id = v_res.id,
      response_snapshot = v_snapshot,
      response_snapshot_expires_at = v_snap_expires,
      snapshot_purged_reason = null,
      updated_at = v_now
  where customer_id = p_customer_id
    and idempotency_key = v_res.idempotency_key;

  return jsonb_build_object(
    'settled', true,
    'already_settled', false,
    'response_snapshot', v_snapshot,
    'quota', v_quota
  );
end;
$$;

create function public.kc_ai_release_chat_turn(
  p_customer_id uuid,
  p_idempotency_key text,
  p_claim_token uuid,
  p_reservation_id uuid default null,
  p_failure_reason text default 'execution_failed',
  p_daily_user_token_limit_override integer default null,
  p_project_daily_token_cap_override bigint default null,
  p_now timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_date date := public.kc_ai_jakarta_today(v_now);
  v_pol record;
  v_idem public.ai_chat_idempotency%rowtype;
  v_res public.ai_token_reservations%rowtype;
  v_target_res_id uuid;
  v_res_date date;
  v_unrec_sum bigint := 0;
  v_quota jsonb;
begin
  perform public.kc_ai_require_customer(p_customer_id);

  select *
  into v_pol
  from public.kc_ai_resolve_quota_policy(
    p_daily_user_token_limit_override,
    p_project_daily_token_cap_override,
    null,
    null
  );

  select *
  into v_idem
  from public.ai_chat_idempotency idem
  where idem.customer_id = p_customer_id
    and idem.idempotency_key = p_idempotency_key;

  if not found then
    return jsonb_build_object(
      'released', false,
      'reason', 'claim_not_found',
      'quota', public.kc_ai_get_token_quota_status(p_customer_id, p_daily_user_token_limit_override, p_project_daily_token_cap_override, v_now)
    );
  end if;

  v_target_res_id := coalesce(p_reservation_id, v_idem.active_reservation_id);
  if v_target_res_id is not null then
    select r.jakarta_date into v_res_date
    from public.ai_token_reservations r
    where r.id = v_target_res_id and r.customer_id = p_customer_id;
  end if;
  v_res_date := coalesce(v_res_date, v_date);

  -- Canonical lock order: provider_daily -> user_daily -> idempotency -> reservation -> conversation.
  perform 1
  from public.ai_provider_daily_usage p
  where p.jakarta_date = v_res_date
  for update;

  perform 1
  from public.ai_token_daily_usage u
  where u.customer_id = p_customer_id
    and u.jakarta_date = v_res_date
  for update;

  select *
  into v_idem
  from public.ai_chat_idempotency idem
  where idem.customer_id = p_customer_id
    and idem.idempotency_key = p_idempotency_key
  for update;

  if v_idem.claim_token <> p_claim_token then
    return jsonb_build_object(
      'released', false,
      'reason', 'stale_claim_fenced',
      'quota', public.kc_ai_get_token_quota_status(p_customer_id, p_daily_user_token_limit_override, p_project_daily_token_cap_override, v_now)
    );
  end if;

  if v_target_res_id is not null then
    select *
    into v_res
    from public.ai_token_reservations r
    where r.id = v_target_res_id
      and r.customer_id = p_customer_id
    for update;

    if found and v_res.status = 'reserved' and v_res.claim_token = p_claim_token then
      -- Convert any unreconciled potentially-dispatched invocation conservatively to unknown_outcome.
      with unreconciled as (
        update public.ai_provider_invocations inv
        set execution_state = 'unknown_outcome',
            accounted_liability_tokens = inv.conservative_reserve_tokens,
            reconciled = true,
            error_code = coalesce(inv.error_code, p_failure_reason),
            updated_at = v_now
        where inv.reservation_id = v_res.id
          and not inv.reconciled
          and inv.execution_state in ('authorized', 'potentially_dispatched')
        returning inv.conservative_reserve_tokens
      )
      select coalesce(sum(conservative_reserve_tokens), 0)::bigint into v_unrec_sum from unreconciled;

      update public.ai_token_reservations
      set status = 'released',
          reserved_provider_tokens = 0,
          billed_user_tokens = 0,
          estimated_unmeasured_provider_tokens = estimated_unmeasured_provider_tokens + v_unrec_sum,
          provider_usage_status = case
            when v_unrec_sum > 0 and provider_total_tokens > 0 then 'partial'
            when v_unrec_sum > 0 then 'unknown'
            else provider_usage_status
          end,
          failure_reason = coalesce(nullif(btrim(coalesce(p_failure_reason, '')), ''), 'execution_failed'),
          updated_at = v_now
      where id = v_res.id;

      update public.ai_token_daily_usage
      set reserved_user_tokens = greatest(reserved_user_tokens - v_res.reserved_user_tokens, 0),
          updated_at = v_now
      where customer_id = p_customer_id
        and jakarta_date = v_res.jakarta_date;

      update public.ai_provider_daily_usage
      set reserved_provider_tokens = greatest(reserved_provider_tokens - v_res.reserved_provider_tokens, 0),
          estimated_unmeasured_provider_tokens = estimated_unmeasured_provider_tokens + v_unrec_sum,
          updated_at = v_now
      where jakarta_date = v_res.jakarta_date;
    end if;
  end if;

  if v_idem.state = 'claimed' then
    update public.ai_chat_idempotency
    set state = 'failed_retryable',
        active_reservation_id = null,
        updated_at = v_now
    where customer_id = p_customer_id
      and idempotency_key = p_idempotency_key;
  end if;

  update public.ai_conversations
  set active_claim_token = null,
      active_claim_expires_at = null,
      updated_at = v_now
  where id = v_idem.bound_conversation_id
    and active_claim_token = p_claim_token;

  v_quota := public.kc_ai_get_token_quota_status(
    p_customer_id,
    p_daily_user_token_limit_override,
    p_project_daily_token_cap_override,
    v_now
  );

  return jsonb_build_object(
    'released', true,
    'quota', v_quota
  );
end;
$$;

-- =============================================================================
-- 12. User-Isolated Conversation Query & Truthful Hard-Delete RPCs (FINAL-004/005)
-- =============================================================================
create function public.kc_ai_list_conversations(
  p_customer_id uuid,
  p_limit integer default 20,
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
  v_items jsonb;
begin
  perform public.kc_ai_require_customer(p_customer_id);
  perform public.kc_ai_purge_expired_content(p_customer_id, v_now);

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', c.id,
        'title', c.title,
        'turn_count', c.turn_count,
        'created_at', c.created_at,
        'updated_at', c.updated_at
      )
      order by c.updated_at desc, c.id desc
    ),
    '[]'::jsonb
  )
  into v_items
  from (
    select id, title, turn_count, created_at, updated_at
    from public.ai_conversations
    where customer_id = p_customer_id
      and not is_deleted
    order by updated_at desc, id desc
    limit v_limit
  ) c;

  return jsonb_build_object('conversations', v_items);
end;
$$;

create function public.kc_ai_get_conversation_messages(
  p_customer_id uuid,
  p_conversation_id uuid,
  p_limit integer default 40,
  p_before_turn_index integer default null,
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
  v_messages jsonb;
  v_has_more boolean := false;
begin
  perform public.kc_ai_require_customer(p_customer_id);
  perform public.kc_ai_purge_expired_content(p_customer_id, v_now);

  select *
  into v_conv
  from public.ai_conversations c
  where c.id = p_conversation_id
    and c.customer_id = p_customer_id
    and not c.is_deleted;

  if not found then
    raise exception 'KC_AI_CONVERSATION_NOT_FOUND'
      using errcode = 'P0001', detail = 'KC_AI_CONVERSATION_NOT_FOUND';
  end if;

  with page_desc as (
    select m.id, m.turn_index, m.role, m.content, m.recommendations, m.created_at
    from public.ai_conversation_messages m
    where m.conversation_id = v_conv.id
      and m.customer_id = p_customer_id
      and m.expires_at > v_now
      and (p_before_turn_index is null or m.turn_index < p_before_turn_index)
    order by m.turn_index desc,
      case when m.role = 'assistant' then 0 else 1 end asc,
      m.id desc
    limit v_limit + 1
  ),
  trimmed as (
    select *
    from page_desc
    limit v_limit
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
            'created_at', t.created_at
          )
          order by t.turn_index asc,
            case when t.role = 'user' then 0 else 1 end asc,
            t.id asc
        )
        from trimmed t
      ),
      '[]'::jsonb
    )
  into v_has_more, v_messages;

  return jsonb_build_object(
    'conversation', jsonb_build_object(
      'id', v_conv.id,
      'title', v_conv.title,
      'turn_count', v_conv.turn_count,
      'created_at', v_conv.created_at,
      'updated_at', v_conv.updated_at
    ),
    'messages', v_messages,
    'has_more', v_has_more
  );
end;
$$;

-- Truthful hard-delete of conversation content + snapshot scrub + mid-flight fencing (FINAL-004).
-- Retains numeric token usage records and idempotency tombstones only.
create function public.kc_ai_delete_conversation_history(
  p_customer_id uuid,
  p_conversation_id uuid,
  p_now timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_now timestamptz := coalesce(p_now, now());
  v_conv public.ai_conversations%rowtype;
  v_deleted_messages integer := 0;
  v_scrubbed_snapshots integer := 0;
begin
  perform public.kc_ai_require_customer(p_customer_id);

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

  delete from public.ai_conversation_messages m
  where m.conversation_id = v_conv.id
    and m.customer_id = p_customer_id;
  get diagnostics v_deleted_messages = row_count;

  -- Scrub cached response content from idempotency rows while preserving tombstones (FINAL-004).
  update public.ai_chat_idempotency idem
  set response_snapshot = null,
      snapshot_purged_reason = 'deleted_by_user',
      updated_at = v_now
  where idem.bound_conversation_id = v_conv.id
    and idem.customer_id = p_customer_id
    and (idem.response_snapshot is not null or idem.snapshot_purged_reason is null);
  get diagnostics v_scrubbed_snapshots = row_count;

  -- Clear title and active_claim_token so any in-flight worker is fenced on settlement.
  update public.ai_conversations
  set is_deleted = true,
      deleted_at = coalesce(deleted_at, v_now),
      title = null,
      active_claim_token = null,
      active_claim_expires_at = null,
      updated_at = v_now
  where id = v_conv.id;

  return jsonb_build_object(
    'deleted', true,
    'conversation_id', v_conv.id,
    'deleted_messages', v_deleted_messages,
    'scrubbed_snapshots', v_scrubbed_snapshots
  );
end;
$$;

-- =============================================================================
-- 13. Strict service_role-Only Privileges on All Accounting & Conversation RPCs
-- =============================================================================
revoke all on function
  public.kc_ai_next_jakarta_reset_at(date),
  public.kc_ai_resolve_quota_policy(integer, bigint, integer, integer),
  public.kc_ai_purge_expired_content(uuid, timestamptz),
  public.kc_ai_reclaim_expired_reservations(uuid, date, timestamptz),
  public.kc_ai_build_token_quota_json(date, integer, integer, integer, bigint, bigint),
  public.kc_ai_get_token_quota_status(uuid, integer, bigint, timestamptz),
  public.kc_ai_lookup_or_claim_chat_turn(uuid, text, text, uuid, boolean, integer, bigint, integer, integer, integer, timestamptz),
  public.kc_ai_reserve_turn_budget(uuid, text, uuid, text, integer, integer, bigint, integer, integer, timestamptz),
  public.kc_ai_begin_provider_invocation(uuid, uuid, uuid, integer, text, text, bigint, bigint, timestamptz),
  public.kc_ai_complete_provider_invocation(uuid, uuid, text, text, bigint, bigint, bigint, bigint, bigint, bigint, integer, text, timestamptz),
  public.kc_ai_settle_chat_turn(uuid, uuid, uuid, text, text, jsonb, integer, integer, integer, integer, bigint, timestamptz),
  public.kc_ai_release_chat_turn(uuid, text, uuid, uuid, text, integer, bigint, timestamptz),
  public.kc_ai_list_conversations(uuid, integer, timestamptz),
  public.kc_ai_get_conversation_messages(uuid, uuid, integer, integer, timestamptz),
  public.kc_ai_delete_conversation_history(uuid, uuid, timestamptz)
from public, anon, authenticated, ai_reader;

grant execute on function
  public.kc_ai_next_jakarta_reset_at(date),
  public.kc_ai_resolve_quota_policy(integer, bigint, integer, integer),
  public.kc_ai_purge_expired_content(uuid, timestamptz),
  public.kc_ai_reclaim_expired_reservations(uuid, date, timestamptz),
  public.kc_ai_build_token_quota_json(date, integer, integer, integer, bigint, bigint),
  public.kc_ai_get_token_quota_status(uuid, integer, bigint, timestamptz),
  public.kc_ai_lookup_or_claim_chat_turn(uuid, text, text, uuid, boolean, integer, bigint, integer, integer, integer, timestamptz),
  public.kc_ai_reserve_turn_budget(uuid, text, uuid, text, integer, integer, bigint, integer, integer, timestamptz),
  public.kc_ai_begin_provider_invocation(uuid, uuid, uuid, integer, text, text, bigint, bigint, timestamptz),
  public.kc_ai_complete_provider_invocation(uuid, uuid, text, text, bigint, bigint, bigint, bigint, bigint, bigint, integer, text, timestamptz),
  public.kc_ai_settle_chat_turn(uuid, uuid, uuid, text, text, jsonb, integer, integer, integer, integer, bigint, timestamptz),
  public.kc_ai_release_chat_turn(uuid, text, uuid, uuid, text, integer, bigint, timestamptz),
  public.kc_ai_list_conversations(uuid, integer, timestamptz),
  public.kc_ai_get_conversation_messages(uuid, uuid, integer, integer, timestamptz),
  public.kc_ai_delete_conversation_history(uuid, uuid, timestamptz)
to service_role;

commit;
