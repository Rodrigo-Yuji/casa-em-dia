-- Recursos trazidos do protótipo:
-- 1) Escala semanal de cada morador (em casa / home office / trabalho fora com horário) e exceções por data
--    ("neste domingo trabalho", "nesta terça estou de folga"), para escalas que mudam toda semana.
--    Quem está fora no horário de uma tarefa é pulado naquela ocorrência, como numa ausência (sem dívida),
--    e o aviso de lixo só escolhe quem está em casa naquele momento.
-- 2) Prêmios trocados por pontos e prêmio coletivo da casa. Os pontos são calculados no aplicativo a partir
--    das conclusões (minutos da tarefa) e dos avisos de lixo atendidos.

create table public.casa_member_schedules (
 member_id uuid primary key references public.casa_members(id) on delete cascade,
 household_id uuid not null references public.casa_households(id) on delete cascade,
 days jsonb not null,
 updated_at timestamptz not null default now()
);
create table public.casa_schedule_overrides (
 member_id uuid not null references public.casa_members(id) on delete cascade,
 household_id uuid not null references public.casa_households(id) on delete cascade,
 day date not null,
 mode text not null check (mode in ('casa','home','fora')),
 from_time time, to_time time,
 check (mode<>'fora' or (from_time is not null and to_time is not null and from_time<to_time)),
 primary key (member_id, day)
);
alter table public.casa_schedule_overrides enable row level security;
revoke all on public.casa_schedule_overrides from anon, authenticated;
create policy house_overrides on public.casa_schedule_overrides for select to authenticated
 using (household_id in (select household_id from public.casa_members where user_id=(select auth.uid()) and is_active));
grant select on public.casa_schedule_overrides to authenticated;
alter table public.casa_member_schedules enable row level security;
revoke all on public.casa_member_schedules from anon, authenticated;
create policy house_schedules on public.casa_member_schedules for select to authenticated
 using (household_id in (select household_id from public.casa_members where user_id=(select auth.uid()) and is_active));
grant select on public.casa_member_schedules to authenticated;

-- Está em casa nesse dia e horário? A exceção da data vale primeiro; depois a escala da semana; sem nada = em casa.
create function casa_private.member_home(p_member uuid, p_date date, p_time time) returns boolean
language sql stable security definer set search_path='' as $$
 select coalesce(
  (select not (o.mode='fora' and p_time>=o.from_time and p_time<o.to_time)
     from public.casa_schedule_overrides o where o.member_id=p_member and o.day=p_date),
  (select not ((s.days->extract(dow from p_date)::int->>'mode')='fora'
        and p_time >= (s.days->extract(dow from p_date)::int->>'from')::time
        and p_time <  (s.days->extract(dow from p_date)::int->>'to')::time)
     from public.casa_member_schedules s where s.member_id=p_member),
  true)
$$;

-- Inclui a escala no rodízio da casa e dos controles privados (mesmo tratamento das ausências).
do $$
declare def text; original text; n int;
begin
 select pg_get_functiondef('casa_private.assignments(uuid,date)'::regprocedure) into original;
 n := (length(original) - length(replace(original,
  'and m.is_active and not exists(select 1 from public.casa_absences a where a.member_id=m.id and a.starts_on<=work_date and (a.ends_on is null or a.ends_on>=work_date))',''))) /
  length('and m.is_active and not exists(select 1 from public.casa_absences a where a.member_id=m.id and a.starts_on<=work_date and (a.ends_on is null or a.ends_on>=work_date))');
 if n<>2 then raise exception 'assignments: esperado 2 trechos de ausência, achado %', n; end if;
 def := replace(original,
  'and m.is_active and not exists(select 1 from public.casa_absences a where a.member_id=m.id and a.starts_on<=work_date and (a.ends_on is null or a.ends_on>=work_date))',
  'and m.is_active and not exists(select 1 from public.casa_absences a where a.member_id=m.id and a.starts_on<=work_date and (a.ends_on is null or a.ends_on>=work_date)) and casa_private.member_home(m.id,work_date,rec.due_time)');
 def := replace(def,
  'else exists(select 1 from public.casa_absences a where a.member_id=rec.assignee_id and a.starts_on<=work_date and (a.ends_on is null or a.ends_on>=work_date)) end;',
  'else exists(select 1 from public.casa_absences a where a.member_id=rec.assignee_id and a.starts_on<=work_date and (a.ends_on is null or a.ends_on>=work_date)) or (rec.assignee_id is not null and not casa_private.member_home(rec.assignee_id,work_date,rec.due_time)) end;');
 execute def;

 select pg_get_functiondef('casa_private.pair_assignments(uuid,date)'::regprocedure) into original;
 n := (length(original) - length(replace(original,
  'and m.is_active and not exists(select 1 from public.casa_pair_absences a where a.control_id=p_control and a.member_id=m.id and a.starts_on<=work_date and (a.ends_on is null or a.ends_on>=work_date))',''))) /
  length('and m.is_active and not exists(select 1 from public.casa_pair_absences a where a.control_id=p_control and a.member_id=m.id and a.starts_on<=work_date and (a.ends_on is null or a.ends_on>=work_date))');
 if n<>2 then raise exception 'pair_assignments: esperado 2 trechos de ausência, achado %', n; end if;
 def := replace(original,
  'and m.is_active and not exists(select 1 from public.casa_pair_absences a where a.control_id=p_control and a.member_id=m.id and a.starts_on<=work_date and (a.ends_on is null or a.ends_on>=work_date))',
  'and m.is_active and not exists(select 1 from public.casa_pair_absences a where a.control_id=p_control and a.member_id=m.id and a.starts_on<=work_date and (a.ends_on is null or a.ends_on>=work_date)) and casa_private.member_home(m.id,work_date,rec.due_time)');
 execute def;
end $$;

-- Aviso de lixo: só quem está em casa agora (escala + ausências).
create or replace function casa_private.alert_pick(p_household uuid, p_kind text, p_exclude uuid default null) returns uuid
language sql stable security definer set search_path='' as $$
 with h as (select (now() at time zone timezone)::date as day, (now() at time zone timezone)::time as t from public.casa_households where id=p_household),
 last_doer as (select done_by from public.casa_alerts where household_id=p_household and kind=p_kind and done_at is not null order by done_at desc limit 1),
 cand as (
  select m.id,
   (select count(*) from public.casa_alerts a where a.household_id=p_household and a.kind=p_kind and a.done_by=m.id and a.done_at>now()-interval '30 days') as cnt
  from public.casa_members m, h
  where m.household_id=p_household and m.is_active and m.id is distinct from p_exclude
   and not exists(select 1 from public.casa_absences b where b.member_id=m.id and b.starts_on<=h.day and (b.ends_on is null or b.ends_on>=h.day))
   and casa_private.member_home(m.id, h.day, h.t)
 )
 select id from cand order by cnt, (id = (select done_by from last_doer)) nulls first, random() limit 1
$$;

create function public.casa_schedules() returns jsonb language sql stable security definer set search_path='' as $$
 with h as (select public.casa_my_household() id),
 ids as (select member_id from public.casa_member_schedules, h where household_id=h.id
         union select member_id from public.casa_schedule_overrides, h where household_id=h.id)
 select coalesce(jsonb_object_agg(ids.member_id, jsonb_build_object(
   'days',(select s.days from public.casa_member_schedules s where s.member_id=ids.member_id),
   'overrides',coalesce((select jsonb_object_agg(o.day, jsonb_build_object('mode',o.mode,'from',to_char(o.from_time,'HH24:MI'),'to',to_char(o.to_time,'HH24:MI')))
      from public.casa_schedule_overrides o where o.member_id=ids.member_id and o.day>=current_date-7),'{}'::jsonb))),'{}'::jsonb)
 from ids
$$;

create function casa_private.can_edit_schedule(p_member uuid) returns uuid language plpgsql stable security definer set search_path='' as $$
declare h uuid:=public.casa_my_household(); target public.casa_members; owner uuid;
begin
 select * into target from public.casa_members where id=p_member and household_id=h and is_active;
 if target.id is null then raise exception 'Morador não encontrado nesta casa.'; end if;
 select owner_id into owner from public.casa_households where id=h;
 if not (target.user_id=auth.uid() or target.user_id is null or owner=auth.uid()) then
  raise exception 'Cada pessoa edita a própria escala (ou o responsável da casa).'; end if;
 return h;
end $$;

-- Exceção de um dia: p_mode nulo remove a exceção (volta à escala da semana).
create function public.casa_schedule_override(p_member uuid, p_day date, p_mode text, p_from text default null, p_to text default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare h uuid:=casa_private.can_edit_schedule(p_member); today date;
begin
 select (now() at time zone timezone)::date into today from public.casa_households where id=h;
 if p_day < today-1 or p_day > today+120 then raise exception 'Escolha uma data entre ontem e os próximos 4 meses.'; end if;
 if p_mode is null then delete from public.casa_schedule_overrides where member_id=p_member and day=p_day; return public.casa_schedules(); end if;
 if p_mode not in ('casa','home','fora') then raise exception 'Opção inválida.'; end if;
 if p_mode='fora' and not (p_from ~ '^\d\d:\d\d$' and p_to ~ '^\d\d:\d\d$' and p_from<p_to) then raise exception 'Informe o horário de saída e de volta.'; end if;
 insert into public.casa_schedule_overrides(member_id,household_id,day,mode,from_time,to_time)
 values(p_member,h,p_day,p_mode,case when p_mode='fora' then p_from::time end,case when p_mode='fora' then p_to::time end)
 on conflict (member_id,day) do update set mode=excluded.mode, from_time=excluded.from_time, to_time=excluded.to_time;
 return public.casa_schedules();
end $$;

-- Edita a escala: a própria, um perfil sem conta vinculada, ou qualquer um se for o responsável da casa.
create function public.casa_schedule_save(p_member uuid, p_days jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare h uuid:=casa_private.can_edit_schedule(p_member); e jsonb; i int;
begin
 if p_days is null then delete from public.casa_member_schedules where member_id=p_member; return public.casa_schedules(); end if;
 if jsonb_typeof(p_days)<>'array' or jsonb_array_length(p_days)<>7 then raise exception 'Escala inválida.'; end if;
 for i in 0..6 loop
  e := p_days->i;
  if (e->>'mode') not in ('casa','home','fora') then raise exception 'Escala inválida.'; end if;
  if e->>'mode'='fora' and not ((e->>'from') ~ '^\d\d:\d\d$' and (e->>'to') ~ '^\d\d:\d\d$' and (e->>'from')<(e->>'to')) then
   raise exception 'Informe o horário de saída e de volta (a volta depois da saída).'; end if;
 end loop;
 insert into public.casa_member_schedules(member_id,household_id,days,updated_at) values(p_member,h,p_days,now())
 on conflict (member_id) do update set days=excluded.days, updated_at=now();
 return public.casa_schedules();
end $$;

-- Prêmios
create table public.casa_rewards (
 id uuid primary key default gen_random_uuid(),
 household_id uuid not null references public.casa_households(id) on delete cascade,
 name text not null check (length(trim(name)) between 1 and 80),
 cost integer not null check (cost between 1 and 10000),
 created_at timestamptz not null default now(),
 deleted_at timestamptz
);
create table public.casa_redemptions (
 id uuid primary key default gen_random_uuid(),
 household_id uuid not null references public.casa_households(id) on delete cascade,
 member_id uuid not null references public.casa_members(id),
 reward_name text not null,
 cost integer not null,
 created_at timestamptz not null default now()
);
create table public.casa_house_settings (
 household_id uuid primary key references public.casa_households(id) on delete cascade,
 house_reward text not null default 'Delivery especial no domingo, escolhido por quem fez mais pontos 🍕' check (length(house_reward)<=160),
 rewards_seeded boolean not null default false
);
create index casa_rewards_house on public.casa_rewards(household_id);
create index casa_redemptions_house on public.casa_redemptions(household_id, created_at desc);
alter table public.casa_rewards enable row level security;
alter table public.casa_redemptions enable row level security;
alter table public.casa_house_settings enable row level security;
revoke all on public.casa_rewards, public.casa_redemptions, public.casa_house_settings from anon, authenticated;
create policy house_rewards on public.casa_rewards for select to authenticated
 using (household_id in (select household_id from public.casa_members where user_id=(select auth.uid()) and is_active));
create policy house_redemptions on public.casa_redemptions for select to authenticated
 using (household_id in (select household_id from public.casa_members where user_id=(select auth.uid()) and is_active));
create policy house_settings on public.casa_house_settings for select to authenticated
 using (household_id in (select household_id from public.casa_members where user_id=(select auth.uid()) and is_active));
grant select on public.casa_rewards, public.casa_redemptions, public.casa_house_settings to authenticated;

create function casa_private.rewards_state(p_household uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object(
  'house_reward', coalesce((select house_reward from public.casa_house_settings where household_id=p_household),'Delivery especial no domingo, escolhido por quem fez mais pontos 🍕'),
  'rewards', coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'name',r.name,'cost',r.cost) order by r.cost, r.name) from public.casa_rewards r where r.household_id=p_household and r.deleted_at is null),'[]'::jsonb),
  'redemptions', coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'member_id',x.member_id,'reward_name',x.reward_name,'cost',x.cost,'created_at',x.created_at) order by x.created_at desc)
                  from public.casa_redemptions x where x.household_id=p_household),'[]'::jsonb))
$$;

-- Na primeira abertura, cria a lista inicial de prêmios (a mesma do protótipo).
create function public.casa_rewards_state() returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household();
begin
 if h is null or casa_private.my_member() is null then raise exception 'Entre em uma casa.'; end if;
 insert into public.casa_house_settings(household_id) values(h) on conflict do nothing;
 if not (select rewards_seeded from public.casa_house_settings where household_id=h) then
  insert into public.casa_rewards(household_id,name,cost) values
   (h,'Escolher o filme ou a série da noite',15),
   (h,'Passar uma tarefa sua para outra pessoa',25),
   (h,'Alguém faz sua sobremesa favorita',30),
   (h,'Café da manhã na cama',40),
   (h,'Escolher o delivery do fim de semana',50);
  update public.casa_house_settings set rewards_seeded=true where household_id=h;
 end if;
 return casa_private.rewards_state(h);
end $$;

create function public.casa_reward_save(p_id uuid, p_name text, p_cost integer) returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household();
begin
 if casa_private.my_member() is null then raise exception 'Entre em uma casa.'; end if;
 if p_id is null then insert into public.casa_rewards(household_id,name,cost) values(h,trim(p_name),p_cost);
 else update public.casa_rewards set name=trim(p_name), cost=p_cost where id=p_id and household_id=h and deleted_at is null; end if;
 return casa_private.rewards_state(h);
end $$;

create function public.casa_reward_delete(p_id uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household();
begin
 if casa_private.my_member() is null then raise exception 'Entre em uma casa.'; end if;
 update public.casa_rewards set deleted_at=now() where id=p_id and household_id=h;
 return casa_private.rewards_state(h);
end $$;

create function public.casa_house_reward_save(p_text text) returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household();
begin
 if casa_private.my_member() is null then raise exception 'Entre em uma casa.'; end if;
 insert into public.casa_house_settings(household_id,house_reward) values(h,left(trim(p_text),160))
 on conflict (household_id) do update set house_reward=excluded.house_reward;
 return casa_private.rewards_state(h);
end $$;

-- O saldo é conferido no aplicativo; o servidor garante que cada um só resgata para si.
create function public.casa_redeem(p_reward uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); r public.casa_rewards;
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 select * into r from public.casa_rewards where id=p_reward and household_id=h and deleted_at is null;
 if r.id is null then raise exception 'Prêmio não encontrado.'; end if;
 insert into public.casa_redemptions(household_id,member_id,reward_name,cost) values(h,me,r.name,r.cost);
 return casa_private.rewards_state(h);
end $$;

create function public.casa_redeem_undo(p_redemption uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member();
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 delete from public.casa_redemptions where id=p_redemption and household_id=h and member_id=me and created_at>now()-interval '24 hours';
 return casa_private.rewards_state(h);
end $$;

do $$
declare f record;
begin
 for f in select p.oid::regprocedure as signature, p.proname as name from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where (n.nspname='public' and p.proname in ('casa_schedules','casa_schedule_save','casa_schedule_override','casa_rewards_state','casa_reward_save','casa_reward_delete','casa_house_reward_save','casa_redeem','casa_redeem_undo'))
     or (n.nspname='casa_private' and p.proname in ('member_home','rewards_state','can_edit_schedule'))
 loop
  execute format('revoke all on function %s from public,anon,authenticated',f.signature);
  if f.name like 'casa_%' then execute format('grant execute on function %s to authenticated',f.signature); end if;
 end loop;
end $$;
