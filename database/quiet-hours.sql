-- Horário de silêncio: lembretes de tarefa que venceriam nesse intervalo esperam até o fim dele.
-- Cada pessoa escolhe o seu (vale em todas as casas dela). Nulo = sem silêncio.
-- Igual a quietSendAt() em app.js.
alter table public.casa_members add column if not exists quiet_start time default '23:00';
alter table public.casa_members add column if not exists quiet_end time default '08:00';

-- Quando o lembrete de uma tarefa marcada para p_day às p_time deve sair (horário local da casa).
create or replace function casa_private.quiet_send_at(p_member uuid, p_day date, p_time time)
returns timestamp language sql stable security definer set search_path to '' as $function$
 select case
  when m.quiet_start is null or m.quiet_end is null or m.quiet_start=m.quiet_end then p_day+p_time
  when m.quiet_start<m.quiet_end then case when p_time>=m.quiet_start and p_time<m.quiet_end then p_day+m.quiet_end else p_day+p_time end
  when p_time>=m.quiet_start then (p_day+1)+m.quiet_end
  when p_time<m.quiet_end then p_day+m.quiet_end
  else p_day+p_time end
 from (select (select quiet_start from public.casa_members where id=p_member) quiet_start,
              (select quiet_end from public.casa_members where id=p_member) quiet_end) m $function$;

create or replace function public.casa_set_quiet_hours(p_start time, p_end time)
returns void language plpgsql security definer set search_path to '' as $function$
begin
 if auth.uid() is null then raise exception 'Entre na sua conta.'; end if;
 if (p_start is null)<>(p_end is null) then raise exception 'Escolha o início e o fim.'; end if;
 if p_start=p_end then raise exception 'O início e o fim precisam ser diferentes.'; end if;
 update public.casa_members set quiet_start=p_start, quiet_end=p_end where user_id=auth.uid();
end $function$;
revoke all on function public.casa_set_quiet_hours(time,time) from public, anon;
grant execute on function public.casa_set_quiet_hours(time,time) to authenticated;
revoke all on function casa_private.quiet_send_at(uuid,date,time) from public, anon, authenticated;

-- Lembretes de tarefa: olha hoje e ontem (o que ficou para depois da madrugada) e usa o horário de envio.
create or replace function public.casa_push_due()
returns jsonb language sql stable security definer set search_path to '' as $function$
 with dates as(select h.id,(now() at time zone h.timezone)::date-k as day,(now() at time zone h.timezone) as local_now
               from public.casa_households h cross join (values(0),(1)) v(k)),
 candidates as(
 select s.id as subscription_id,s.endpoint,s.p256dh,s.auth,t.id as task_id,t.title,t.emoji,d.day as occurrence_date,null::uuid as control_id,d.id as household_id
 from dates d cross join lateral casa_private.assignments(d.id,d.day) a
 join public.casa_tasks t on t.id=a.task_id and t.active
 join public.casa_members recipient on recipient.id=a.effective_member_id and recipient.is_active join public.casa_members subscriber on subscriber.user_id=recipient.user_id and subscriber.is_active join public.casa_push_subscriptions s on s.member_id=subscriber.id
 where casa_private.quiet_send_at(recipient.id,d.day,casa_private.task_time(t,d.day)) between d.local_now-interval '15 minutes' and d.local_now
 and not exists(select 1 from public.casa_completions c where c.task_id=t.id and c.occurrence_date=d.day)
 and not exists(select 1 from public.casa_postponements p where p.task_id=t.id and p.from_day=d.day)
 union all
 select s.id,s.endpoint,s.p256dh,s.auth,t.id,t.title,t.emoji,p.from_day,null::uuid,d.id
 from dates d join public.casa_postponements p on p.household_id=d.id and p.to_day=d.day
 join public.casa_tasks t on t.id=p.task_id and t.active
 join public.casa_members recipient on recipient.id=p.member_id and recipient.is_active join public.casa_members subscriber on subscriber.user_id=recipient.user_id and subscriber.is_active join public.casa_push_subscriptions s on s.member_id=subscriber.id
 where casa_private.quiet_send_at(recipient.id,d.day,casa_private.task_time(t,d.day)) between d.local_now-interval '15 minutes' and d.local_now
 and not exists(select 1 from public.casa_completions c where c.task_id=t.id and c.occurrence_date=p.from_day)
 union all
 select s.id,s.endpoint,s.p256dh,s.auth,t.id,t.title,t.emoji,d.day,g.id,d.id
 from dates d join public.casa_pair_controls g on g.household_id=d.id
 cross join lateral casa_private.pair_assignments(g.id,d.day)a
 join public.casa_pair_tasks t on t.id=a.task_id and t.active
 join public.casa_members recipient on recipient.id=a.effective_member_id and recipient.is_active join public.casa_members subscriber on subscriber.user_id=recipient.user_id and subscriber.is_active join public.casa_push_subscriptions s on s.member_id=subscriber.id
 where casa_private.quiet_send_at(recipient.id,d.day,casa_private.task_time(t,d.day)) between d.local_now-interval '15 minutes' and d.local_now
 and not exists(select 1 from public.casa_pair_completions c where c.task_id=t.id and c.occurrence_date=d.day)
 ),pending as(
 select c.* from candidates c where not exists(select 1 from casa_private.push_deliveries l where l.subscription_id=c.subscription_id and l.task_id=c.task_id and l.occurrence_date=c.occurrence_date and(l.sent_at is not null or l.attempts>=3 or l.claimed_at>now()-interval '2 minutes'))
 order by c.occurrence_date,c.task_id limit 100)
 select coalesce(jsonb_agg(pending),'[]'::jsonb)from pending $function$;
