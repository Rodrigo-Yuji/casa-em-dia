-- Sem escala de trabalho, "Hoje não dá", sem prêmio em dinheiro e manutenções periódicas.

-- 1) Escala de trabalho deixa de valer: todo mundo entra no rodízio todo dia.
create or replace function casa_private.member_home(p_member uuid, p_date date, p_time time without time zone)
returns boolean language sql stable security definer set search_path to '' as $$ select true $$;

-- 2) Isenções: paid=true (com pontos, pula a vez sem devolver) ou false ("Hoje não dá", a vez volta).
alter table public.casa_exemptions add column if not exists paid boolean not null default true;
alter table public.casa_exemptions add column if not exists redemption_id uuid references public.casa_redemptions(id) on delete cascade;

do $do$
declare def text;
begin
 select pg_get_functiondef('casa_private.assignments(uuid,date)'::regprocedure) into def;
 if position('e.paid and e.day<start_date' in def)=0 then
  def:=replace(def,
   'for rec in select c.* from public.casa_completions c where c.household_id=p_household and c.occurrence_date<start_date order by c.completed_at,c.id loop',
   'for rec in select * from (select c.task_id,c.completed_by,c.original_member_id,c.completed_at,c.id::text as rid from public.casa_completions c where c.household_id=p_household and c.occurrence_date<start_date
   union all select e.task_id,e.member_id,e.member_id,(e.day::timestamp+interval ''12 hours'') at time zone ''UTC'',e.id::text from public.casa_exemptions e where e.household_id=p_household and e.paid and e.day<start_date) hist order by 4,5 loop');
  def:=replace(def,
   'if work_date=p_date then',
   'for member_rec in select e.member_id as id from public.casa_exemptions e where e.task_id=rec.id and e.day=work_date and e.paid order by e.member_id loop
   tick:=tick+1;last_done:=jsonb_set(last_done,array[task_key||'':''||member_rec.id::text],to_jsonb(tick));deferred:=deferred-(task_key||'':''||member_rec.id::text);
  end loop;
  if work_date=p_date then');
  if position('e.paid and e.day<start_date' in def)=0 or position('e.day=work_date and e.paid' in def)=0 then
   raise exception 'assignments patch failed';
  end if;
  execute def;
 end if;
end $do$;

create or replace function public.casa_task_pass(p_task uuid, p_day date)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); today date; still uuid;
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 today:=casa_private.house_today(h);
 if p_day<today or p_day>today+7 then raise exception 'Dá para passar tarefas de hoje até 7 dias.'; end if;
 if not exists(select 1 from public.casa_tasks where id=p_task and household_id=h and deleted_at is null) then raise exception 'Tarefa não encontrada.'; end if;
 perform pg_advisory_xact_lock(hashtext('casa_redeem:'||me::text));
 if not exists(select 1 from casa_private.assignments(h,p_day) a where a.task_id=p_task and a.effective_member_id=me)
  or exists(select 1 from public.casa_completions c where c.task_id=p_task and c.occurrence_date=p_day) then
  raise exception 'Essa tarefa não é sua nesse dia.'; end if;
 insert into public.casa_exemptions(household_id,member_id,task_id,day,paid) values(h,me,p_task,p_day,false);
 select a.effective_member_id into still from casa_private.assignments(h,p_day) a where a.task_id=p_task;
 if still is null then raise exception 'Ninguém mais pode assumir essa tarefa nesse dia.'; end if;
 return casa_private.rewards_state(h);
end $$;

create or replace function public.casa_task_pass_undo(p_task uuid, p_day date)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member();
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 if p_day<casa_private.house_today(h) then raise exception 'Esse dia já passou.'; end if;
 if exists(select 1 from public.casa_completions c where c.task_id=p_task and c.occurrence_date=p_day) then raise exception 'Alguém já fez essa tarefa.'; end if;
 delete from public.casa_exemptions where member_id=me and task_id=p_task and day=p_day and not paid;
 return casa_private.rewards_state(h);
end $$;

-- Isenção com pontos: só "cobra" se ainda não houver um "Hoje não dá" no mesmo dia.
do $do$
declare def text;
begin
 select pg_get_functiondef('public.casa_redeem_exemption(uuid,date)'::regprocedure) into def;
 if position('casa_redemptions(household_id,member_id,reward_name,cost,kind,task_id,day,exemption_id)' in def)>0 and position('set redemption_id' in def)=0 then
  def:=replace(def,'values(h,me,''Isenção: ''||t.title||'' (''||to_char(p_day,''DD/MM'')||'')'',cost,''isencao'',p_task,p_day,ex);',
   'values(h,me,''Isenção: ''||t.title||'' (''||to_char(p_day,''DD/MM'')||'')'',cost,''isencao'',p_task,p_day,ex) returning id into still;
 update public.casa_exemptions set redemption_id=still where id=ex;');
  if position('set redemption_id' in def)=0 then raise exception 'exemption patch failed'; end if;
  execute def;
 end if;
end $do$;

-- Dia de folga com pontos: isenta todas as suas tarefas do dia (pula a vez, sem devolver).
create or replace function public.casa_redeem_day_off(p_day date)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); today date; pts int; cost int; rid uuid; t record; still uuid;
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 today := casa_private.house_today(h);
 if p_day < today or p_day > today+30 then raise exception 'Escolha uma data de hoje até 30 dias.'; end if;
 if exists(select 1 from public.casa_absences a where a.member_id=me and a.starts_on<=p_day and (a.ends_on is null or a.ends_on>=p_day)) then
  raise exception 'Você já está ausente nesse dia.'; end if;
 perform pg_advisory_xact_lock(hashtext('casa_redeem:'||me::text));
 select coalesce(sum(casa_private.task_points(tk.duration_minutes)),0) into pts
 from casa_private.assignments(h,p_day) a join public.casa_tasks tk on tk.id=a.task_id
 where a.effective_member_id=me and not exists(select 1 from public.casa_completions c where c.task_id=a.task_id and c.occurrence_date=p_day);
 if pts=0 then raise exception 'Você não tem tarefas nesse dia.'; end if;
 cost := greatest(10, 2*pts);
 if casa_private.balance(me) < cost then raise exception 'Pontos insuficientes: a folga desse dia custa % pts.', cost; end if;
 insert into public.casa_redemptions(household_id,member_id,reward_name,cost,kind,day)
 values(h,me,'Dia de folga ('||to_char(p_day,'DD/MM')||')',cost,'folga',p_day) returning id into rid;
 for t in select a.task_id from casa_private.assignments(h,p_day) a
   where a.effective_member_id=me and not exists(select 1 from public.casa_completions c where c.task_id=a.task_id and c.occurrence_date=p_day) loop
  delete from public.casa_exemptions where member_id=me and task_id=t.task_id and day=p_day and not paid;
  insert into public.casa_exemptions(household_id,member_id,task_id,day,paid,redemption_id) values(h,me,t.task_id,p_day,true,rid) on conflict do nothing;
 end loop;
 for t in select a.task_id, a.effective_member_id from casa_private.assignments(h,p_day) a loop
  if t.effective_member_id is null then raise exception 'Ninguém mais está disponível nesse dia para assumir suas tarefas.'; end if;
 end loop;
 return casa_private.rewards_state(h);
end $$;

-- Desfazer resgates (inclui as isenções da folga, que caem em cascata).
create or replace function public.casa_redeem_undo(p_redemption uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); r public.casa_redemptions;
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 select * into r from public.casa_redemptions where id=p_redemption and household_id=h and member_id=me;
 if r.id is null then raise exception 'Resgate não encontrado.'; end if;
 if r.created_at < now()-interval '24 hours' then raise exception 'Só dá para desfazer nas primeiras 24 horas.'; end if;
 if r.day is not null and r.day < casa_private.house_today(h) then raise exception 'Esse dia já passou.'; end if;
 delete from public.casa_exemptions where redemption_id=r.id;
 if r.exemption_id is not null then delete from public.casa_exemptions where id=r.exemption_id; end if;
 if r.absence_id is not null then delete from public.casa_absences where id=r.absence_id; end if;
 delete from public.casa_redemptions where id=r.id;
 return casa_private.rewards_state(h);
end $$;

-- 3) Manutenções periódicas.
create table if not exists public.casa_maintenance(
 id uuid primary key default gen_random_uuid(),
 household_id uuid not null references public.casa_households(id) on delete cascade,
 title text not null check (length(btrim(title)) between 1 and 80),
 emoji text not null default '🔧' check (length(emoji) between 1 and 16),
 notes text check (notes is null or length(notes)<=1000),
 every_n integer not null check (every_n between 1 and 999),
 unit text not null check (unit in ('dias','semanas','meses')),
 duration_minutes integer not null default 15 check (duration_minutes between 1 and 600),
 fixed_member_id uuid references public.casa_members(id) on delete set null,
 starts_on date not null,
 created_at timestamptz not null default now(),
 deleted_at timestamptz
);
create table if not exists public.casa_maintenance_log(
 id uuid primary key default gen_random_uuid(),
 household_id uuid not null references public.casa_households(id) on delete cascade,
 maintenance_id uuid not null references public.casa_maintenance(id) on delete cascade,
 done_by uuid not null references public.casa_members(id) on delete cascade,
 done_on date not null,
 created_at timestamptz not null default now(),
 unique(maintenance_id, done_on)
);
create index if not exists casa_maintenance_household on public.casa_maintenance(household_id) where deleted_at is null;
create index if not exists casa_maintenance_log_item on public.casa_maintenance_log(maintenance_id, done_on desc);
create index if not exists casa_maintenance_log_member on public.casa_maintenance_log(done_by);
create table if not exists casa_private.maintenance_notified(
 maintenance_id uuid not null references public.casa_maintenance(id) on delete cascade,
 due_on date not null,
 member_id uuid not null,
 created_at timestamptz not null default now(),
 primary key(maintenance_id, due_on)
);
alter table public.casa_maintenance enable row level security;
alter table public.casa_maintenance_log enable row level security;
drop policy if exists house_maintenance on public.casa_maintenance;
create policy house_maintenance on public.casa_maintenance for select to authenticated using (household_id in (select household_id from public.casa_members where user_id=(select auth.uid()) and is_active));
drop policy if exists house_maintenance_log on public.casa_maintenance_log;
create policy house_maintenance_log on public.casa_maintenance_log for select to authenticated using (household_id in (select household_id from public.casa_members where user_id=(select auth.uid()) and is_active));
revoke insert, update, delete on public.casa_maintenance, public.casa_maintenance_log from anon, authenticated;

create or replace function casa_private.maintenance_step(p_unit text, p_n integer)
returns interval language sql immutable set search_path to '' as $$
 select case p_unit when 'meses' then make_interval(months=>p_n) when 'semanas' then make_interval(weeks=>p_n) else make_interval(days=>p_n) end $$;

create or replace function casa_private.maintenance_next(p_item uuid)
returns date language sql stable security definer set search_path to '' as $$
 select coalesce((select (max(l.done_on)+casa_private.maintenance_step(m.unit,m.every_n))::date from public.casa_maintenance_log l where l.maintenance_id=m.id), m.starts_on)
 from public.casa_maintenance m where m.id=p_item $$;

-- Responsável: a pessoa fixa; senão, quem está há mais tempo sem fazer (rodízio), entre quem não está ausente.
create or replace function casa_private.maintenance_owner(p_item uuid, p_day date)
returns uuid language sql stable security definer set search_path to '' as $$
 select coalesce(
  (select f.id from public.casa_maintenance m join public.casa_members f on f.id=m.fixed_member_id and f.is_active where m.id=p_item),
  (select x.id from public.casa_maintenance m join public.casa_members x on x.household_id=m.household_id and x.is_active
    where m.id=p_item and not exists(select 1 from public.casa_absences a where a.member_id=x.id and a.starts_on<=p_day and (a.ends_on is null or a.ends_on>=p_day))
    order by (select max(l.created_at) from public.casa_maintenance_log l where l.maintenance_id=m.id and l.done_by=x.id) asc nulls first, x.created_at, x.id limit 1)) $$;

create or replace function casa_private.maintenance_state(p_household uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
 select jsonb_build_object(
  'items', coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'title',m.title,'emoji',m.emoji,'notes',m.notes,'every_n',m.every_n,'unit',m.unit,
     'duration_minutes',m.duration_minutes,'fixed_member_id',m.fixed_member_id,'starts_on',m.starts_on,
     'next_due',casa_private.maintenance_next(m.id),'owner_id',casa_private.maintenance_owner(m.id,casa_private.house_today(p_household)))
     order by casa_private.maintenance_next(m.id), m.title)
   from public.casa_maintenance m where m.household_id=p_household and m.deleted_at is null),'[]'::jsonb),
  'log', coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'maintenance_id',l.maintenance_id,'done_by',l.done_by,'done_on',l.done_on,'created_at',l.created_at,'title',m.title,'emoji',m.emoji,'duration_minutes',m.duration_minutes) order by l.done_on desc, l.created_at desc)
   from public.casa_maintenance_log l join public.casa_maintenance m on m.id=l.maintenance_id where l.household_id=p_household),'[]'::jsonb)) $$;

create or replace function public.casa_maintenance_state()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household();
begin
 if h is null or casa_private.my_member() is null then raise exception 'Entre em uma casa.'; end if;
 return casa_private.maintenance_state(h);
end $$;

create or replace function public.casa_maintenance_save(p_item jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); v_id uuid:=nullif(p_item->>'id','')::uuid; v_fixed uuid:=nullif(p_item->>'fixed_member_id','')::uuid;
 v_title text:=btrim(coalesce(p_item->>'title','')); v_unit text:=coalesce(p_item->>'unit','dias'); v_n int:=coalesce((p_item->>'every_n')::int,0);
 v_min int:=coalesce((p_item->>'duration_minutes')::int,15); v_start date:=coalesce((p_item->>'starts_on')::date,casa_private.house_today(h));
 v_emoji text:=coalesce(nullif(btrim(p_item->>'emoji'),''),'🔧'); v_notes text:=nullif(btrim(coalesce(p_item->>'notes','')),'');
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 if v_title='' then raise exception 'Dê um nome para a manutenção.'; end if;
 if v_n<1 or v_n>999 then raise exception 'Informe de quanto em quanto tempo (1 a 999).'; end if;
 if v_unit not in ('dias','semanas','meses') then raise exception 'Unidade inválida.'; end if;
 if v_min<1 or v_min>600 then raise exception 'Duração entre 1 e 600 minutos.'; end if;
 if v_fixed is not null and not exists(select 1 from public.casa_members where id=v_fixed and household_id=h and is_active) then raise exception 'Pessoa não encontrada.'; end if;
 if v_id is null then
  insert into public.casa_maintenance(household_id,title,emoji,notes,every_n,unit,duration_minutes,fixed_member_id,starts_on)
  values(h,left(v_title,80),left(v_emoji,16),left(v_notes,1000),v_n,v_unit,v_min,v_fixed,v_start);
 else
  update public.casa_maintenance set title=left(v_title,80),emoji=left(v_emoji,16),notes=left(v_notes,1000),every_n=v_n,unit=v_unit,duration_minutes=v_min,fixed_member_id=v_fixed,starts_on=v_start
  where id=v_id and household_id=h and deleted_at is null;
  if not found then raise exception 'Manutenção não encontrada.'; end if;
 end if;
 return casa_private.maintenance_state(h);
end $$;

create or replace function public.casa_maintenance_delete(p_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household();
begin
 if casa_private.my_member() is null then raise exception 'Entre em uma casa.'; end if;
 update public.casa_maintenance set deleted_at=now() where id=p_id and household_id=h and deleted_at is null;
 return casa_private.maintenance_state(h);
end $$;

create or replace function public.casa_maintenance_done(p_id uuid, p_day date default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); d date;
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 d:=coalesce(p_day,casa_private.house_today(h));
 if d>casa_private.house_today(h) or d<casa_private.house_today(h)-60 then raise exception 'Escolha uma data dos últimos 60 dias.'; end if;
 if not exists(select 1 from public.casa_maintenance where id=p_id and household_id=h and deleted_at is null) then raise exception 'Manutenção não encontrada.'; end if;
 insert into public.casa_maintenance_log(household_id,maintenance_id,done_by,done_on) values(h,p_id,me,d)
 on conflict (maintenance_id,done_on) do nothing;
 if not found then raise exception 'Já está marcada como feita nesse dia.'; end if;
 return casa_private.maintenance_state(h);
end $$;

create or replace function public.casa_maintenance_undo(p_log uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member();
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 delete from public.casa_maintenance_log where id=p_log and household_id=h and done_by=me and created_at>now()-interval '7 days';
 if not found then raise exception 'Só quem fez pode desfazer, em até 7 dias.'; end if;
 return casa_private.maintenance_state(h);
end $$;

-- Lembrete por notificação: uma vez quando vence, para o responsável.
create or replace function public.casa_maintenance_due()
returns jsonb language sql stable security definer set search_path to '' as $$
 select coalesce(jsonb_agg(jsonb_build_object('maintenance_id',x.id,'due_on',x.due,'title',x.title,'emoji',x.emoji,'household_id',x.household_id,'house_name',x.house_name,
   'member_id',x.owner,'subscriptions',(select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'endpoint',s.endpoint,'p256dh',s.p256dh,'auth',s.auth)),'[]'::jsonb)
     from public.casa_push_subscriptions s where s.member_id=x.owner))),'[]'::jsonb)
 from (select m.id,m.title,m.emoji,m.household_id,h.name house_name,casa_private.maintenance_next(m.id) due,
         casa_private.maintenance_owner(m.id,(now() at time zone h.timezone)::date) owner, (now() at time zone h.timezone) local_now
       from public.casa_maintenance m join public.casa_households h on h.id=m.household_id where m.deleted_at is null) x
 where x.due<=x.local_now::date and x.owner is not null and x.local_now::time>='09:00' and x.local_now::time<'21:00'
   and not exists(select 1 from casa_private.maintenance_notified n where n.maintenance_id=x.id and n.due_on=x.due) $$;

create or replace function public.casa_maintenance_mark_notified(p_item uuid, p_due date, p_member uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
 insert into casa_private.maintenance_notified(maintenance_id,due_on,member_id) values(p_item,p_due,p_member) on conflict do nothing;
 return found;
end $$;

-- Pontos: manutenções contam como tarefas (1 ponto a cada 10 minutos).
create or replace function casa_private.member_points(p_member uuid)
returns integer language sql stable security definer set search_path to '' as $$
 select coalesce((select sum(least(10,greatest(1,round(coalesce(t.duration_minutes,10)/10.0)))::integer
                    + case when c.original_member_id is not null and c.original_member_id<>c.completed_by then 1 else 0 end)
                  from public.casa_completions c left join public.casa_tasks t on t.id=c.task_id
                  where c.completed_by=p_member),0)
      + coalesce((select sum(2 + case when a.done_at-a.created_at<=interval '60 minutes' then 1 else 0 end)
                  from public.casa_alerts a where a.done_by=p_member),0)
      + coalesce((select sum(casa_private.task_points(m.duration_minutes)) from public.casa_maintenance_log l join public.casa_maintenance m on m.id=l.maintenance_id where l.done_by=p_member),0)::integer
      + coalesce((select sum(points) from public.casa_bonuses b where b.member_id=p_member),0)::integer $$;

-- 4) Sem prêmio em dinheiro: para de apurar o mês; histórico de lixo completo para as medalhas.
create or replace function casa_private.rewards_state(p_household uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
 select jsonb_build_object(
  'rewards', coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'name',r.name,'cost',r.cost) order by r.cost, r.name) from public.casa_rewards r where r.household_id=p_household and r.deleted_at is null),'[]'::jsonb),
  'redemptions', coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'member_id',x.member_id,'reward_name',x.reward_name,'cost',x.cost,'created_at',x.created_at,'kind',x.kind,'day',x.day,'task_id',x.task_id) order by x.created_at desc)
                  from public.casa_redemptions x where x.household_id=p_household),'[]'::jsonb),
  'exemptions', coalesce((select jsonb_agg(jsonb_build_object('member_id',e.member_id,'task_id',e.task_id,'day',e.day,'paid',e.paid,'created_at',e.created_at))
                  from public.casa_exemptions e where e.household_id=p_household and e.day>=current_date-60),'[]'::jsonb),
  'trash', coalesce((select jsonb_agg(jsonb_build_array(a.done_by,a.kind,a.created_at,a.done_at,a.reported_by))
                  from public.casa_alerts a where a.household_id=p_household and a.done_at is not null),'[]'::jsonb),
  'earned', coalesce((select jsonb_object_agg(m.id, casa_private.member_points(m.id)) from public.casa_members m where m.household_id=p_household),'{}'::jsonb)) $$;

create or replace function public.casa_rewards_state()
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household();
begin
 if h is null or casa_private.my_member() is null then raise exception 'Entre em uma casa.'; end if;
 insert into public.casa_house_settings(household_id,rewards_seeded) values(h,true) on conflict do nothing;
 return casa_private.rewards_state(h);
end $$;

revoke all on function public.casa_task_pass(uuid,date), public.casa_task_pass_undo(uuid,date), public.casa_maintenance_state(), public.casa_maintenance_save(jsonb),
 public.casa_maintenance_delete(uuid), public.casa_maintenance_done(uuid,date), public.casa_maintenance_undo(uuid),
 public.casa_maintenance_due(), public.casa_maintenance_mark_notified(uuid,date,uuid) from public, anon;
grant execute on function public.casa_task_pass(uuid,date), public.casa_task_pass_undo(uuid,date), public.casa_maintenance_state(), public.casa_maintenance_save(jsonb),
 public.casa_maintenance_delete(uuid), public.casa_maintenance_done(uuid,date), public.casa_maintenance_undo(uuid) to authenticated;
grant execute on function public.casa_maintenance_due(), public.casa_maintenance_mark_notified(uuid,date,uuid) to service_role;

-- 5) Isenções e "Hoje não dá" não mexem no equilíbrio inicial do dia: só a tarefa passada muda de mão.
do $do$
declare def text; needle text:=' and not casa_private.is_exempt(m.id,rec.id,work_date)'; n int;
begin
 select pg_get_functiondef('casa_private.assignments(uuid,date)'::regprocedure) into def;
 n:=(length(def)-length(replace(def,needle,'')))/length(needle);
 if n=2 then
  def:=overlay(def placing '' from position(needle in def) for length(needle));
  execute def;
 elsif n<>1 then raise exception 'unexpected count %',n;
 end if;
end $do$;

-- 6) Manutenções não dão pontos (decisão de 2026-12-10).
create or replace function casa_private.member_points(p_member uuid)
returns integer language sql stable security definer set search_path to '' as $$
 select coalesce((select sum(least(10,greatest(1,round(coalesce(t.duration_minutes,10)/10.0)))::integer
                    + case when c.original_member_id is not null and c.original_member_id<>c.completed_by then 1 else 0 end)
                  from public.casa_completions c left join public.casa_tasks t on t.id=c.task_id
                  where c.completed_by=p_member),0)
      + coalesce((select sum(2 + case when a.done_at-a.created_at<=interval '60 minutes' then 1 else 0 end)
                  from public.casa_alerts a where a.done_by=p_member),0)
      + coalesce((select sum(points) from public.casa_bonuses b where b.member_id=p_member),0)::integer $$;
