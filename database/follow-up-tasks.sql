-- Tarefa que só aparece depois que outra é concluída (recurrence='after').
do $$ declare r text; begin
 foreach r in array array['casa_tasks','casa_pair_tasks'] loop
  execute format('alter table public.%I add column after_task_id uuid references public.%I(id), add column after_days integer not null default 1 check (after_days between 0 and 30)',r,r);
  execute format('alter table public.%I drop constraint %I',r,(select conname from pg_constraint where conrelid=('public.'||r)::regclass and contype='c' and pg_get_constraintdef(oid) like '%interval''::text%'));
  execute format('alter table public.%I add constraint %I check (recurrence in (''daily'',''weekly'',''once'',''interval'',''after'')), add constraint %I check ((recurrence=''after'')=(after_task_id is not null))',r,r||'_recurrence_check',r||'_after_check');
  execute format('create index %I on public.%I(after_task_id) where after_task_id is not null',r||'_after_idx',r);
 end loop;
end $$;

-- Mesma casa/controle e sem voltas (A depois de B depois de A).
create function casa_private.check_after() returns trigger language plpgsql security definer set search_path to '' as $$
declare cur uuid:=new.after_task_id; nxt uuid; ok boolean; n integer:=0;
begin
 if cur is null then return new; end if;
 if tg_table_name='casa_tasks' then
  select exists(select 1 from public.casa_tasks where id=cur and household_id=new.household_id) into ok;
 else
  select exists(select 1 from public.casa_pair_tasks where id=cur and control_id=new.control_id) into ok;
 end if;
 if not ok then raise exception 'Escolha uma tarefa do mesmo grupo para vir antes.'; end if;
 while cur is not null loop
  n:=n+1;
  if cur=new.id or n>50 then raise exception 'Essas tarefas ficariam esperando uma pela outra.'; end if;
  if tg_table_name='casa_tasks' then select after_task_id into nxt from public.casa_tasks where id=cur;
  else select after_task_id into nxt from public.casa_pair_tasks where id=cur; end if;
  cur:=nxt;
 end loop;
 return new;
end $$;
create trigger check_after before insert or update of after_task_id on public.casa_tasks for each row execute function casa_private.check_after();
create trigger check_after before insert or update of after_task_id on public.casa_pair_tasks for each row execute function casa_private.check_after();

-- Vence N dias depois do dia em que a anterior foi feita; sem fazer, continua em "hoje".
create function casa_private.task_due(t public.casa_tasks, p_date date) returns boolean language sql stable security definer set search_path to '' as $$
 select case when t.recurrence<>'after' then casa_private.is_due(t.recurrence,t.starts_on,t.interval_days,p_date) else exists(
  select 1 from public.casa_households h join public.casa_completions c on c.task_id=t.after_task_id
   cross join lateral (select (c.completed_at at time zone h.timezone)::date+t.after_days as due,(now() at time zone h.timezone)::date as today) x
  where h.id=t.household_id and x.due>=t.starts_on and (x.due=p_date or (x.due<p_date and p_date=x.today))
   and not exists(select 1 from public.casa_completions d where d.task_id=t.id and d.occurrence_date>=x.due)) end $$;
create function casa_private.task_due(t public.casa_pair_tasks, p_date date) returns boolean language sql stable security definer set search_path to '' as $$
 select case when t.recurrence<>'after' then casa_private.is_due(t.recurrence,t.starts_on,t.interval_days,p_date) else exists(
  select 1 from public.casa_pair_controls g join public.casa_households h on h.id=g.household_id join public.casa_pair_completions c on c.task_id=t.after_task_id
   cross join lateral (select (c.completed_at at time zone h.timezone)::date+t.after_days as due,(now() at time zone h.timezone)::date as today) x
  where g.id=t.control_id and x.due>=t.starts_on and (x.due=p_date or (x.due<p_date and p_date=x.today))
   and not exists(select 1 from public.casa_pair_completions d where d.task_id=t.id and d.occurrence_date>=x.due)) end $$;
revoke all on function casa_private.check_after(), casa_private.task_due(public.casa_tasks,date), casa_private.task_due(public.casa_pair_tasks,date) from public, anon, authenticated;

-- Aplica a regra nas funções existentes, sem reescrever o resto delas.
do $$
declare f text; src text; out text; o text:='casa_private.is_due(t.recurrence,t.starts_on,t.interval_days,';
 a text:=$x$case when p_task->>'recurrence'='after' then (p_task->>'after_task_id')::uuid end$x$; b text:=$x$coalesce((p_task->>'after_days')::integer,1)$x$;
begin
 foreach f in array array['casa_private.assignments(uuid,date)','casa_private.pair_assignments(uuid,date)','public.casa_complete_task(uuid,date,uuid)','public.casa_pair_complete_task(uuid,uuid,date,uuid)'] loop
  src:=pg_get_functiondef(f::regprocedure); out:=replace(src,o,'casa_private.task_due(t,');
  if out=src then raise exception 'sem mudança em %',f; end if; execute out;
 end loop;
 foreach f in array array['public.casa_save_task(jsonb)','public.casa_pair_save_task(uuid,jsonb)'] loop
  src:=pg_get_functiondef(f::regprocedure);
  if f like '%pair%' then
   out:=replace(replace(src,'duration_minutes,description)','duration_minutes,description,after_task_id,after_days)'),$x$coalesce(p_task->>'description',''));$x$,$x$coalesce(p_task->>'description',''),$x$||a||','||b||');');
  else
   out:=replace(replace(src,'description,weekly_schedule)','description,weekly_schedule,after_task_id,after_days)'),$x$coalesce(schedule,'{}'::jsonb));$x$,$x$coalesce(schedule,'{}'::jsonb),$x$||a||','||b||');');
  end if;
  out:=replace(out,$x$recurrence=p_task->>'recurrence',$x$,$x$recurrence=p_task->>'recurrence',after_task_id=$x$||a||',after_days='||b||',');
  if (length(out)-length(replace(out,'after_days','')))/10<>4 then raise exception 'trecho não encontrado em %',f; end if; execute out;
 end loop;
end $$;
