begin;
create extension if not exists pgtap;
select plan(3);
select ok(has_function_privilege('service_role','public.kc_ai_select_catalog(text,text,text,integer,text,integer,boolean,boolean)','EXECUTE'),'service role allowed');
select ok(not has_function_privilege('anon','public.kc_ai_select_catalog(text,text,text,integer,text,integer,boolean,boolean)','EXECUTE'),'anon denied');
select ok(not has_function_privilege('authenticated','public.kc_ai_select_catalog(text,text,text,integer,text,integer,boolean,boolean)','EXECUTE'),'authenticated denied');
select * from finish();
rollback;
