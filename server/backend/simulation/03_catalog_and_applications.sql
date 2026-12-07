-- STAGING ONLY. Run after 01_admin.sql and 02_create_demo_accounts.py.
-- Exactly 10 approved owners, 5 pending and 5 rejected applications.
-- 10 stalls, 40 categories, 400 listed menus. No fake photo paths.
begin;
do $$
declare
  v_admin uuid;
  v_user uuid;
  v_application uuid;
  v_stall uuid;
  v_category uuid;
  v_group text;
  v_name text;
  v_stall_name text;
  v_menu_name text;
  v_price integer;
  v_pool text[];
  v_i integer;
  v_c integer;
  v_m integer;
  v_count integer;
  v_stalls text[] := array['Dapur Nusantara','Selera Medan','Warung Berkah','Dapur Rempah','Kedai Rasa','Kantin Pelangi','Pojok Kuliner','Warung Sore','Dapur Sahabat','Kedai Kampus'];
  v_categories text[] := array['Makanan Utama','Camilan','Minuman','Makanan Penutup'];
  v_main text[] := array['Nasi Ayam Bakar','Nasi Ayam Geprek','Nasi Ayam Penyet','Nasi Goreng Kampung','Mie Goreng Jawa','Mie Ayam','Nasi Rendang','Soto Ayam','Nasi Ikan Sambal','Nasi Telur Balado','Nasi Ayam Kecap','Nasi Goreng Seafood','Bihun Goreng','Nasi Lele Goreng','Nasi Uduk','Nasi Soto Medan','Nasi Ayam Rica','Nasi Ikan Bakar','Kwetiau Goreng','Nasi Capcay'];
  v_snack text[] := array['Risoles Mayo','Pastel Sayur','Tahu Isi','Tempe Mendoan','Bakwan Jagung','Lumpia Ayam','Pisang Goreng','Ubi Goreng','Perkedel Kentang','Roti Bakar','Siomay','Batagor','Cireng','Cilok','Sosis Bakar','Kentang Goreng','Martabak Telur Mini','Tahu Walik','Pempek','Pangsit Goreng'];
  v_drink text[] := array['Es Teh Manis','Teh Hangat','Es Jeruk','Jus Alpukat','Jus Mangga','Jus Jambu','Es Kopi Susu','Kopi Hitam','Es Cokelat','Air Mineral','Es Lemon Tea','Es Susu Melon','Jus Buah Naga','Jus Semangka','Es Cincau','Es Kelapa','Teh Tarik','Es Markisa','Es Milo','Susu Jahe'];
  v_dessert text[] := array['Puding Cokelat','Puding Mangga','Puding Susu','Es Buah','Salad Buah','Bolu Pandan','Brownies','Kue Lapis','Klepon','Dadar Gulung','Bubur Kacang Hijau','Bubur Ketan Hitam','Es Pisang Ijo','Pancake Pisang','Kue Putu','Onde-onde','Kue Lumpur','Bolu Kukus','Donat Cokelat','Kue Sus'];
  v_reasons text[] := array['Informasi lokasi stan belum lengkap.','Rencana jam operasional belum jelas.','Deskripsi produk perlu dilengkapi.','Rencana kebersihan dan pelayanan belum memadai.','Informasi pengelolaan stan perlu diperbarui.'];
begin
  select id into strict v_admin from auth.users
  where lower(email) = 'donisimamora15@gmail.com' and email_confirmed_at is not null;
  perform public.kc_admin_require_active(v_admin);

  -- Check every account by its exact email, group and dataset marker.
  foreach v_group in array array['customer','pending','rejected','owner'] loop
    for v_i in 1..(case when v_group in ('customer','owner') then 10 else 5 end) loop
      select id into strict v_user from auth.users
      where lower(email) = 'kc.demo.' || v_group || lpad(v_i::text, 2, '0') || '@example.com'
        and raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
        and raw_app_meta_data ->> 'kc_demo_group' = v_group
        and raw_app_meta_data ->> 'kantin_role' = 'customer'
        and email_confirmed_at is not null and (banned_until is null or banned_until <= now());
      if exists (select 1 from public.owner_applications where customer_id = v_user)
         or exists (select 1 from public.catalog_stalls where owner_id = v_user)
         or exists (select 1 from public.orders where customer_id = v_user) then
        raise exception 'Demo account already has domain data: % %; do not rerun stage 03', v_group, v_i;
      end if;
    end loop;
  end loop;
  select count(*) into v_count from auth.users where raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205';
  if v_count <> 30 then raise exception 'Expected exactly 30 marked demo accounts, found %', v_count; end if;

  -- Review via existing RPC so role and immutable audit logs stay consistent.
  foreach v_group in array array['owner','pending','rejected'] loop
    for v_i in 1..(case when v_group = 'owner' then 10 else 5 end) loop
      select id into strict v_user from auth.users
      where lower(email) = 'kc.demo.' || v_group || lpad(v_i::text, 2, '0') || '@example.com';
      v_stall_name := case when v_group = 'owner' then v_stalls[v_i]
        when v_group = 'pending' then 'Rencana Kedai ' || v_i
        else 'Rencana Dapur ' || v_i end;
      insert into public.owner_applications (customer_id, planned_stall_name, planned_location, reason)
      values (v_user, v_stall_name, 'Blok ' || chr(65 + ((v_i-1) % 5)),
        'Menyediakan makanan dan minuman terjangkau untuk mahasiswa.')
      returning id into v_application;
      if v_group = 'owner' then
        perform public.kc_admin_review_application(v_admin, v_application, 'disetujui', null);
      elsif v_group = 'rejected' then
        perform public.kc_admin_review_application(v_admin, v_application, 'ditolak', v_reasons[v_i]);
      end if;
    end loop;
  end loop;

  for v_i in 1..10 loop
    select id into strict v_user from auth.users
      where lower(email) = 'kc.demo.owner' || lpad(v_i::text, 2, '0') || '@example.com'
        and raw_app_meta_data ->> 'kantin_role' = 'owner';
    insert into public.catalog_stalls (owner_id, name, campus, block, description, wait_minutes, is_listed, is_open)
    values (v_user, v_stalls[v_i], 'Kampus Demo', 'Blok ' || chr(65 + ((v_i-1) % 5)),
      'Stan makanan dan minuman untuk mahasiswa. Pilihan menu beragam dengan harga terjangkau.',
      8 + v_i, true, true)
    returning id into v_stall;

    insert into public.owner_stall_schedules (stall_id, day_of_week, is_open_day, open_time, close_time)
    select v_stall, day::smallint, day <= 6,
      case when day <= 6 then time '08:00' end,
      case when day <= 6 then time '17:00' end
    from generate_series(1,7) as day;

    for v_c in 1..4 loop
      insert into public.owner_menu_categories (stall_id, name, sort_order)
      values (v_stall, v_categories[v_c], v_c)
      returning id into v_category;
      v_pool := case v_c when 1 then v_main when 2 then v_snack when 3 then v_drink else v_dessert end;
      for v_m in 1..10 loop
        v_menu_name := v_pool[1 + ((v_m - 1 + 3 * (v_i - 1)) % cardinality(v_pool))];
        v_price := case v_c when 1 then 12000 when 2 then 4000 when 3 then 3000 else 5000 end
          + 1000 * ((v_i * 3 + v_m * 2) % (case when v_c = 1 then 13 else 8 end));
        insert into public.catalog_menu_items
          (stall_id, category_id, name, category, description, price, is_available, is_listed, is_archived)
        values (v_stall, v_category, v_menu_name, v_categories[v_c],
          v_menu_name || ' pilihan ' || v_stalls[v_i] || '.', v_price,
          not (v_m = 10 and v_i % 2 = 0), true, false);
      end loop;
    end loop;
  end loop;

  if (select count(*) from public.catalog_stalls s join auth.users u on u.id=s.owner_id
      where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205') <> 10 then
    raise exception 'Demo stall count mismatch';
  end if;
  if exists (select c.id from public.owner_menu_categories c
      join public.catalog_stalls s on s.id=c.stall_id join auth.users u on u.id=s.owner_id
      left join public.catalog_menu_items m on m.category_id=c.id
      where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
      group by c.id having count(m.id) < 10) then
    raise exception 'A demo category has fewer than ten menus';
  end if;
end $$;
commit;

select a.status, count(*) from public.owner_applications a
join auth.users u on u.id = a.customer_id
where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
group by a.status order by a.status;
