-- Additive internal read-only structured catalog v2 lookup with intent-driven
-- adaptive diversity, price range, exclude terms, and single availability mode.
-- Existing public.kc_ai_select_catalog (8-arg) and all other RPCs remain unchanged.
begin;

create function public.kc_ai_select_catalog_v2(
  p_query text,
  p_category text,
  p_stall_name text,
  p_min_price integer,
  p_max_price integer,
  p_exclude_terms text[],
  p_sort text,
  p_limit integer,
  p_extreme boolean,
  p_availability_mode text,
  p_diversity_mode text
) returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_stall_count integer;
  v_category_count integer;
  v_category_labels text[];
  v_result jsonb;
begin
  -- Strict input validation (single non-contradictory availability_mode,
  -- valid price bounds, bounded exclude_terms, and forbidden diversity on extreme).
  if p_sort is null or p_sort not in ('priceAsc', 'priceDesc')
    or p_limit is null or p_limit not between 1 and 50
    or (p_min_price is not null and (p_min_price < 0 or p_min_price > 100000000))
    or (p_max_price is not null and (p_max_price < 0 or p_max_price > 100000000))
    or (p_min_price is not null and p_max_price is not null and p_min_price > p_max_price)
    or p_availability_mode is null
    or p_availability_mode not in ('orderable_only', 'include_unavailable', 'unavailable_only')
    or p_diversity_mode is null
    or p_diversity_mode not in ('none', 'food_broad', 'category_spread', 'catalog_broad')
    or (coalesce(p_extreme, false) and p_diversity_mode <> 'none')
    or char_length(coalesce(p_query, '')) > 500
    or char_length(coalesce(p_stall_name, '')) > 120
    or (
      p_category is not null
      and p_category not in (
        'makanan',
        'makanan utama',
        'makanan berat',
        'makanan ringan',
        'makanan penutup',
        'camilan',
        'minuman'
      )
    )
    or (
      p_exclude_terms is not null
      and coalesce(array_length(p_exclude_terms, 1), 0) > 6
    )
    or (
      p_exclude_terms is not null
      and exists (
        select 1
        from unnest(p_exclude_terms) as ex(term)
        where ex.term is null
          or char_length(btrim(ex.term)) < 2
          or char_length(ex.term) > 60
      )
    )
  then
    raise exception 'KC_AI_INVALID_INPUT' using errcode = 'P0001';
  end if;

  if p_stall_name is not null then
    select count(*) into v_stall_count
    from public.catalog_stalls s
    where s.is_listed
      and lower(btrim(s.name)) = lower(btrim(p_stall_name));
    if v_stall_count <> 1 then
      return jsonb_build_object(
        'items', '[]'::jsonb,
        'matching_count', 0,
        'tie_count', 0,
        'clarification', 'Nama kantin belum dapat dipastikan. Sebutkan nama kantin yang tepat.'
      );
    end if;
  end if;

  -- Recognized catalog labels only; never fabricate food taxonomy for arbitrary
  -- custom Owner categories (OWNER-004 has no category type column).
  -- Symmetric prefix matching: 'makanan %' alongside 'minuman %'.
  -- Arbitrary custom categories remain 100% eligible when p_category is null.
  v_category_labels := case
    when p_category = 'makanan' then array[
      'makanan',
      'makanan utama',
      'makanan berat',
      'makanan ringan',
      'camilan',
      'makanan penutup'
    ]
    else array[p_category]
  end;

  if p_category is not null then
    select count(*) into v_category_count
    from public.catalog_menu_items m
    join public.catalog_stalls s on s.id = m.stall_id
    where s.is_listed
      and not m.is_archived
      and (p_stall_name is null or lower(btrim(s.name)) = lower(btrim(p_stall_name)))
      and (
        lower(btrim(m.category)) = any(v_category_labels)
        or (p_category = 'makanan' and lower(btrim(m.category)) like 'makanan %')
        or (p_category = 'minuman' and lower(btrim(m.category)) like 'minuman %')
      );
    if v_category_count = 0 then
      return jsonb_build_object(
        'items', '[]'::jsonb,
        'matching_count', 0,
        'tie_count', 0,
        'clarification', 'Kategori katalog belum dapat dipastikan. Sebutkan kategori atau nama menu yang tepat.'
      );
    end if;
  end if;

  with eligible as (
    select
      m.id,
      m.stall_id,
      m.name,
      m.description,
      m.category,
      m.price,
      m.photo_path,
      m.is_available,
      s.name as stall_name,
      s.block,
      s.wait_minutes,
      s.is_open as stall_is_open,
      (u.banned_until is null or u.banned_until <= now()) as owner_active,
      (
        m.is_available
        and s.is_open
        and (u.banned_until is null or u.banned_until <= now())
      ) as orderable
    from public.catalog_menu_items m
    join public.catalog_stalls s on s.id = m.stall_id
    join auth.users u on u.id = s.owner_id
    where s.is_listed
      and m.is_listed
      and not m.is_archived
      and (
        (
          p_availability_mode = 'orderable_only'
          and m.is_available
          and s.is_open
          and (u.banned_until is null or u.banned_until <= now())
        )
        or p_availability_mode = 'include_unavailable'
        or (
          p_availability_mode = 'unavailable_only'
          and not (
            m.is_available
            and s.is_open
            and (u.banned_until is null or u.banned_until <= now())
          )
        )
      )
      and (p_min_price is null or m.price >= p_min_price)
      and (p_max_price is null or m.price <= p_max_price)
      and (p_stall_name is null or lower(btrim(s.name)) = lower(btrim(p_stall_name)))
      and (
        p_category is null
        or lower(btrim(m.category)) = any(v_category_labels)
        or (p_category = 'makanan' and lower(btrim(m.category)) like 'makanan %')
        or (p_category = 'minuman' and lower(btrim(m.category)) like 'minuman %')
      )
      and not exists (
        select 1
        from unnest(
          regexp_split_to_array(lower(btrim(coalesce(p_query, ''))), '\s+')
        ) as t(tok)
        where char_length(t.tok) >= 2
          and strpos(
            lower(m.name || ' ' || m.category || ' ' || m.description || ' ' || s.name),
            t.tok
          ) = 0
      )
      and (
        p_exclude_terms is null
        or not exists (
          select 1
          from unnest(p_exclude_terms) as ex(term)
          where case
            when char_length(btrim(ex.term)) <= 3 then
              lower(m.name || ' ' || m.category || ' ' || m.description || ' ' || s.name)
                ~ ('\m' || regexp_replace(lower(btrim(ex.term)), '([.^$*+?()\[\]{}|\\])', '\\\1', 'g') || '\M')
            else
              strpos(
                lower(m.name || ' ' || m.category || ' ' || m.description || ' ' || s.name),
                lower(btrim(ex.term))
              ) > 0
          end
        )
      )
  ),
  exact_stats as (
    select
      e.price,
      row_number() over (
        order by
          case when p_sort = 'priceAsc' then e.price end asc,
          case when p_sort = 'priceDesc' then e.price end desc,
          e.id asc
      ) as exact_rn,
      count(*) over (partition by e.price) as tied
    from eligible e
  ),
  bucketed as (
    select
      e.*,
      case
        when p_diversity_mode = 'food_broad' then
          case
            when lower(btrim(e.category)) in ('makanan utama', 'makanan berat', 'makanan')
              or lower(btrim(e.category)) like 'makanan utama%'
              or lower(btrim(e.category)) like 'makanan berat%'
              then 'main'
            when lower(btrim(e.category)) in ('camilan', 'makanan ringan')
              then 'snack'
            when lower(btrim(e.category)) = 'makanan penutup'
              then 'dessert'
            else 'other'
          end
        when p_diversity_mode = 'catalog_broad' then
          case
            when lower(btrim(e.category)) in ('makanan utama', 'makanan berat', 'makanan')
              or lower(btrim(e.category)) like 'makanan utama%'
              or lower(btrim(e.category)) like 'makanan berat%'
              then 'main'
            when lower(btrim(e.category)) = 'minuman'
              or lower(btrim(e.category)) like 'minuman %'
              then 'drink'
            when lower(btrim(e.category)) in ('camilan', 'makanan ringan')
              then 'snack'
            when lower(btrim(e.category)) = 'makanan penutup'
              then 'dessert'
            else 'other'
          end
        else 'all'
      end as bucket
    from eligible e
  ),
  tiered as (
    select
      b.*,
      dense_rank() over (partition by b.bucket order by b.stall_id asc) as stall_idx,
      ntile(3) over (
        partition by b.bucket, b.stall_id
        order by
          case when p_sort = 'priceAsc' then b.price end asc,
          case when p_sort = 'priceDesc' then b.price end desc,
          b.id asc
      ) as price_tier
    from bucketed b
  ),
  stall_spread as (
    select
      t.*,
      row_number() over (
        partition by t.bucket, t.stall_id
        order by
          mod((t.price_tier - 1 + t.stall_idx), 3) asc,
          case when p_sort = 'priceAsc' then t.price end asc,
          case when p_sort = 'priceDesc' then t.price end desc,
          t.id asc
      ) as stall_rn
    from tiered t
  ),
  name_spread as (
    select
      s.*,
      row_number() over (
        partition by s.bucket, lower(btrim(s.name))
        order by s.stall_rn asc, s.stall_idx asc, s.id asc
      ) as name_occ
    from stall_spread s
  ),
  in_bucket as (
    select
      n.*,
      row_number() over (
        partition by n.bucket
        order by
          n.stall_rn asc,
          n.name_occ asc,
          n.stall_idx asc,
          case when p_sort = 'priceAsc' then n.price end asc,
          case when p_sort = 'priceDesc' then n.price end desc,
          n.id asc
      ) as bucket_rn
    from name_spread n
  ),
  final_ranked as (
    select
      ib.*,
      case
        when p_diversity_mode = 'none' then
          row_number() over (
            order by
              case when p_sort = 'priceAsc' then ib.price end asc,
              case when p_sort = 'priceDesc' then ib.price end desc,
              ib.id asc
          )
        else
          row_number() over (
            order by
              case
                when p_diversity_mode = 'food_broad' then
                  case ib.bucket
                    when 'main' then
                      case
                        when ib.bucket_rn <= 8 then ib.bucket_rn - 1
                        else 16 + (ib.bucket_rn - 9) * 2
                      end
                    when 'snack' then
                      case
                        when ib.bucket_rn <= 4 then 8 + (ib.bucket_rn - 1) * 2
                        else 16 + (ib.bucket_rn - 5) * 4 + 1
                      end
                    when 'dessert' then
                      case
                        when ib.bucket_rn <= 4 then 9 + (ib.bucket_rn - 1) * 2
                        else 16 + (ib.bucket_rn - 5) * 4 + 3
                      end
                    else 15 + (ib.bucket_rn - 1) * 6
                  end
                when p_diversity_mode = 'catalog_broad' then
                  case ib.bucket
                    when 'main' then (ib.bucket_rn - 1) * 3
                    when 'drink' then (ib.bucket_rn - 1) * 4 + 1
                    when 'snack' then (ib.bucket_rn - 1) * 5 + 2
                    when 'dessert' then (ib.bucket_rn - 1) * 6 + 4
                    else (ib.bucket_rn - 1) * 6 + 5
                  end
                else
                  ib.bucket_rn
              end asc,
              ib.bucket asc,
              ib.id asc
          )
      end as rn
    from in_bucket ib
  ),
  page as (
    select * from final_ranked where rn <= p_limit
  )
  select jsonb_build_object(
    'matching_count', (select count(*) from eligible),
    'tie_count', coalesce((select tied from exact_stats where exact_rn = 1), 0),
    'items', coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'id', id,
            'name', name,
            'description', description,
            'category', category,
            'price', price,
            'has_photo', photo_path is not null,
            'is_available', is_available,
            'is_orderable', orderable,
            'unavailable_reason', case
              when not owner_active then 'owner_inactive'
              when not stall_is_open then 'stall_closed'
              when not is_available then 'menu_unavailable'
              else null
            end,
            'stall', jsonb_build_object(
              'id', stall_id,
              'name', stall_name,
              'block', block,
              'wait_minutes', wait_minutes,
              'is_open', stall_is_open,
              'owner_is_active', owner_active
            )
          )
          order by rn
        )
        from page
      ),
      '[]'::jsonb
    )
  ) into v_result;

  return v_result;
end
$$;

revoke all on function public.kc_ai_select_catalog_v2(
  text, text, text, integer, integer, text[], text, integer, boolean, text, text
) from public, anon, authenticated;

grant execute on function public.kc_ai_select_catalog_v2(
  text, text, text, integer, integer, text[], text, integer, boolean, text, text
) to service_role;

commit;
