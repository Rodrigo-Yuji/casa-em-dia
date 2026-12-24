-- "Hoje não dá" em nome de outra pessoa da casa. Sem p_member, vale para quem chamou (apps antigos).
drop function public.casa_task_pass(uuid,date);
drop function public.casa_task_pass_undo(uuid,date);

create function public.casa_task_pass(p_task uuid, p_day date, p_member uuid default null)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); who uuid; today date; still uuid;
begin
 if h is null or me is null then raise exception 'Entre em uma casa.'; end if;
 who:=coalesce(p_member,me);
 if not exists(select 1 from public.casa_members where id=who and household_id=h and is_active) then raise exception 'Pessoa não encontrada.'; end if;
 today:=casa_private.house_today(h);
 if p_day is null or p_day<today or p_day>today+7 then raise exception 'Dá para passar tarefas de hoje até 7 dias.'; end if;
 if not exists(select 1 from public.casa_tasks where id=p_task and household_id=h and deleted_at is null) then raise exception 'Tarefa não encontrada.'; end if;
 perform pg_advisory_xact_lock(hashtext('casa_redeem:'||who::text));
 if not exists(select 1 from casa_private.assignments(h,p_day) a where a.task_id=p_task and a.effective_member_id=who)
  or exists(select 1 from public.casa_completions c where c.task_id=p_task and c.occurrence_date=p_day) then
  raise exception 'Essa tarefa mudou. Atualize a lista.'; end if;
 insert into public.casa_exemptions(household_id,member_id,task_id,day,paid) values(h,who,p_task,p_day,false);
 select a.effective_member_id into still from casa_private.assignments(h,p_day) a where a.task_id=p_task;
 if still is null then raise exception 'Ninguém mais pode assumir essa tarefa nesse dia.'; end if;
 return casa_private.rewards_state(h);
end $function$;

create function public.casa_task_pass_undo(p_task uuid, p_day date, p_member uuid default null)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member();
begin
 if h is null or me is null then raise exception 'Entre em uma casa.'; end if;
 if p_day is null or p_day<casa_private.house_today(h) then raise exception 'Esse dia já passou.'; end if;
 if exists(select 1 from public.casa_completions c where c.task_id=p_task and c.occurrence_date=p_day and c.household_id=h) then raise exception 'Alguém já fez essa tarefa.'; end if;
 delete from public.casa_exemptions where household_id=h and member_id=coalesce(p_member,me) and task_id=p_task and day=p_day and not paid;
 return casa_private.rewards_state(h);
end $function$;

revoke all on function public.casa_task_pass(uuid,date,uuid),public.casa_task_pass_undo(uuid,date,uuid) from public,anon;
grant execute on function public.casa_task_pass(uuid,date,uuid),public.casa_task_pass_undo(uuid,date,uuid) to authenticated;
