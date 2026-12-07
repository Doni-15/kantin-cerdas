-- Read-only verification after each stage. Expected counts refer to the demo cohort.
select email, raw_app_meta_data ->> 'kantin_role' as role,
  raw_app_meta_data ->> 'kc_demo_group' as demo_group,
  email_confirmed_at is not null as verified
from auth.users
where raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
   or lower(email)='donisimamora15@gmail.com'
order by demo_group nulls first,email;

select raw_app_meta_data ->> 'kantin_role' as role, count(*) as account_count
from auth.users
where raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
   or lower(email)='donisimamora15@gmail.com'
group by 1 order by 1;

select a.status,count(*) as application_count
from public.owner_applications a join auth.users u on u.id=a.customer_id
where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
group by a.status order by a.status;

select s.name as stall, c.name as category, count(m.id) as menu_count,
  count(m.id) filter(where m.is_available) as available_count
from public.catalog_stalls s join auth.users u on u.id=s.owner_id
join public.owner_menu_categories c on c.stall_id=s.id
left join public.catalog_menu_items m on m.category_id=c.id and m.stall_id=s.id
where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
group by s.id,s.name,c.id,c.name order by s.name,c.name;

select u.email, count(o.id) as total,
  count(o.id) filter(where o.status='selesai') as selesai,
  count(o.id) filter(where o.status='dibatalkan') as dibatalkan,
  count(o.id) filter(where o.status='ditolak') as ditolak,
  count(o.id) filter(where o.status='gagal_dipenuhi') as gagal_dipenuhi,
  count(o.id) filter(where o.status='tidak_diambil') as tidak_diambil,
  count(o.id) filter(where o.status='gagal_diambil') as gagal_diambil,
  count(o.id) filter(where o.status='menunggu_konfirmasi') as menunggu_konfirmasi,
  count(o.id) filter(where o.status='diproses') as diproses,
  count(o.id) filter(where o.status='siap_diambil') as siap_diambil
from auth.users u left join public.orders o on o.customer_id=u.id
where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
  and u.raw_app_meta_data ->> 'kc_demo_group' in ('customer','pending','rejected')
group by u.id,u.email order by u.email;

select s.name, count(o.id) as orders,
  count(o.id) filter(where o.status in ('menunggu_konfirmasi','diproses','siap_diambil')) as active,
  count(o.id) filter(where o.status not in ('menunggu_konfirmasi','diproses','siap_diambil')) as history
from public.catalog_stalls s join auth.users u on u.id=s.owner_id
left join public.orders o on o.stall_id=s.id
where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
group by s.id,s.name order by s.name;

-- Both queries must return zero rows.
select o.order_number,o.total_amount,sum(i.line_total) as item_total
from public.orders o join auth.users u on u.id=o.customer_id
left join public.order_items i on i.order_id=o.id
where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
group by o.id,o.order_number,o.total_amount
having count(i.id)=0 or sum(i.line_total) is distinct from o.total_amount::bigint;

select o.order_number,o.status,last_event.to_status
from public.orders o join auth.users u on u.id=o.customer_id
left join lateral (select e.to_status from public.order_status_events e
  where e.order_id=o.id order by e.created_at desc,e.id desc limit 1) last_event on true
where u.raw_app_meta_data ->> 'kc_demo_dataset' = 'kc-demo-v2-20261205'
  and last_event.to_status is distinct from o.status;
