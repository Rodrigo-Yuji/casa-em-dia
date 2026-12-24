-- Tarefa adiável: quem está na vez muda aquela ocorrência para outro dia. A repetição não muda.
-- A ocorrência passa a existir no dia novo; vez, lembrete e conclusão seguem esse dia. Igual a scheduled()/followDue()/pinOf() em app.js.
alter table public.casa_tasks add column if not exists postponable boolean not null default false;
alter table public.casa_pair_tasks add column if not exists postponable boolean not null default false;

create table public.casa_pair_postponements(
 id uuid primary key default gen_random_uuid(),
 control_id uuid not null references public.casa_pair_controls(id) on delete cascade,
 task_id uuid not null references public.casa_pair_tasks(id) on delete cascade,
 member_id uuid not null references public.casa_members(id) on delete cascade,
 from_day date not null, to_day date not null, created_at timestamptz not null default now(),
 check(to_day>from_day), unique(task_id,from_day));
create index on public.casa_pair_postponements(control_id);
alter table public.casa_pair_postponements enable row level security;
revoke all on public.casa_pair_postponements from anon, authenticated;

create or replace function casa_private.task_due(t public.casa_tasks, p_date date)
returns boolean language sql stable security definer set search_path to '' as $function$
 select case when t.recurrence<>'after' then
  (casa_private.is_due(t.recurrence,t.starts_on,t.interval_days,p_date) or exists(select 1 from public.casa_postponements p where p.task_id=t.id and p.to_day=p_date))
  and not exists(select 1 from public.casa_postponements p where p.task_id=t.id and p.from_day=p_date)
 else exists(
  select 1 from public.casa_households h join public.casa_completions c on c.task_id=t.after_task_id
   cross join lateral (select casa_private.after_date(c.completed_at,c.occurrence_date,h.timezone,t.after_days,t.after_hours) as born,(now() at time zone h.timezone)::date as today) n
   cross join lateral (select coalesce((select max(p.to_day) from public.casa_postponements p where p.task_id=t.id and p.from_day>=n.born),n.born) as due) x
  where h.id=t.household_id and n.born>=t.starts_on and (x.due=p_date or (x.due<p_date and p_date=n.today))
   and not exists(select 1 from public.casa_completions d where d.task_id=t.id and d.occurrence_date>=n.born)) end $function$;

create or replace function casa_private.task_due(t public.casa_pair_tasks, p_date date)
returns boolean language sql stable security definer set search_path to '' as $function$
 select case when t.recurrence<>'after' then
  (casa_private.is_due(t.recurrence,t.starts_on,t.interval_days,p_date) or exists(select 1 from public.casa_pair_postponements p where p.task_id=t.id and p.to_day=p_date))
  and not exists(select 1 from public.casa_pair_postponements p where p.task_id=t.id and p.from_day=p_date)
 else exists(
  select 1 from public.casa_pair_controls g join public.casa_households h on h.id=g.household_id join public.casa_pair_completions c on c.task_id=t.after_task_id
   cross join lateral (select casa_private.after_date(c.completed_at,c.occurrence_date,h.timezone,t.after_days,t.after_hours) as born,(now() at time zone h.timezone)::date as today) n
   cross join lateral (select coalesce((select max(p.to_day) from public.casa_pair_postponements p where p.task_id=t.id and p.from_day>=n.born),n.born) as due) x
  where g.id=t.control_id and n.born>=t.starts_on and (x.due=p_date or (x.due<p_date and p_date=n.today))
   and not exists(select 1 from public.casa_pair_completions d where d.task_id=t.id and d.occurrence_date>=n.born)) end $function$;

-- Regras comuns às duas versões.
create or replace function casa_private.check_postpone(p_ok boolean, p_from date, p_to date, p_today date)
returns void language plpgsql immutable set search_path to '' as $function$
begin
 if not coalesce(p_ok,false) then raise exception 'Essa tarefa não está marcada como adiável.'; end if;
 if p_from is null or p_from<p_today-14 or p_from>p_today+366 then raise exception 'Só dá para adiar tarefas recentes.'; end if;
 if p_to is null or p_to<=p_from or p_to<p_today or p_to>p_today+60 then raise exception 'Escolha um dia depois da data da tarefa, em até 60 dias.'; end if;
end $function$;

drop function public.casa_task_postpone(uuid,date,date);
drop function public.casa_task_postpone_undo(uuid,date);

create function public.casa_task_postpone(p_task_id uuid, p_from date, p_to date)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); old public.casa_postponements; ok boolean;
begin
 if h is null or me is null then raise exception 'Entre em uma casa.'; end if;
 perform 1 from public.casa_households where id=h for update;
 select postponable into ok from public.casa_tasks where id=p_task_id and household_id=h and active and deleted_at is null;
 if not found then raise exception 'Tarefa não encontrada.'; end if;
 perform casa_private.check_postpone(ok,p_from,p_to,casa_private.house_today(h));
 select * into old from public.casa_postponements where task_id=p_task_id and from_day=p_from;
 if old.id is not null then
  if old.member_id<>me then raise exception 'Só quem adiou pode trocar o dia.'; end if;
  if exists(select 1 from public.casa_postponements where task_id=p_task_id and from_day=old.to_day) or exists(select 1 from public.casa_completions where task_id=p_task_id and occurrence_date=old.to_day) then raise exception 'Essa tarefa mudou. Atualize a lista.'; end if;
 elsif exists(select 1 from public.casa_completions where task_id=p_task_id and occurrence_date=p_from) or not exists(select 1 from casa_private.assignments(h,p_from) a where a.task_id=p_task_id and a.effective_member_id=me) then
  raise exception 'Só quem está na vez pode adiar.';
 end if;
 if exists(select 1 from public.casa_completions where task_id=p_task_id and occurrence_date=p_to) then raise exception 'Ela já foi feita nesse dia. Escolha outro.'; end if;
 if exists(select 1 from public.casa_postponements where task_id=p_task_id and from_day=p_to) then raise exception 'A desse dia já foi adiada. Escolha outro.'; end if;
 insert into public.casa_postponements(household_id,task_id,member_id,from_day,to_day) values(h,p_task_id,me,p_from,p_to)
 on conflict(task_id,from_day) do update set to_day=excluded.to_day,created_at=now();
 return public.casa_snapshot();
end $function$;

create function public.casa_task_postpone_undo(p_task_id uuid, p_from date)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); old public.casa_postponements;
begin
 if h is null or me is null then raise exception 'Entre em uma casa.'; end if;
 perform 1 from public.casa_households where id=h for update;
 select * into old from public.casa_postponements where task_id=p_task_id and from_day=p_from and household_id=h;
 if old.id is null then return public.casa_snapshot(); end if;
 if old.member_id<>me then raise exception 'Só quem adiou pode desfazer.'; end if;
 if exists(select 1 from public.casa_completions where task_id=p_task_id and occurrence_date=old.to_day) then raise exception 'Essa tarefa já foi feita.'; end if;
 if exists(select 1 from public.casa_postponements where task_id=p_task_id and from_day=old.to_day) then raise exception 'Ela foi adiada de novo. Desfaça o último adiamento primeiro.'; end if;
 delete from public.casa_postponements where id=old.id;
 return public.casa_snapshot();
end $function$;

create function public.casa_pair_task_postpone(p_control uuid, p_task_id uuid, p_from date, p_to date)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare g public.casa_pair_controls:=casa_private.pair_context(p_control); me uuid; old public.casa_pair_postponements; ok boolean;
begin
 perform 1 from public.casa_pair_controls where id=g.id for update;
 select id into me from public.casa_members where user_id=auth.uid() and household_id=g.household_id and is_active;
 select postponable into ok from public.casa_pair_tasks where id=p_task_id and control_id=g.id and active and deleted_at is null;
 if not found or me is null then raise exception 'Tarefa não encontrada.'; end if;
 perform casa_private.check_postpone(ok,p_from,p_to,casa_private.house_today(g.household_id));
 select * into old from public.casa_pair_postponements where task_id=p_task_id and from_day=p_from;
 if old.id is not null then
  if old.member_id<>me then raise exception 'Só quem adiou pode trocar o dia.'; end if;
  if exists(select 1 from public.casa_pair_postponements where task_id=p_task_id and from_day=old.to_day) or exists(select 1 from public.casa_pair_completions where task_id=p_task_id and occurrence_date=old.to_day) then raise exception 'Essa tarefa mudou. Atualize a lista.'; end if;
 elsif exists(select 1 from public.casa_pair_completions where task_id=p_task_id and occurrence_date=p_from) or not exists(select 1 from casa_private.pair_assignments(g.id,p_from) a where a.task_id=p_task_id and a.effective_member_id=me) then
  raise exception 'Só quem está na vez pode adiar.';
 end if;
 if exists(select 1 from public.casa_pair_completions where task_id=p_task_id and occurrence_date=p_to) then raise exception 'Ela já foi feita nesse dia. Escolha outro.'; end if;
 if exists(select 1 from public.casa_pair_postponements where task_id=p_task_id and from_day=p_to) then raise exception 'A desse dia já foi adiada. Escolha outro.'; end if;
 insert into public.casa_pair_postponements(control_id,task_id,member_id,from_day,to_day) values(g.id,p_task_id,me,p_from,p_to)
 on conflict(task_id,from_day) do update set to_day=excluded.to_day,created_at=now();
 return public.casa_pair_snapshot(g.id);
end $function$;

create function public.casa_pair_task_postpone_undo(p_control uuid, p_task_id uuid, p_from date)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare g public.casa_pair_controls:=casa_private.pair_context(p_control); old public.casa_pair_postponements;
begin
 perform 1 from public.casa_pair_controls where id=g.id for update;
 select * into old from public.casa_pair_postponements where task_id=p_task_id and from_day=p_from and control_id=g.id;
 if old.id is null then return public.casa_pair_snapshot(g.id); end if;
 if not exists(select 1 from public.casa_members where id=old.member_id and user_id=auth.uid() and is_active) then raise exception 'Só quem adiou pode desfazer.'; end if;
 if exists(select 1 from public.casa_pair_completions where task_id=p_task_id and occurrence_date=old.to_day) then raise exception 'Essa tarefa já foi feita.'; end if;
 if exists(select 1 from public.casa_pair_postponements where task_id=p_task_id and from_day=old.to_day) then raise exception 'Ela foi adiada de novo. Desfaça o último adiamento primeiro.'; end if;
 delete from public.casa_pair_postponements where id=old.id;
 return public.casa_pair_snapshot(g.id);
end $function$;

revoke all on function casa_private.check_postpone(boolean,date,date,date) from public;
revoke all on function public.casa_task_postpone(uuid,date,date),public.casa_task_postpone_undo(uuid,date),public.casa_pair_task_postpone(uuid,uuid,date,date),public.casa_pair_task_postpone_undo(uuid,uuid,date) from public,anon;
grant execute on function public.casa_task_postpone(uuid,date,date),public.casa_task_postpone_undo(uuid,date),public.casa_pair_task_postpone(uuid,uuid,date,date),public.casa_pair_task_postpone_undo(uuid,uuid,date) to authenticated;

-- Ajustes pontuais nas funções existentes; falha se o trecho não aparecer o número esperado de vezes.
create function pg_temp.swap(f text, a text, b text, n integer default 1) returns void language plpgsql as $x$
declare d text:=pg_get_functiondef(f::regprocedure); k integer;
begin
 k:=(length(d)-length(replace(d,a,'')))/length(a);
 if k<>n then raise exception 'swap %: % vezes, esperado %: %',f,k,n,left(a,80); end if;
 execute replace(d,a,b);
end $x$;

-- A ocorrência adiada continua com quem adiou, se estiver disponível no dia.
select pg_temp.swap('casa_private.assignments(uuid,date)','scheduled_member uuid; chosen uuid;','scheduled_member uuid; pinned uuid; chosen uuid;');
select pg_temp.swap('casa_private.assignments(uuid,date)','scheduled_member:=(rec.weekly_schedule->>extract(isodow from work_date)::integer::text)::uuid;','scheduled_member:=(rec.weekly_schedule->>extract(isodow from work_date)::integer::text)::uuid;pinned:=(select p.member_id from public.casa_postponements p where p.task_id=rec.id and p.to_day=work_date order by p.from_day desc limit 1);',2);
select pg_temp.swap('casa_private.assignments(uuid,date)','if member_rec.id=scheduled_member then','if member_rec.id=coalesce(pinned,scheduled_member) then',2);
select pg_temp.swap('casa_private.pair_assignments(uuid,date)',' chosen uuid; chosen_rank',' pinned uuid; chosen uuid; chosen_rank');
select pg_temp.swap('casa_private.pair_assignments(uuid,date)','chosen:=null;best_load:=null;best_count:=null;','chosen:=null;best_load:=null;best_count:=null;pinned:=(select p.member_id from public.casa_pair_postponements p where p.task_id=rec.id and p.to_day=work_date order by p.from_day desc limit 1);');
select pg_temp.swap('casa_private.pair_assignments(uuid,date)','chosen_rank:=null;best_hold:=null;','chosen_rank:=null;best_hold:=null;pinned:=(select p.member_id from public.casa_pair_postponements p where p.task_id=rec.id and p.to_day=work_date order by p.from_day desc limit 1);');
select pg_temp.swap('casa_private.pair_assignments(uuid,date)','candidate_load:=coalesce((day_load','if member_rec.id=pinned then chosen:=member_rec.id;exit;end if;candidate_load:=coalesce((day_load');
select pg_temp.swap('casa_private.pair_assignments(uuid,date)','candidate_rank:=case','if member_rec.id=pinned then chosen:=member_rec.id;exit;end if;candidate_rank:=case');

select pg_temp.swap('public.casa_snapshot()',$q$ 'settlements',$q$,$q$ 'postponements',coalesce((select jsonb_agg(x order by from_day) from public.casa_postponements x where household_id=h),'[]'::jsonb),
 'settlements',$q$);
select pg_temp.swap('public.casa_pair_snapshot(uuid)',$q$'settlements','[]'::jsonb$q$,$q$'postponements',coalesce((select jsonb_agg(p order by p.from_day) from public.casa_pair_postponements p where p.control_id=g.id),'[]'::jsonb),'settlements','[]'::jsonb$q$);

select pg_temp.swap('public.casa_save_task(jsonb)','weekly_schedule,after_task_id,after_days,doers,after_hours)','weekly_schedule,after_task_id,after_days,doers,after_hours,postponable)');
select pg_temp.swap('public.casa_save_task(jsonb)',$q$(p_task->>'after_hours')::integer end);$q$,$q$(p_task->>'after_hours')::integer end,coalesce((p_task->>'postponable')::boolean,false));$q$);
select pg_temp.swap('public.casa_save_task(jsonb)','update public.casa_tasks set ',$q$update public.casa_tasks set postponable=case when p_task ? 'postponable' then coalesce((p_task->>'postponable')::boolean,false) else postponable end,$q$);
select pg_temp.swap('public.casa_pair_save_task(uuid,jsonb)','description,after_task_id,after_days,doers,after_hours)','description,after_task_id,after_days,doers,after_hours,postponable)');
select pg_temp.swap('public.casa_pair_save_task(uuid,jsonb)',$q$(p_task->>'after_hours')::integer end);$q$,$q$(p_task->>'after_hours')::integer end,coalesce((p_task->>'postponable')::boolean,false));$q$);
select pg_temp.swap('public.casa_pair_save_task(uuid,jsonb)','update public.casa_pair_tasks set ',$q$update public.casa_pair_tasks set postponable=case when p_task ? 'postponable' then coalesce((p_task->>'postponable')::boolean,false) else postponable end,$q$);

-- Mudar quem vê leva junto a opção e os adiamentos.
select pg_temp.swap('public.casa_save_task_for(jsonb,uuid[])','update public.casa_tasks set doers=',$q$update public.casa_tasks set postponable=coalesce((r->>'postponable')::boolean,false),doers=$q$);
select pg_temp.swap('public.casa_save_task_for(jsonb,uuid[])','update public.casa_pair_tasks set doers=',$q$update public.casa_pair_tasks set postponable=coalesce((r->>'postponable')::boolean,false),doers=$q$);
select pg_temp.swap('public.casa_save_task_for(jsonb,uuid[])','in_house boolean; rows jsonb;','in_house boolean; moves jsonb; rows jsonb;');
select pg_temp.swap('public.casa_save_task_for(jsonb,uuid[])',$q$   perform set_config('casa.moving','1',true);$q$,$q$   if in_house then select coalesce(jsonb_agg(to_jsonb(p)),'[]'::jsonb) into moves from public.casa_postponements p where map ? p.task_id::text;
   else select coalesce(jsonb_agg(to_jsonb(p)),'[]'::jsonb) into moves from public.casa_pair_postponements p where map ? p.task_id::text; end if;
   perform set_config('casa.moving','1',true);$q$);
select pg_temp.swap('public.casa_save_task_for(jsonb,uuid[])',$q$   perform set_config('casa.moving','',true);$q$,$q$   perform set_config('casa.moving','',true);
   if target is null then insert into public.casa_postponements(household_id,task_id,member_id,from_day,to_day)
    select h,(map->>(x->>'task_id'))::uuid,(x->>'member_id')::uuid,(x->>'from_day')::date,(x->>'to_day')::date from jsonb_array_elements(moves) x;
   else insert into public.casa_pair_postponements(control_id,task_id,member_id,from_day,to_day)
    select target,(map->>(x->>'task_id'))::uuid,case when (x->>'member_id')::uuid=any(ms) then (x->>'member_id')::uuid else me end,(x->>'from_day')::date,(x->>'to_day')::date from jsonb_array_elements(moves) x; end if;$q$);

-- O lembrete agora segue a data nova pelas próprias atribuições; o tratamento antigo sai.
select pg_temp.swap('casa_private.rewards_state(uuid)',$q$  'postponements', coalesce((select jsonb_agg(jsonb_build_object('task_id',p.task_id,'member_id',p.member_id,'from_day',p.from_day,'to_day',p.to_day))
                  from public.casa_postponements p where p.household_id=p_household and p.to_day>=current_date-30),'[]'::jsonb),
$q$,'');
do $$
declare d text:=pg_get_functiondef('public.casa_push_due()'::regprocedure); a integer; b integer;
begin
 d:=replace(d,E'\n and not exists(select 1 from public.casa_postponements p where p.task_id=t.id and p.from_day=d.day)','');
 a:=position(E'\n union all\n select s.id,s.endpoint,s.p256dh,s.auth,t.id,t.title,t.emoji,p.from_day' in d);
 b:=position(E'\n union all\n select s.id,s.endpoint,s.p256dh,s.auth,t.id,t.title,t.emoji,d.day,g.id' in d);
 if a=0 or b<=a then raise exception 'casa_push_due diferente do esperado'; end if;
 d:=left(d,a-1)||substr(d,b);
 if d ilike '%postpone%' then raise exception 'casa_push_due ainda trata adiamento'; end if;
 execute d;
end $$;
