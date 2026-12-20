-- "Quem faz": quem entra no rodízio da tarefa. Nulo = todos que veem.
alter table public.casa_tasks add column doers uuid[] check (cardinality(doers)>0);
alter table public.casa_pair_tasks add column doers uuid[] check (cardinality(doers)>0);

create function casa_private.task_doers(p jsonb) returns uuid[] language sql immutable set search_path to '' as $$
 select nullif(array(select distinct x::uuid from jsonb_array_elements_text(case when jsonb_typeof(p)='array' then p end) x order by 1),'{}'::uuid[]) $$;

create function casa_private.check_doers() returns trigger language plpgsql security definer set search_path to '' as $$
declare ok boolean;
begin
 if new.doers is null then return new; end if;
 if tg_table_name='casa_tasks' then
  select not exists(select 1 from unnest(new.doers) x where not exists(select 1 from public.casa_members m where m.id=x and m.household_id=new.household_id)) into ok;
 else
  select new.doers<@g.members into ok from public.casa_pair_controls g where g.id=new.control_id;
 end if;
 if not coalesce(ok,false) then raise exception 'Quem faz precisa estar entre quem vê a tarefa.'; end if;
 return new;
end $$;
create trigger check_doers before insert or update of doers on public.casa_tasks for each row execute function casa_private.check_doers();
create trigger check_doers before insert or update of doers on public.casa_pair_tasks for each row execute function casa_private.check_doers();

-- Quem sai da casa sai de "Quem faz"; se era a única pessoa, volta a ser de todos.
create function casa_private.member_left() returns trigger language plpgsql security definer set search_path to '' as $$
begin
 update public.casa_tasks set doers=nullif(array_remove(doers,new.id),'{}'::uuid[]) where new.id=any(doers);
 update public.casa_pair_tasks set doers=nullif(array_remove(doers,new.id),'{}'::uuid[]) where new.id=any(doers);
 return new;
end $$;
create trigger member_left after update of is_active on public.casa_members for each row when (old.is_active and not new.is_active) execute function casa_private.member_left();
revoke all on function casa_private.task_doers(jsonb), casa_private.check_doers(), casa_private.member_left() from public, anon, authenticated;

create function pg_temp.patch(f text, pat text, rep text, n integer, flags text default 'g') returns void language plpgsql as $$
declare s text:=pg_get_functiondef(f::regprocedure); c integer;
begin select count(*) into c from regexp_matches(s,pat,'g'); if c<>n then raise exception 'esperava % trechos em %, achei %',n,f,c; end if; execute regexp_replace(s,pat,rep,flags); end $$;
select pg_temp.patch('casa_private.assignments(uuid,date)','and m\.is_active and not exists','and m.is_active and (rec.doers is null or m.id=any(rec.doers)) and not exists',2);
select pg_temp.patch('casa_private.pair_assignments(uuid,date)','and m\.is_active and not exists','and m.is_active and (rec.doers is null or m.id=any(rec.doers)) and not exists',2);
select pg_temp.patch(f,'after_task_id,after_days\)','after_task_id,after_days,doers)',1) from unnest(array['public.casa_save_task(jsonb)','public.casa_pair_save_task(uuid,jsonb)']) f;
select pg_temp.patch(f,'coalesce\(\(p_task->>''after_days''\)::integer,1\)\);','coalesce((p_task->>''after_days'')::integer,1),casa_private.task_doers(p_task->''doers''));',1) from unnest(array['public.casa_save_task(jsonb)','public.casa_pair_save_task(uuid,jsonb)']) f;
select pg_temp.patch(f,'after_days=coalesce\(\(p_task->>''after_days''\)::integer,1\),','after_days=coalesce((p_task->>''after_days'')::integer,1),doers=case when p_task ? ''doers'' then casa_private.task_doers(p_task->''doers'') else doers end,',1) from unnest(array['public.casa_save_task(jsonb)','public.casa_pair_save_task(uuid,jsonb)']) f;
-- Ao mudar quem vê, as vinculadas mantêm só quem continua vendo.
select pg_temp.patch('public.casa_save_task_for(jsonb,uuid[])','for r in select \* from jsonb_array_elements\(rows\) x where x->>''recurrence''=''after'' loop',
$r$for r in select * from jsonb_array_elements(rows) loop
    if target is null then update public.casa_tasks set doers=casa_private.task_doers(r->'doers') where id=(map->>(r->>'id'))::uuid;
    else update public.casa_pair_tasks set doers=nullif(array(select x from unnest(casa_private.task_doers(r->'doers')) x where x=any(ms) order by x),'{}'::uuid[]) where id=(map->>(r->>'id'))::uuid; end if;
   end loop;
   for r in select * from jsonb_array_elements(rows) x where x->>'recurrence'='after' loop$r$,1);
