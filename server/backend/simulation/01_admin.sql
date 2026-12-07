-- STAGING ONLY. Promote only the explicitly designated existing account.
-- No password, email, Supabase role, or provider metadata is replaced.
begin;
do $$
declare
  v_user auth.users%rowtype;
begin
  select * into strict v_user
  from auth.users
  where lower(email) = 'donisimamora15@gmail.com'
  for update;

  if v_user.email_confirmed_at is null then
    raise exception 'The designated admin email is not verified';
  end if;
  if v_user.banned_until > now() then
    raise exception 'The designated admin account is inactive';
  end if;
  if public.kc_admin_user_role(v_user.raw_app_meta_data) = 'owner'
     or exists (select 1 from public.catalog_stalls where owner_id = v_user.id) then
    raise exception 'The designated account already owns a stall';
  end if;
  if exists (select 1 from public.orders where customer_id = v_user.id
       and status in ('menunggu_konfirmasi', 'diproses', 'siap_diambil')) then
    raise exception 'The designated account has active customer orders';
  end if;
  if exists (select 1 from public.owner_applications where customer_id = v_user.id
       and status = 'menunggu_review') then
    raise exception 'The designated account has a pending owner application';
  end if;

  update auth.users
  set raw_app_meta_data = jsonb_set(coalesce(raw_app_meta_data, '{}'::jsonb),
      '{kantin_role}', '"admin"'::jsonb, true), updated_at = now()
  where id = v_user.id
    and raw_app_meta_data ->> 'kantin_role' is distinct from 'admin';
end $$;
commit;

select email, raw_app_meta_data ->> 'kantin_role' as kantin_role,
       email_confirmed_at is not null as email_verified
from auth.users
where lower(email) = 'donisimamora15@gmail.com';

-- Report any other existing admins without changing them.
select count(*) as total_existing_admins
from auth.users where raw_app_meta_data ->> 'kantin_role' = 'admin';
