-- Tarefas com "Quem faz" restrito a algumas pessoas não valem pontos.
-- Igual a forAll()/earnedOf() em app.js.
create or replace function casa_private.member_points(p_member uuid)
returns integer language sql stable security definer set search_path to '' as $function$
 select coalesce((select sum(least(10,greatest(1,round(coalesce(t.duration_minutes,10)/10.0)))::integer
                   + case when c.original_member_id is not null and c.original_member_id<>c.completed_by then 1 else 0 end)
                 from public.casa_completions c left join public.casa_tasks t on t.id=c.task_id
                 where c.completed_by=p_member and not c.exempt
                   and (t.id is null or coalesce(cardinality(t.doers),0)=0
                        or not exists(select 1 from public.casa_members m
                                      where m.household_id=t.household_id and m.is_active and not m.id=any(t.doers)))),0)
     + coalesce((select sum(2 + case when a.done_at-a.created_at<=interval '60 minutes' then 1 else 0 end)
                 from public.casa_alerts a where a.done_by=p_member),0)
     + coalesce((select sum(points) from public.casa_bonuses b where b.member_id=p_member),0)::integer $function$;
