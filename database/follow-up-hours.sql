-- Tarefa vinculada "algumas horas depois": o prazo conta do momento em que a anterior foi feita.
alter table public.casa_tasks add column after_hours integer check (after_hours between 1 and 48), add constraint casa_tasks_after_hours_rec check (after_hours is null or recurrence='after');
alter table public.casa_pair_tasks add column after_hours integer check (after_hours between 1 and 48), add constraint casa_pair_tasks_after_hours_rec check (after_hours is null or recurrence='after');

-- Dia em que vence, a partir da conclusão da anterior.
create function casa_private.after_date(p_done timestamptz, p_tz text, p_days integer, p_hours integer) returns date language sql stable set search_path to '' as $$
 select case when p_hours is null then (p_done at time zone p_tz)::date+p_days else ((p_done+make_interval(hours=>p_hours)) at time zone p_tz)::date end $$;

create or replace function casa_private.task_due(t public.casa_tasks, p_date date) returns boolean language sql stable security definer set search_path to '' as $$
 select case when t.recurrence<>'after' then casa_private.is_due(t.recurrence,t.starts_on,t.interval_days,p_date) else exists(
  select 1 from public.casa_households h join public.casa_completions c on c.task_id=t.after_task_id
   cross join lateral (select casa_private.after_date(c.completed_at,h.timezone,t.after_days,t.after_hours) as due,(now() at time zone h.timezone)::date as today) x
  where h.id=t.household_id and x.due>=t.starts_on and (x.due=p_date or (x.due<p_date and p_date=x.today))
   and not exists(select 1 from public.casa_completions d where d.task_id=t.id and d.occurrence_date>=x.due)) end $$;
create or replace function casa_private.task_due(t public.casa_pair_tasks, p_date date) returns boolean language sql stable security definer set search_path to '' as $$
 select case when t.recurrence<>'after' then casa_private.is_due(t.recurrence,t.starts_on,t.interval_days,p_date) else exists(
  select 1 from public.casa_pair_controls g join public.casa_households h on h.id=g.household_id join public.casa_pair_completions c on c.task_id=t.after_task_id
   cross join lateral (select casa_private.after_date(c.completed_at,h.timezone,t.after_days,t.after_hours) as due,(now() at time zone h.timezone)::date as today) x
  where g.id=t.control_id and x.due>=t.starts_on and (x.due=p_date or (x.due<p_date and p_date=x.today))
   and not exists(select 1 from public.casa_pair_completions d where d.task_id=t.id and d.occurrence_date>=x.due)) end $$;

-- Horário do dia: em horas, conta da conclusão; no mesmo dia, nunca antes de a anterior ser feita.
create function casa_private.after_time(p_time time, p_done timestamptz, p_tz text, p_days integer, p_hours integer, p_date date) returns time language sql stable set search_path to '' as $$
 select case when p_done is null then p_time
  when p_hours is not null then date_trunc('minute',(p_done+make_interval(hours=>p_hours)) at time zone p_tz)::time
  when p_days=0 and (p_done at time zone p_tz)::date=p_date then greatest(p_time,date_trunc('minute',p_done at time zone p_tz)::time)
  else p_time end $$;
create function casa_private.task_time(t public.casa_tasks, p_date date) returns time language sql stable security definer set search_path to '' as $$
 select case when t.recurrence<>'after' then t.due_time else (select casa_private.after_time(t.due_time,(select max(c.completed_at) from public.casa_completions c where c.task_id=t.after_task_id and casa_private.after_date(c.completed_at,h.timezone,t.after_days,t.after_hours)<=p_date),h.timezone,t.after_days,t.after_hours,p_date) from public.casa_households h where h.id=t.household_id) end $$;
create function casa_private.task_time(t public.casa_pair_tasks, p_date date) returns time language sql stable security definer set search_path to '' as $$
 select case when t.recurrence<>'after' then t.due_time else (select casa_private.after_time(t.due_time,(select max(c.completed_at) from public.casa_pair_completions c where c.task_id=t.after_task_id and casa_private.after_date(c.completed_at,h.timezone,t.after_days,t.after_hours)<=p_date),h.timezone,t.after_days,t.after_hours,p_date) from public.casa_pair_controls g join public.casa_households h on h.id=g.household_id where g.id=t.control_id) end $$;
revoke all on function casa_private.after_date(timestamptz,text,integer,integer), casa_private.after_time(time,timestamptz,text,integer,integer,date), casa_private.task_time(public.casa_tasks,date), casa_private.task_time(public.casa_pair_tasks,date) from public, anon, authenticated;

create function pg_temp.patch(f text, pat text, rep text, n integer) returns void language plpgsql as $$
declare s text:=pg_get_functiondef(f::regprocedure); c integer;
begin select count(*) into c from regexp_matches(s,pat,'g'); if c<>n then raise exception 'esperava % trechos em %, achei %',n,f,c; end if; execute regexp_replace(s,pat,rep,'g'); end $$;
-- Notificações no horário calculado.
select pg_temp.patch('public.casa_push_due()','t\.due_time','casa_private.task_time(t,d.day)',6);
select pg_temp.patch(f,'after_task_id,after_days,doers\)','after_task_id,after_days,doers,after_hours)',1) from unnest(array['public.casa_save_task(jsonb)','public.casa_pair_save_task(uuid,jsonb)']) f;
select pg_temp.patch(f,'casa_private\.task_doers\(p_task->''doers''\)\);','casa_private.task_doers(p_task->''doers''),case when p_task->>''recurrence''=''after'' then (p_task->>''after_hours'')::integer end);',1) from unnest(array['public.casa_save_task(jsonb)','public.casa_pair_save_task(uuid,jsonb)']) f;
select pg_temp.patch(f,'doers=case when p_task','after_hours=case when p_task->>''recurrence''=''after'' then (p_task->>''after_hours'')::integer end,doers=case when p_task',1) from unnest(array['public.casa_save_task(jsonb)','public.casa_pair_save_task(uuid,jsonb)']) f;
select pg_temp.patch('public.casa_save_task_for(jsonb,uuid[])','after_days=\(r->>''after_days''\)::integer where','after_days=(r->>''after_days'')::integer,after_hours=(r->>''after_hours'')::integer where',2);
