-- Manutenções com categoria (casa, carro, moto), aviso prévio de compra e adiamento;
-- tarefas podem ser adiadas para um dia escolhido.

alter table public.casa_maintenance add column if not exists category text not null default 'casa';
alter table public.casa_maintenance drop constraint if exists casa_maintenance_category_check;
alter table public.casa_maintenance add constraint casa_maintenance_category_check check (category in ('casa','carro','moto','outros'));
alter table public.casa_maintenance add column if not exists buy_item text check (buy_item is null or length(buy_item)<=120);
alter table public.casa_maintenance add column if not exists buy_days integer check (buy_days is null or buy_days between 1 and 60);
alter table public.casa_maintenance add column if not exists snooze_until date;

create table if not exists public.casa_maintenance_purchases(
 maintenance_id uuid not null references public.casa_maintenance(id) on delete cascade,
 household_id uuid not null references public.casa_households(id) on delete cascade,
 due_on date not null,
 done_by uuid not null references public.casa_members(id) on delete cascade,
 created_at timestamptz not null default now(),
 primary key(maintenance_id, due_on)
);
alter table public.casa_maintenance_purchases enable row level security;
drop policy if exists house_maintenance_purchases on public.casa_maintenance_purchases;
create policy house_maintenance_purchases on public.casa_maintenance_purchases for select to authenticated using (household_id in (select household_id from public.casa_members where user_id=(select auth.uid()) and is_active));
revoke insert, update, delete on public.casa_maintenance_purchases from anon, authenticated;

alter table casa_private.maintenance_notified add column if not exists kind text not null default 'due';
alter table casa_private.maintenance_notified drop constraint if exists maintenance_notified_pkey;
alter table casa_private.maintenance_notified add primary key (maintenance_id, due_on, kind);

-- Data efetiva: o vencimento, ou o dia para o qual foi adiada.
create or replace function casa_private.maintenance_effective(p_item uuid)
returns date language sql stable security definer set search_path to '' as $$
 select greatest(casa_private.maintenance_next(m.id), coalesce(m.snooze_until, casa_private.maintenance_next(m.id)))
 from public.casa_maintenance m where m.id=p_item $$;

create or replace function casa_private.maintenance_state(p_household uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
 select jsonb_build_object(
  'items', coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'title',m.title,'emoji',m.emoji,'notes',m.notes,'every_n',m.every_n,'unit',m.unit,
     'duration_minutes',m.duration_minutes,'fixed_member_id',m.fixed_member_id,'starts_on',m.starts_on,'category',m.category,
     'buy_item',m.buy_item,'buy_days',m.buy_days,'snooze_until',m.snooze_until,
     'next_due',casa_private.maintenance_next(m.id),'owner_id',casa_private.maintenance_owner(m.id,casa_private.house_today(p_household)))
     order by casa_private.maintenance_next(m.id), m.title)
   from public.casa_maintenance m where m.household_id=p_household and m.deleted_at is null),'[]'::jsonb),
  'log', coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'maintenance_id',l.maintenance_id,'done_by',l.done_by,'done_on',l.done_on,'created_at',l.created_at,'title',m.title,'emoji',m.emoji,'duration_minutes',m.duration_minutes) order by l.done_on desc, l.created_at desc)
   from public.casa_maintenance_log l join public.casa_maintenance m on m.id=l.maintenance_id where l.household_id=p_household),'[]'::jsonb),
  'purchases', coalesce((select jsonb_agg(jsonb_build_object('maintenance_id',x.maintenance_id,'due_on',x.due_on,'done_by',x.done_by,'created_at',x.created_at))
   from public.casa_maintenance_purchases x where x.household_id=p_household and x.due_on>=casa_private.house_today(p_household)-120),'[]'::jsonb)) $$;

create or replace function public.casa_maintenance_save(p_item jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); v_id uuid:=nullif(p_item->>'id','')::uuid; v_fixed uuid:=nullif(p_item->>'fixed_member_id','')::uuid;
 v_title text:=btrim(coalesce(p_item->>'title','')); v_unit text:=coalesce(p_item->>'unit','dias'); v_n int:=coalesce((p_item->>'every_n')::int,0);
 v_min int:=coalesce((p_item->>'duration_minutes')::int,15); v_start date:=coalesce((p_item->>'starts_on')::date,casa_private.house_today(h));
 v_emoji text:=coalesce(nullif(btrim(p_item->>'emoji'),''),'🔧'); v_notes text:=nullif(btrim(coalesce(p_item->>'notes','')),'');
 v_cat text:=coalesce(nullif(p_item->>'category',''),'casa'); v_buy text:=nullif(btrim(coalesce(p_item->>'buy_item','')),''); v_days int:=nullif(p_item->>'buy_days','')::int;
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 if v_title='' then raise exception 'Dê um nome para a manutenção.'; end if;
 if v_n<1 or v_n>999 then raise exception 'Informe de quanto em quanto tempo (1 a 999).'; end if;
 if v_unit not in ('dias','semanas','meses') then raise exception 'Unidade inválida.'; end if;
 if v_cat not in ('casa','carro','moto','outros') then raise exception 'Categoria inválida.'; end if;
 if v_min<1 or v_min>600 then v_min:=15; end if;
 if v_buy is null then v_days:=null; elsif v_days is null or v_days<1 or v_days>60 then raise exception 'Avise de 1 a 60 dias antes.'; end if;
 if v_fixed is not null and not exists(select 1 from public.casa_members where id=v_fixed and household_id=h and is_active) then raise exception 'Pessoa não encontrada.'; end if;
 if v_id is null then
  insert into public.casa_maintenance(household_id,title,emoji,notes,every_n,unit,duration_minutes,fixed_member_id,starts_on,category,buy_item,buy_days)
  values(h,left(v_title,80),left(v_emoji,16),left(v_notes,1000),v_n,v_unit,v_min,v_fixed,v_start,v_cat,left(v_buy,120),v_days);
 else
  update public.casa_maintenance set title=left(v_title,80),emoji=left(v_emoji,16),notes=left(v_notes,1000),every_n=v_n,unit=v_unit,duration_minutes=v_min,
   fixed_member_id=v_fixed,starts_on=v_start,category=v_cat,buy_item=left(v_buy,120),buy_days=v_days
  where id=v_id and household_id=h and deleted_at is null;
  if not found then raise exception 'Manutenção não encontrada.'; end if;
 end if;
 return casa_private.maintenance_state(h);
end $$;

-- Feita: o adiamento deixa de valer.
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
 update public.casa_maintenance set snooze_until=null where id=p_id;
 return casa_private.maintenance_state(h);
end $$;

create or replace function public.casa_maintenance_snooze(p_id uuid, p_day date)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); t date;
begin
 if casa_private.my_member() is null then raise exception 'Entre em uma casa.'; end if;
 t:=casa_private.house_today(h);
 if p_day is not null and (p_day<=t or p_day>t+365) then raise exception 'Escolha um dia a partir de amanhã.'; end if;
 update public.casa_maintenance set snooze_until=p_day where id=p_id and household_id=h and deleted_at is null;
 if not found then raise exception 'Manutenção não encontrada.'; end if;
 return casa_private.maintenance_state(h);
end $$;

create or replace function public.casa_maintenance_bought(p_id uuid, p_due date, p_undo boolean default false)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member();
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 if not exists(select 1 from public.casa_maintenance where id=p_id and household_id=h and deleted_at is null) then raise exception 'Manutenção não encontrada.'; end if;
 if p_undo then delete from public.casa_maintenance_purchases where maintenance_id=p_id and due_on=p_due;
 else insert into public.casa_maintenance_purchases(maintenance_id,household_id,due_on,done_by) values(p_id,h,p_due,me) on conflict do nothing;
 end if;
 return casa_private.maintenance_state(h);
end $$;

-- Lembretes: vencimento (ou adiamento) e aviso de compra.
create or replace function public.casa_maintenance_due()
returns jsonb language sql stable security definer set search_path to '' as $$
 select coalesce(jsonb_agg(jsonb_build_object('maintenance_id',x.id,'due_on',x.key_day,'kind',x.kind,'title',x.title,'emoji',x.emoji,'buy_item',x.buy_item,'next_due',x.due,
   'household_id',x.household_id,'house_name',x.house_name,'member_id',x.owner,
   'subscriptions',(select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'endpoint',s.endpoint,'p256dh',s.p256dh,'auth',s.auth)),'[]'::jsonb)
     from public.casa_push_subscriptions s where s.member_id=x.owner))),'[]'::jsonb)
 from (
  select b.*, 'due'::text kind, b.eff key_day from (
   select m.id,m.title,m.emoji,m.buy_item,m.buy_days,m.household_id,h.name house_name,casa_private.maintenance_next(m.id) due,casa_private.maintenance_effective(m.id) eff,
          casa_private.maintenance_owner(m.id,(now() at time zone h.timezone)::date) owner,(now() at time zone h.timezone) local_now
   from public.casa_maintenance m join public.casa_households h on h.id=m.household_id where m.deleted_at is null) b
  where b.eff<=b.local_now::date
  union all
  select b.*, 'buy'::text, b.due from (
   select m.id,m.title,m.emoji,m.buy_item,m.buy_days,m.household_id,h.name house_name,casa_private.maintenance_next(m.id) due,casa_private.maintenance_effective(m.id) eff,
          casa_private.maintenance_owner(m.id,(now() at time zone h.timezone)::date) owner,(now() at time zone h.timezone) local_now
   from public.casa_maintenance m join public.casa_households h on h.id=m.household_id where m.deleted_at is null and m.buy_item is not null and m.buy_days is not null) b
  where b.local_now::date>=b.due-b.buy_days and b.local_now::date<b.eff
    and not exists(select 1 from public.casa_maintenance_purchases p where p.maintenance_id=b.id and p.due_on=b.due)
 ) x
 where x.owner is not null and x.local_now::time>='09:00' and x.local_now::time<'21:00'
   and not exists(select 1 from casa_private.maintenance_notified n where n.maintenance_id=x.id and n.due_on=x.key_day and n.kind=x.kind) $$;

drop function if exists public.casa_maintenance_mark_notified(uuid,date,uuid);
create or replace function public.casa_maintenance_mark_notified(p_item uuid, p_due date, p_member uuid, p_kind text default 'due')
returns boolean language plpgsql security definer set search_path to '' as $$
begin
 insert into casa_private.maintenance_notified(maintenance_id,due_on,member_id,kind) values(p_item,p_due,p_member,coalesce(p_kind,'due')) on conflict do nothing;
 return found;
end $$;

-- Adiar uma tarefa (a ocorrência continua sendo a do dia original; só aparece no novo dia).
create table if not exists public.casa_postponements(
 id uuid primary key default gen_random_uuid(),
 household_id uuid not null references public.casa_households(id) on delete cascade,
 task_id uuid not null references public.casa_tasks(id) on delete cascade,
 member_id uuid not null references public.casa_members(id) on delete cascade,
 from_day date not null,
 to_day date not null,
 created_at timestamptz not null default now(),
 unique(task_id, from_day),
 check (to_day>from_day)
);
create index if not exists casa_postponements_to on public.casa_postponements(household_id, to_day);
alter table public.casa_postponements enable row level security;
drop policy if exists house_postponements on public.casa_postponements;
create policy house_postponements on public.casa_postponements for select to authenticated using (household_id in (select household_id from public.casa_members where user_id=(select auth.uid()) and is_active));
revoke insert, update, delete on public.casa_postponements from anon, authenticated;

create or replace function public.casa_task_postpone(p_task uuid, p_from date, p_to date)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); t date;
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 t:=casa_private.house_today(h);
 if p_from<t-14 or p_from>t+30 then raise exception 'Só dá para adiar tarefas recentes.'; end if;
 if p_to<=p_from or p_to<t or p_to>p_from+60 then raise exception 'Escolha um dia depois da data da tarefa (até 60 dias).'; end if;
 if not exists(select 1 from public.casa_tasks where id=p_task and household_id=h and deleted_at is null) then raise exception 'Tarefa não encontrada.'; end if;
 if exists(select 1 from public.casa_completions c where c.task_id=p_task and c.occurrence_date=p_from) then raise exception 'Essa tarefa já foi feita.'; end if;
 if not exists(select 1 from casa_private.assignments(h,p_from) a where a.task_id=p_task and a.effective_member_id=me) then raise exception 'Essa tarefa não é sua nesse dia.'; end if;
 insert into public.casa_postponements(household_id,task_id,member_id,from_day,to_day) values(h,p_task,me,p_from,p_to)
 on conflict (task_id,from_day) do update set to_day=excluded.to_day, member_id=excluded.member_id, created_at=now();
 return casa_private.rewards_state(h);
end $$;

create or replace function public.casa_task_postpone_undo(p_task uuid, p_from date)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member();
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 delete from public.casa_postponements where task_id=p_task and from_day=p_from and household_id=h and member_id=me;
 return casa_private.rewards_state(h);
end $$;

do $do$
declare def text;
begin
 select pg_get_functiondef('casa_private.rewards_state(uuid)'::regprocedure) into def;
 if position('''postponements''' in def)=0 then
  def:=replace(def,'''earned'', coalesce(','''postponements'', coalesce((select jsonb_agg(jsonb_build_object(''task_id'',p.task_id,''member_id'',p.member_id,''from_day'',p.from_day,''to_day'',p.to_day))
                  from public.casa_postponements p where p.household_id=p_household and p.to_day>=current_date-30),''[]''::jsonb),
  ''earned'', coalesce(');
  if position('''postponements''' in def)=0 then raise exception 'rewards_state patch failed'; end if;
  execute def;
 end if;
end $do$;

-- Lembrete das tarefas: tarefa adiada não avisa no dia original, e avisa no novo dia.
create or replace function public.casa_push_due()
returns jsonb language sql stable security definer set search_path to '' as $$
 with dates as(select h.id,(now() at time zone h.timezone)::date as day,(now() at time zone h.timezone)::time as local_time from public.casa_households h),
 candidates as(
 select s.id as subscription_id,s.endpoint,s.p256dh,s.auth,t.id as task_id,t.title,t.emoji,d.day as occurrence_date,null::uuid as control_id,d.id as household_id
 from dates d cross join lateral casa_private.assignments(d.id,d.day) a
 join public.casa_tasks t on t.id=a.task_id and t.active
 join public.casa_members recipient on recipient.id=a.effective_member_id and recipient.is_active join public.casa_members subscriber on subscriber.user_id=recipient.user_id and subscriber.is_active join public.casa_push_subscriptions s on s.member_id=subscriber.id
 where t.due_time<=d.local_time and t.due_time>=d.local_time-interval '15 minutes'
 and not exists(select 1 from public.casa_completions c where c.task_id=t.id and c.occurrence_date=d.day)
 and not exists(select 1 from public.casa_postponements p where p.task_id=t.id and p.from_day=d.day)
 union all
 select s.id,s.endpoint,s.p256dh,s.auth,t.id,t.title,t.emoji,p.from_day,null::uuid,d.id
 from dates d join public.casa_postponements p on p.household_id=d.id and p.to_day=d.day
 join public.casa_tasks t on t.id=p.task_id and t.active
 join public.casa_members recipient on recipient.id=p.member_id and recipient.is_active join public.casa_members subscriber on subscriber.user_id=recipient.user_id and subscriber.is_active join public.casa_push_subscriptions s on s.member_id=subscriber.id
 where t.due_time<=d.local_time and t.due_time>=d.local_time-interval '15 minutes'
 and not exists(select 1 from public.casa_completions c where c.task_id=t.id and c.occurrence_date=p.from_day)
 union all
 select s.id,s.endpoint,s.p256dh,s.auth,t.id,t.title,t.emoji,d.day,g.id,d.id
 from dates d join public.casa_pair_controls g on g.household_id=d.id
 cross join lateral casa_private.pair_assignments(g.id,d.day)a
 join public.casa_pair_tasks t on t.id=a.task_id and t.active
 join public.casa_members recipient on recipient.id=a.effective_member_id and recipient.is_active join public.casa_members subscriber on subscriber.user_id=recipient.user_id and subscriber.is_active join public.casa_push_subscriptions s on s.member_id=subscriber.id
 where t.due_time<=d.local_time and t.due_time>=d.local_time-interval '15 minutes'
 and not exists(select 1 from public.casa_pair_completions c where c.task_id=t.id and c.occurrence_date=d.day)
 ),pending as(
 select c.* from candidates c where not exists(select 1 from casa_private.push_deliveries l where l.subscription_id=c.subscription_id and l.task_id=c.task_id and l.occurrence_date=c.occurrence_date and(l.sent_at is not null or l.attempts>=3 or l.claimed_at>now()-interval '2 minutes'))
 order by c.occurrence_date,c.task_id limit 100)
 select coalesce(jsonb_agg(pending),'[]'::jsonb)from pending $$;

revoke all on function public.casa_maintenance_snooze(uuid,date), public.casa_maintenance_bought(uuid,date,boolean), public.casa_task_postpone(uuid,date,date), public.casa_task_postpone_undo(uuid,date),
 public.casa_maintenance_mark_notified(uuid,date,uuid,text) from public, anon;
grant execute on function public.casa_maintenance_snooze(uuid,date), public.casa_maintenance_bought(uuid,date,boolean), public.casa_task_postpone(uuid,date,date), public.casa_task_postpone_undo(uuid,date) to authenticated;
grant execute on function public.casa_maintenance_mark_notified(uuid,date,uuid,text) to service_role;
