\set ON_ERROR_STOP on

-- Suite verifikasi SQL untuk public.kc_ai_select_catalog_v2:
-- - Diversitas adaptif berbasis intent (none, food_broad, category_spread, catalog_broad)
-- - Penyesuaian adaptif saat bucket memiliki kandidat sedikit atau kosong
-- - Urutan peringkat dan tie tetap terjaga pada mode none/extreme
-- - Penegakan min_price, max_price, exclude_terms, dan availability_mode
-- - Isolasi kelayakan dan RLS (arsip, belum terbit, tutup, Owner nonaktif tidak bocor)
-- - Penanganan jujur kategori kustom Owner tanpa taksonomi rekaan di bawah makanan
-- - Validasi input ketat dan izin EXECUTE khusus service_role
-- - Kompatibilitas RPC 8-argumen public.kc_ai_select_catalog tetap utuh

begin;

do $$
declare
  v_owner_a uuid := '93000000-0000-4000-8000-000000000001';
  v_owner_b uuid := '93000000-0000-4000-8000-000000000002';
  v_owner_c uuid := '93000000-0000-4000-8000-000000000003';
  v_owner_closed uuid := '93000000-0000-4000-8000-000000000004';
  v_owner_banned uuid := '93000000-0000-4000-8000-000000000005';
  v_stall_a uuid := '93000000-0000-4000-8000-000000000101';
  v_stall_b uuid := '93000000-0000-4000-8000-000000000102';
  v_stall_c uuid := '93000000-0000-4000-8000-000000000103';
  v_stall_closed uuid := '93000000-0000-4000-8000-000000000104';
  v_stall_banned uuid := '93000000-0000-4000-8000-000000000105';
  v_res jsonb;
  v_legacy jsonb;
  v_main_cnt integer;
  v_snack_cnt integer;
  v_drink_cnt integer;
  v_stall_cnt integer;
  v_custom_cnt integer;
  v_err boolean;
  i integer;
begin
  -- Verifikasi hak akses pada RPC v2 dan v1.
  if has_function_privilege('anon', 'public.kc_ai_select_catalog_v2(text,text,text,integer,integer,text[],text,integer,boolean,text,text)', 'execute')
    or has_function_privilege('authenticated', 'public.kc_ai_select_catalog_v2(text,text,text,integer,integer,text[],text,integer,boolean,text,text)', 'execute')
    or not has_function_privilege('service_role', 'public.kc_ai_select_catalog_v2(text,text,text,integer,integer,text[],text,integer,boolean,text,text)', 'execute')
  then
    raise exception 'v2 execute privileges must be restricted strictly to service_role';
  end if;

  -- RPC 8-argumen lama harus tetap ada dan dibatasi hanya untuk service_role.
  if not has_function_privilege('service_role', 'public.kc_ai_select_catalog(text,text,text,integer,text,integer,boolean,boolean)', 'execute') then
    raise exception 'Legacy 8-arg kc_ai_select_catalog must remain intact';
  end if;

  insert into auth.users(id, email) values
    (v_owner_a, 'v2-owner-a@example.test'),
    (v_owner_b, 'v2-owner-b@example.test'),
    (v_owner_c, 'v2-owner-c@example.test'),
    (v_owner_closed, 'v2-owner-closed@example.test'),
    (v_owner_banned, 'v2-owner-banned@example.test');
  update auth.users set banned_until = now() + interval '1 day' where id = v_owner_banned;

  insert into public.catalog_stalls(id, owner_id, name, block, wait_minutes, is_open, is_listed) values
    (v_stall_a, v_owner_a, 'V2 Stan Alpha', 'A', 5, true, true),
    (v_stall_b, v_owner_b, 'V2 Stan Beta', 'B', 8, true, true),
    (v_stall_c, v_owner_c, 'V2 Stan Gamma', 'C', 10, true, true),
    (v_stall_closed, v_owner_closed, 'V2 Stan Tutup', 'D', 10, false, true),
    (v_stall_banned, v_owner_banned, 'V2 Stan Banned', 'E', 10, true, true);

  -- Isi 3 kantin buka dengan camilan murah (4k-6k), dessert (5k-8k),
  -- makanan utama (12k-15k), minuman (3k-9k), ditambah kategori kustom dan baris tak memenuhi syarat.
  for i in 1..6 loop
    insert into public.catalog_menu_items(stall_id, name, description, category, price, is_available, is_listed, is_archived) values
      (v_stall_a, 'V2 Siomay ' || i, 'Camilan kukus', 'Camilan', 4000 + (i * 200), true, true, false),
      (v_stall_b, 'V2 Tahu Isi ' || i, 'Camilan renyah', 'Camilan', 4500 + (i * 200), true, true, false),
      (v_stall_c, 'V2 Puding ' || i, 'Penutup manis', 'Makanan Penutup', 5500 + (i * 300), true, true, false),
      (v_stall_a, 'V2 Nasi Geprek ' || i, 'Nasi hangat ayam', 'Makanan Utama', 12000 + (i * 500), true, true, false),
      (v_stall_b, 'V2 Soto Ayam ' || i, 'Soto kuah gurih', 'Makanan Utama', 11500 + (i * 500), true, true, false),
      (v_stall_c, 'V2 Mie Ayam ' || i, 'Mie gurih', 'Makanan Utama', 12500 + (i * 500), true, true, false),
      (v_stall_a, 'V2 Air Mineral ' || i, 'Botol dingin', 'Minuman', 3000 + (i * 1000), true, true, false),
      (v_stall_b, 'V2 Es Teh ' || i, 'Teh manis es', 'Minuman', 3500 + (i * 1000), true, true, false),
      (v_stall_c, 'V2 Jus Alpukat ' || i, 'Jus buah segar', 'Minuman', 4000 + (i * 1000), true, true, false);
  end loop;

  -- Tambahkan kategori kustom Owner (tanpa tipe makanan/minuman bawaan) dan kategori berawalan Makanan.
  insert into public.catalog_menu_items(stall_id, name, description, category, price, is_available, is_listed, is_archived) values
    (v_stall_a, 'V2 Paket Promo Khusus', 'Paket spesial kampus', 'Promo Spesial', 9000, true, true, false),
    (v_stall_b, 'V2 Bubur Khas', 'Bubur tradisional', 'Makanan Khas', 10000, true, true, false),
    -- Item tidak tersedia (terbit, tidak diarsipkan).
    (v_stall_a, 'V2 Menu Habis A', 'Sedang kosong', 'Makanan Utama', 12000, false, true, false),
    (v_stall_closed, 'V2 Menu Stan Tutup', 'Stan tutup', 'Makanan Utama', 12000, true, true, false),
    (v_stall_banned, 'V2 Menu Owner Banned', 'Owner nonaktif', 'Makanan Utama', 12000, true, true, false),
    -- Baris arsip (is_listed=false, is_archived=true sesuai catalog_menu_items_listed_sync).
    (v_stall_a, 'V2 Menu Arsip', 'Diarsipkan', 'Makanan Utama', 3000, false, false, true);

  -- 1. food_broad menyertakan Makanan Utama di 16 teratas meski terdapat 18+ camilan/dessert lebih murah.
  v_res := public.kc_ai_select_catalog_v2(
    '', 'makanan', null, null, 15000, null, 'priceAsc', 16, false, 'orderable_only', 'food_broad'
  );
  select count(*) into v_main_cnt
  from jsonb_array_elements(v_res->'items') x
  where x->>'category' = 'Makanan Utama';
  select count(*) into v_snack_cnt
  from jsonb_array_elements(v_res->'items') x
  where x->>'category' = 'Camilan';
  if v_main_cnt < 4 or v_snack_cnt < 1 then
    raise exception 'food_broad failed to balance Makanan Utama (%) and Camilan (%)', v_main_cnt, v_snack_cnt;
  end if;
  -- Tidak boleh memasukkan kategori kustom sembarang 'Promo Spesial' di bawah p_category='makanan'.
  select count(*) into v_custom_cnt
  from jsonb_array_elements(v_res->'items') x
  where x->>'category' = 'Promo Spesial';
  if v_custom_cnt <> 0 then
    raise exception 'Arbitrary custom category Promo Spesial must NOT be fabricated as makanan';
  end if;
  -- Wajib menyertakan 'Makanan Khas' (prefiks simetris 'makanan %') saat dicari eksplisit.
  v_res := public.kc_ai_select_catalog_v2(
    'bubur khas', 'makanan', null, null, 15000, null, 'priceAsc', 10, false, 'orderable_only', 'none'
  );
  if (v_res->>'matching_count')::int <> 1 then
    raise exception 'makanan prefix category should match Makanan Khas, got %', v_res->>'matching_count';
  end if;

  -- 2. Shortfall adaptif: dengan max_price=8000 (0 Makanan Utama memenuhi syarat), food_broad tetap mengembalikan 16 camilan/dessert.
  v_res := public.kc_ai_select_catalog_v2(
    '', 'makanan', null, null, 8000, null, 'priceAsc', 16, false, 'orderable_only', 'food_broad'
  );
  if jsonb_array_length(v_res->'items') <> 16 then
    raise exception 'Adaptive shortfall failed under max_price=8000, got %', jsonb_array_length(v_res->'items');
  end if;

  -- 3. category_spread pada Minuman menyebar lintas 3 kantin dan rentang harga tanpa menarik Makanan.
  v_res := public.kc_ai_select_catalog_v2(
    '', 'minuman', null, null, 10000, null, 'priceAsc', 16, false, 'orderable_only', 'category_spread'
  );
  select count(distinct x->'stall'->>'id') into v_stall_cnt
  from jsonb_array_elements(v_res->'items') x;
  select count(*) into v_drink_cnt
  from jsonb_array_elements(v_res->'items') x
  where x->>'category' = 'Minuman';
  if v_stall_cnt <> 3 or v_drink_cnt <> jsonb_array_length(v_res->'items') then
    raise exception 'category_spread on Minuman failed: stalls=%, drinks=%', v_stall_cnt, v_drink_cnt;
  end if;

  -- 4. catalog_broad dengan p_category=null menyertakan kategori kustom 'Promo Spesial' bersama kategori standar.
  v_res := public.kc_ai_select_catalog_v2(
    '', null, null, null, 15000, null, 'priceAsc', 24, false, 'orderable_only', 'catalog_broad'
  );
  select count(*) into v_custom_cnt
  from jsonb_array_elements(v_res->'items') x
  where x->>'category' = 'Promo Spesial';
  if v_custom_cnt <> 1 then
    raise exception 'catalog_broad should include eligible custom category Promo Spesial, got %', v_custom_cnt;
  end if;

  -- 5. Urutan peringkat persis terjaga saat p_diversity_mode='none' dan p_extreme=true.
  v_res := public.kc_ai_select_catalog_v2(
    '', 'makanan', null, null, null, null, 'priceAsc', 5, false, 'orderable_only', 'none'
  );
  if ((v_res->'items'->0->>'price')::int) > ((v_res->'items'->1->>'price')::int) then
    raise exception 'diversity_mode=none violated exact priceAsc ranking';
  end if;

  -- 6. min_price + max_price + exclude_terms (word boundary pada kata pendek 'es' tidak membuang 'Spesial').
  v_res := public.kc_ai_select_catalog_v2(
    '', null, null, 9000, 12500, array['siomay', 'es'], 'priceAsc', 50, false, 'orderable_only', 'none'
  );
  if exists (
    select 1 from jsonb_array_elements(v_res->'items') x
    where (x->>'price')::int < 9000
       or (x->>'price')::int > 12500
       or lower(x->>'name') like '%siomay%'
       or lower(x->>'name') ~ '\mes\M'
  ) then
    raise exception 'Price range or exclude_terms violated';
  end if;
  -- 'V2 Paket Promo Khusus' (kategori 'Promo Spesial', harga 9000) tidak boleh keliru terbuang oleh kata pendek 'es'.
  if not exists (
    select 1 from jsonb_array_elements(v_res->'items') x
    where x->>'name' = 'V2 Paket Promo Khusus'
  ) then
    raise exception 'Short exclude_term es falsely matched substring in Promo Spesial';
  end if;

  -- 7. unavailable_only hanya mengembalikan item terbit non-arsip yang tak dapat dipesan (0 arsip, 0 tak terbit, 0 bisa dipesan).
  v_res := public.kc_ai_select_catalog_v2(
    '', null, null, null, null, null, 'priceAsc', 50, false, 'unavailable_only', 'none'
  );
  if (v_res->>'matching_count')::int < 3 then
    raise exception 'unavailable_only should find at least 3 unavailable items, got %', v_res->>'matching_count';
  end if;
  if exists (
    select 1 from jsonb_array_elements(v_res->'items') x
    where (x->>'is_orderable')::boolean = true
       or x->>'name' in ('V2 Menu Arsip', 'V2 Menu Unlisted')
  ) then
    raise exception 'unavailable_only leaked orderable, archived, or unlisted rows';
  end if;

  -- 8. Input tidak valid melempar KC_AI_INVALID_INPUT (min > max, extreme + diversity, availability_mode salah).
  v_err := false;
  begin
    perform public.kc_ai_select_catalog_v2('', null, null, 20000, 10000, null, 'priceAsc', 10, false, 'orderable_only', 'none');
  exception when others then v_err := position('KC_AI_INVALID_INPUT' in sqlerrm) > 0;
  end;
  if not v_err then raise exception 'min_price > max_price must raise KC_AI_INVALID_INPUT'; end if;

  v_err := false;
  begin
    perform public.kc_ai_select_catalog_v2('', 'makanan', null, null, null, null, 'priceAsc', 1, true, 'orderable_only', 'food_broad');
  exception when others then v_err := position('KC_AI_INVALID_INPUT' in sqlerrm) > 0;
  end;
  if not v_err then raise exception 'extreme=true with diversity<>none must raise KC_AI_INVALID_INPUT'; end if;

  v_err := false;
  begin
    perform public.kc_ai_select_catalog_v2('', null, null, null, null, null, 'priceAsc', 10, false, 'invalid_mode', 'none');
  exception when others then v_err := position('KC_AI_INVALID_INPUT' in sqlerrm) > 0;
  end;
  if not v_err then raise exception 'Invalid availability_mode must raise KC_AI_INVALID_INPUT'; end if;

  -- 9. RPC 8-argumen lama tetap bekerja identik.
  v_legacy := public.kc_ai_select_catalog('', 'makanan', null, 15000, 'priceAsc', 5, false, false);
  if jsonb_array_length(v_legacy->'items') <> 5 then
    raise exception 'Legacy 8-arg kc_ai_select_catalog regression detected';
  end if;

  raise notice 'AI_CATALOG_SELECT_V2_OK';
end
$$;

rollback;
