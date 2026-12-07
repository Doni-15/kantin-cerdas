begin;
-- Harus dijalankan di dalam transaksi eksplisit pada database disposable bersih.
-- Seluruh ID dan data bersifat sintetis; jangan pernah dijalankan pada instance bersama atau produksi.
insert into auth.users(id,email,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,banned_until)
select ('20000000-0000-0000-0000-' || lpad(i::text,12,'0'))::uuid,
       'w0-owner-' || i || '@example.test',now(),'{"kantin_role":"owner"}'::jsonb,
       '{"display_name":"Fixture Owner"}'::jsonb,
       case when i=3 then now()+interval '1 day' else null end
from generate_series(1,4) i;

insert into public.catalog_stalls(id,owner_id,name,block,is_listed,is_open)
select ('30000000-0000-0000-0000-' || lpad(i::text,12,'0'))::uuid,
       ('20000000-0000-0000-0000-' || lpad(i::text,12,'0'))::uuid,
       'Kantin Fixture '||i,'A',i<>4,i<>2
from generate_series(1,4) i;

insert into public.catalog_menu_items(id,stall_id,name,category,description,price,is_available,is_listed,is_archived)
select ('10000000-0000-0000-0000-' || lpad(i::text,12,'0'))::uuid,
       ('30000000-0000-0000-0000-' || lpad((case i when 394 then 4 when 399 then 2 when 400 then 3 else 1 end)::text,12,'0'))::uuid,
       case when i between 49 and 51 then 'Boundary '||i
         when i>=397 or i=394 then 'Exceptionfixture '||i else 'Fixture '||i end,
       case when i in (1,395) then 'Camilan'
         when i in (2,396) then 'Makanan Penutup'
         when i=393 then 'Minuman'
         when i=392 then 'Kategori Belum Dikenal'
         when i=390 then 'Makanan Utama'
         else 'Makanan Berat' end,'Synthetic item',
       case when i in (1,2) then 5000 when i=49 then 19999 when i=50 then 20000
         when i=51 then 20001 when i in (395,396) then 90000
         when i>=397 or i=394 then 99000 else 10000+i end,
       i<>397,i<>398,i=398
from generate_series(1,400) i;

-- Oracle: query SQL independen untuk himpunan menu memenuhi syarat (bukan salinan skor pencarian).
do $$
declare n integer; eligible integer; hi integer; lo integer; hi_ties integer; lo_ties integer;
begin
 select count(*) into n from public.catalog_menu_items
  where id::text like '10000000-0000-0000-0000-%';
 select count(*),max(m.price),min(m.price),
        count(*) filter(where m.price=90000),count(*) filter(where m.price=5000)
 into eligible,hi,lo,hi_ties,lo_ties
 from public.catalog_menu_items m join public.catalog_stalls s on s.id=m.stall_id
 join auth.users u on u.id=s.owner_id
 where m.id::text like '10000000-0000-0000-0000-%'
   and m.is_listed and not m.is_archived and m.is_available and s.is_listed and s.is_open
   and (u.banned_until is null or u.banned_until<=now());
 if n<>400 or eligible<>395 or hi<>90000 or lo<>5000 or hi_ties<>2 or lo_ties<>2 then
   raise exception 'W0_FIXTURE_INVALID';
 end if;
 raise notice 'W0-METRIC SQL total=% eligible=% max=% min=% max_ties=% min_ties=%',n,eligible,hi,lo,hi_ties,lo_ties;
end $$;
do $$
begin
 if has_function_privilege('anon','public.kc_ai_select_catalog(text,text,text,integer,text,integer,boolean,boolean)','execute')
   or has_function_privilege('authenticated','public.kc_ai_select_catalog(text,text,text,integer,text,integer,boolean,boolean)','execute') then
   raise exception 'Structured catalog privilege regression';
 end if;
end $$;
set local role service_role;
do $$
declare r jsonb;
begin
 r:=public.kc_ai_select_catalog('','makanan',null,null,'priceDesc',1,true,false);
 if (r->'items'->0->>'price')::int is distinct from 90000 or
   (r->>'tie_count')::int<>2 or (r->>'matching_count')::int<>393 then
   raise exception 'Global max/tie/eligibility regression'; end if;
 if r->'items'->0->>'category' is distinct from 'Camilan' then
   raise exception 'Camilan winner excluded or unstable tie ordering'; end if;
 r:=public.kc_ai_select_catalog('','makanan',null,null,'priceDesc',2,true,false);
 if r->'items'->1->>'category' is distinct from 'Makanan Penutup' then
   raise exception 'Food category tie excluded'; end if;
 r:=public.kc_ai_select_catalog('','camilan',null,null,'priceDesc',1,true,false);
 if (r->'items'->0->>'price')::int is distinct from 90000 then
   raise exception 'Explicit Camilan ranking regression'; end if;
 r:=public.kc_ai_select_catalog('','makanan utama',null,null,'priceDesc',1,true,false);
 if (r->'items'->0->>'price')::int is distinct from 10390 then
   raise exception 'Explicit main meal ranking regression'; end if;
 r:=public.kc_ai_select_catalog('','makanan',null,null,'priceAsc',1,true,false);
 if (r->'items'->0->>'price')::int is distinct from 5000 or (r->>'tie_count')::int<>2 then raise exception 'Global min regression'; end if;
 r:=public.kc_ai_select_catalog('boundary',null,null,19999,'priceAsc',24,false,false);
 if jsonb_array_length(r->'items')<>1 or (r->'items'->0->>'price')::int<>19999 then raise exception 'Strict price regression'; end if;
 r:=public.kc_ai_select_catalog('boundary',null,null,20000,'priceAsc',24,false,false);
 if jsonb_array_length(r->'items')<>2 then raise exception 'Inclusive price regression'; end if;
 r:=public.kc_ai_select_catalog('', 'minuman',null,null,'priceAsc',24,false,false);
 if (r->'items'->0->>'category') is distinct from 'Minuman'
    or (r->>'matching_count')::int<>1 then
   raise exception 'Drink scope regression'; end if;
 r:=public.kc_ai_select_catalog('', 'makanan ringan',null,null,'priceAsc',24,false,false);
 if r->>'clarification' is null then raise exception 'Unknown category not clarified'; end if;
 -- Pemeriksaan anggaran eksplisit tetap mengecualikan kantin tutup, arsip, dan akun nonaktif.
 r:=public.kc_ai_select_catalog('','makanan',null,100000,'priceDesc',50,false,false);
 if (r->'items'->0->>'price')::int is distinct from 90000 then
   raise exception 'Ineligible expensive menu leaked'; end if;
 r:=public.kc_ai_select_catalog('','makanan',null,null,'priceDesc',5,false,true);
 if exists(select 1 from jsonb_array_elements(r->'items') x
     where x->>'id' in ('10000000-0000-0000-0000-000000000398','10000000-0000-0000-0000-000000000394'))
   then raise exception 'Archived/unlisted leaked in include unavailable'; end if;
 r:=public.kc_ai_select_catalog('',null,'unknown stall',null,'priceAsc',24,false,false);
 if r->>'clarification' is null then raise exception 'Unknown stall not clarified'; end if;
end $$;
rollback;

\echo W0-RSQL01 FINAL_REGRESSION_PASSED
