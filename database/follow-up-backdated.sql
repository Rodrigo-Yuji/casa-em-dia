-- Tarefa vinculada em dias: marcar depois a tarefa de um dia anterior conta a partir daquele dia, não de quando foi marcada.
-- Em horas continua contando da hora em que foi marcada. Igual a afterDate() em app.js.
create or replace function casa_private.after_date(p_done timestamptz, p_day date, p_tz text, p_days integer, p_hours integer)
returns date language sql stable set search_path to '' as $function$
 select case when p_hours is null then least((p_done at time zone p_tz)::date,p_day)+p_days else ((p_done+make_interval(hours=>p_hours)) at time zone p_tz)::date end $function$;
revoke all on function casa_private.after_date(timestamptz,date,text,integer,integer) from public;
do $$
declare f text; def text;
begin
 foreach f in array array['casa_private.task_due(public.casa_tasks,date)','casa_private.task_due(public.casa_pair_tasks,date)','casa_private.task_time(public.casa_tasks,date)','casa_private.task_time(public.casa_pair_tasks,date)'] loop
  def:=pg_get_functiondef(f::regprocedure);
  if position('after_date(c.completed_at,h.timezone' in def)=0 then raise exception 'pattern not found in %',f; end if;
  execute replace(def,'after_date(c.completed_at,h.timezone','after_date(c.completed_at,c.occurrence_date,h.timezone');
 end loop;
end $$;
drop function casa_private.after_date(timestamptz,text,integer,integer);
