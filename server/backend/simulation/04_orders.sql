-- STAGING ONLY. Run once after stage 03. Creates 630 synthetic order snapshots.
-- No push notification outbox entries are created. Existing realtime triggers run normally.
-- The order sequence is shared with normal checkout and is not reset.
begin;
do $$
declare
  v_statuses text[] := array['selesai','dibatalkan','ditolak','gagal_dipenuhi','tidak_diambil','gagal_diambil','menunggu_konfirmasi','diproses','siap_diambil'];
  v_status text;
  v_reason text;
  v_c auth.users%rowtype;
  v_stall public.catalog_stalls%rowtype;
  v_menu1 public.catalog_menu_items%rowtype;
  v_menu2 public.catalog_menu_items%rowtype;
  v_id uuid;
  v_i integer;
  v_s integer;
  v_n integer;
  v_o integer;
  v_offset integer;
  v_q1 integer;
  v_q2 integer;
  v_total integer;
  v_seq bigint;
  v_number text;
  v_now timestamptz := clock_timestamp();
  v_floor timestamptz;
  v_created timestamptz;
  v_accepted timestamptz;
  v_ready timestamptz;
  v_terminal timestamptz;
  v_updated timestamptz;
  v_previous text;
  v_actor uuid;
  v_actor_role text;
  v_count integer;
begin
  if (select count(*) from public.catalog_stalls s join auth.users u on u.id=s.owner_id
      where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
        and u.raw_app_meta_data ->> 'kc_demo_group' = 'owner'
        and u.raw_app_meta_data ->> 'kantin_role' = 'owner'
        and s.is_listed and s.is_open) <> 10 then
    raise exception 'Expected ten open and published demo stalls';
  end if;
  if exists (select 1 from public.orders o join auth.users u on u.id=o.customer_id
    where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205') then
    raise exception 'Demo orders already exist; stage 04 must not be rerun';
  end if;

  for v_i in 1..10 loop
    select * into strict v_c from auth.users
    where lower(email) = 'kc.demo.customer' || lpad(v_i::text,2,'0') || '@example.com'
      and raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
      and raw_app_meta_data ->> 'kc_demo_group' = 'customer'
      and raw_app_meta_data ->> 'kantin_role' = 'customer'
      and email_confirmed_at is not null and (banned_until is null or banned_until <= now());
    for v_s in 1..cardinality(v_statuses) loop
      v_status := v_statuses[v_s];
      for v_n in 1..(case when v_s <= 6 then 10 else 1 end) loop
        -- A balanced distribution: all ten owners receive 63 orders each.
        v_o := 1 + ((v_i + v_s + v_n - 3) % 10);
        select s.* into strict v_stall from public.catalog_stalls s
          join auth.users u on u.id=s.owner_id
          where lower(u.email) = 'kc.demo.owner' || lpad(v_o::text,2,'0') || '@example.com'
            and u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
            and u.raw_app_meta_data ->> 'kantin_role' = 'owner';
        select count(*) into v_count from public.catalog_menu_items
          where stall_id=v_stall.id and is_available and is_listed and not is_archived;
        if v_count < 2 then raise exception 'Demo stall lacks available menus: %', v_stall.name; end if;
        v_offset := (v_i + 7*v_n + 3*v_s) % (v_count - 1);
        select * into strict v_menu1 from public.catalog_menu_items
          where stall_id=v_stall.id and is_available and is_listed and not is_archived
          order by name,id limit 1 offset v_offset;
        select * into strict v_menu2 from public.catalog_menu_items
          where stall_id=v_stall.id and is_available and is_listed and not is_archived
          order by name,id limit 1 offset (v_offset+1);
        v_q1 := 1 + ((v_i + v_n) % 3);
        v_q2 := 1 + ((v_s + v_n) % 2);
        v_total := v_menu1.price * v_q1 + v_menu2.price * v_q2;

        -- Compress the simulated history into the elapsed provisioning time.
        -- No orders predate account or stall creation, and no timestamps are in the future.
        v_floor := greatest(v_c.created_at, v_stall.created_at);
        if v_floor >= v_now then raise exception 'Run stage 04 after account and catalog provisioning'; end if;
        v_created := v_floor + (v_now-v_floor) * (case when v_s <= 6
          then (((v_n-1)*6 + v_s)::double precision / 70.0) else 0.90 end);
        v_accepted := case when v_status in ('diproses','siap_diambil','selesai','gagal_dipenuhi','tidak_diambil','gagal_diambil')
          then v_created + (v_now-v_created)*0.20 end;
        v_ready := case when v_status in ('siap_diambil','selesai','tidak_diambil','gagal_diambil')
          then v_created + (v_now-v_created)*0.45 end;
        v_terminal := case when v_s <= 6 then v_created + (v_now-v_created)*0.75 end;
        v_updated := coalesce(v_terminal,v_ready,v_accepted,v_created);
        v_reason := case v_status
          when 'ditolak' then 'Bahan menu yang dipesan tidak tersedia.'
          when 'gagal_dipenuhi' then 'Peralatan memasak mengalami gangguan.'
          when 'gagal_diambil' then 'Pesanan rusak sebelum serah terima.'
          else null end;

        -- Use the same five-digit, leading-zero convention as checkout.
        -- Abort near the original sequence boundary instead of allowing lpad truncation.
        loop
          v_seq := nextval('public.kc_order_number_seq');
          if v_seq > 9999 then raise exception 'Existing checkout sequence exceeds the five-digit demo range'; end if;
          v_number := '0' || lpad(v_seq::text,4,'0');
          exit when not exists (select 1 from public.orders where order_number=v_number);
        end loop;
        insert into public.orders (order_number, stall_id, customer_id, customer_name,
          status, payment_status, general_note, total_amount, prep_estimate_minutes,
          status_reason, created_at, accepted_at, ready_at, terminal_at, updated_at)
        values (v_number, v_stall.id, v_c.id,
          coalesce(v_c.raw_user_meta_data ->> 'display_name', split_part(v_c.email,'@',1)),
          v_status, case when v_status='selesai' then 'lunas' else 'belum_lunas' end,
          case when v_n % 3=0 then 'Tolong dikemas untuk dibawa pulang.' else '' end,
          v_total, case when v_accepted is not null then v_stall.wait_minutes end,
          v_reason, v_created, v_accepted, v_ready, v_terminal, v_updated)
        returning id into v_id;
        insert into public.order_items (order_id, menu_item_id, menu_name, unit_price, quantity, line_total, item_note)
        values (v_id, v_menu1.id, v_menu1.name, v_menu1.price, v_q1, v_menu1.price*v_q1, ''),
               (v_id, v_menu2.id, v_menu2.name, v_menu2.price, v_q2, v_menu2.price*v_q2, '');

        -- Record valid transitions, including the initial customer event.
        insert into public.order_status_events (order_id, from_status, to_status, actor_id, actor_role, created_at)
          values (v_id, null, 'menunggu_konfirmasi', v_c.id, 'customer', v_created);
        v_previous := 'menunggu_konfirmasi';
        if v_accepted is not null then
          insert into public.order_status_events (order_id, from_status, to_status, actor_id, actor_role, created_at)
            values (v_id, v_previous, 'diproses', v_stall.owner_id, 'owner', v_accepted);
          v_previous := 'diproses';
        end if;
        if v_ready is not null then
          insert into public.order_status_events (order_id, from_status, to_status, actor_id, actor_role, created_at)
            values (v_id, v_previous, 'siap_diambil', v_stall.owner_id, 'owner', v_ready);
          v_previous := 'siap_diambil';
        end if;
        if v_terminal is not null then
          v_actor := case when v_status='dibatalkan' then v_c.id else v_stall.owner_id end;
          v_actor_role := case when v_status='dibatalkan' then 'customer' else 'owner' end;
          insert into public.order_status_events (order_id, from_status, to_status, actor_id, actor_role, reason, created_at)
            values (v_id, v_previous, v_status, v_actor, v_actor_role, v_reason, v_terminal);
        end if;
      end loop;
    end loop;
  end loop;

  -- Fail the entire order batch if any customer/status count is incorrect.
  if exists (
    select u.id, st.status
    from auth.users u cross join unnest(v_statuses) as st(status)
    left join public.orders o on o.customer_id=u.id and o.status=st.status
    where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
      and u.raw_app_meta_data ->> 'kc_demo_group' = 'customer'
    group by u.id, st.status
    having count(o.id) <> case when st.status in ('menunggu_konfirmasi','diproses','siap_diambil') then 1 else 10 end
  ) then raise exception 'Order count by customer and status is incorrect'; end if;
  if (select count(*) from public.orders o join auth.users u on u.id=o.customer_id
    where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205') <> 630 then
    raise exception 'Expected exactly 630 demo orders';
  end if;
  if exists (select o.id from public.orders o join auth.users u on u.id=o.customer_id
    left join public.order_items i on i.order_id=o.id
    where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
    group by o.id,o.total_amount having count(i.id) <> 2 or sum(i.line_total) <> o.total_amount) then
    raise exception 'Order item snapshot count or total mismatch';
  end if;
end $$;
commit;

select o.status, count(*) as total
from public.orders o join auth.users u on u.id=o.customer_id
where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
group by o.status order by o.status;
