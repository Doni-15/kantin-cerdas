-- Additive internal read-only structured catalog lookup. Existing RPCs unchanged.
begin;
create function public.kc_ai_select_catalog(
  p_query text, p_category text, p_stall_name text, p_max_price integer,
  p_sort text, p_limit integer, p_extreme boolean, p_include_unavailable boolean
) returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_stall_count integer;
  v_category_count integer;
  v_category_labels text[];
  v_result jsonb;
begin
  if p_sort is null or p_sort not in ('priceAsc','priceDesc')
    or p_limit is null or p_limit not between 1 and 50
    or (p_max_price is not null and p_max_price < 0)
    or char_length(coalesce(p_query,'')) > 500
    or char_length(coalesce(p_stall_name,'')) > 120
    or (p_category is not null and p_category not in ('makanan','makanan utama','makanan berat','makanan ringan','makanan penutup','camilan','minuman')) then
    raise exception 'KC_AI_INVALID_INPUT' using errcode='P0001';
  end if;
  if p_stall_name is not null then
    select count(*) into v_stall_count from public.catalog_stalls s
      where s.is_listed and lower(btrim(s.name))=lower(btrim(p_stall_name));
    if v_stall_count <> 1 then
      return jsonb_build_object('items','[]'::jsonb,'matching_count',0,'tie_count',0,
        'clarification','Nama kantin belum dapat dipastikan. Sebutkan nama kantin yang tepat.');
    end if;
  end if;
  -- Recognized catalog labels only; no new taxonomy or database business rule.
  -- Generic food scope is explicitly disclosed by the chat service.
  v_category_labels := case when p_category='makanan' then
    array['makanan','makanan utama','makanan berat','makanan ringan','camilan','makanan penutup']
    else array[p_category] end;
  if p_category is not null then
    select count(*) into v_category_count
    from public.catalog_menu_items m join public.catalog_stalls s on s.id=m.stall_id
    where s.is_listed and not m.is_archived and
      (p_stall_name is null or lower(btrim(s.name))=lower(btrim(p_stall_name))) and
      (lower(btrim(m.category))=any(v_category_labels) or
        (p_category='minuman' and lower(btrim(m.category)) like 'minuman %'));
    if v_category_count=0 then
      return jsonb_build_object('items','[]'::jsonb,'matching_count',0,'tie_count',0,
        'clarification','Kategori katalog belum dapat dipastikan. Sebutkan kategori atau nama menu yang tepat.');
    end if;
  end if;
  with eligible as (
    select m.*,s.name as stall_name,s.block,s.wait_minutes,s.is_open as stall_is_open,
      (u.banned_until is null or u.banned_until<=now()) as owner_active,
      (m.is_available and s.is_open and (u.banned_until is null or u.banned_until<=now())) as orderable
    from public.catalog_menu_items m
    join public.catalog_stalls s on s.id=m.stall_id
    join auth.users u on u.id=s.owner_id
    where s.is_listed and m.is_listed and not m.is_archived
      and (coalesce(p_include_unavailable,false) or
        (m.is_available and s.is_open and (u.banned_until is null or u.banned_until<=now())))
      and (p_max_price is null or m.price<=p_max_price)
      and (p_stall_name is null or lower(btrim(s.name))=lower(btrim(p_stall_name)))
      and (p_category is null or lower(btrim(m.category))=any(v_category_labels) or
        (p_category='minuman' and lower(btrim(m.category)) like 'minuman %'))
      and not exists (
        select 1 from unnest(regexp_split_to_array(lower(btrim(coalesce(p_query,''))), '\s+')) as t(tok)
        where char_length(tok)>=2 and strpos(lower(m.name||' '||m.category||' '||m.description||' '||s.name),tok)=0)
  ), ranked as (
    select e.*,row_number() over(order by
      case when p_sort='priceAsc' then price end asc,
      case when p_sort='priceDesc' then price end desc,id asc) as rn,
      count(*) over(partition by price) as tied
    from eligible e
  ), page as (select * from ranked where rn<=p_limit)
  select jsonb_build_object(
    'matching_count',(select count(*) from eligible),
    'tie_count',coalesce((select tied from ranked where rn=1),0),
    'items',coalesce((select jsonb_agg(jsonb_build_object(
      'id',id,'name',name,'description',description,'category',category,'price',price,
      'has_photo',photo_path is not null,'is_available',is_available,'is_orderable',orderable,
      'unavailable_reason',case when not owner_active then 'owner_inactive' when not stall_is_open then 'stall_closed'
        when not is_available then 'menu_unavailable' else null end,
      'stall',jsonb_build_object('id',stall_id,'name',stall_name,'block',block,'wait_minutes',wait_minutes,
        'is_open',stall_is_open,'owner_is_active',owner_active)) order by rn) from page),'[]'::jsonb)
  ) into v_result;
  return v_result;
end $$;
revoke all on function public.kc_ai_select_catalog(text,text,text,integer,text,integer,boolean,boolean)
 from public,anon,authenticated;
grant execute on function public.kc_ai_select_catalog(text,text,text,integer,text,integer,boolean,boolean)
 to service_role;
commit;
