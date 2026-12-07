-- Prêmios com pontos: isenção de uma tarefa e dia de folga.
-- Prêmio do mês em dinheiro: 1º 50%, 2º 30%, 3º 20% do valor definido pelo responsável da casa,
-- pela porcentagem da própria meta (mínimo 80%), para quem trabalha fora competir de igual para igual.
-- Sai a meta semanal da casa e o bônus de pontos do mês.

-- 1) Isenção: a pessoa é pulada naquela tarefa e data, sem perder o lugar na fila (como uma ausência).
create table public.casa_exemptions (
 id uuid primary key default gen_random_uuid(),
 household_id uuid not null references public.casa_households(id) on delete cascade,
 member_id uuid not null references public.casa_members(id) on delete cascade,
 task_id uuid not null references public.casa_tasks(id) on delete cascade,
 day date not null,
 created_at timestamptz not null default now(),
 unique (member_id, task_id, day)
);
alter table public.casa_exemptions enable row level security;
revoke all on public.casa_exemptions from anon, authenticated;
create policy house_exemptions on public.casa_exemptions for select to authenticated
 using (household_id in (select household_id from public.casa_members where user_id=(select auth.uid()) and is_active));
grant select on public.casa_exemptions to authenticated;

create function casa_private.is_exempt(p_member uuid, p_task uuid, p_day date) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.casa_exemptions e where e.member_id=p_member and e.task_id=p_task and e.day=p_day)
$$;

do $$
declare original text; def text; n int;
 clause text := 'casa_private.member_home(m.id,work_date,rec.due_time)';
begin
 select pg_get_functiondef('casa_private.assignments(uuid,date)'::regprocedure) into original;
 n := (length(original)-length(replace(original,clause,'')))/length(clause);
 if n<>2 then raise exception 'assignments: esperado 2 trechos, achado %', n; end if;
 def := replace(original, clause, clause||' and not casa_private.is_exempt(m.id,rec.id,work_date)');
 execute def;
end $$;

alter table public.casa_redemptions
 add column kind text not null default 'custom' check (kind in ('custom','isencao','folga')),
 add column task_id uuid references public.casa_tasks(id) on delete set null,
 add column day date,
 add column absence_id uuid references public.casa_absences(id) on delete set null,
 add column exemption_id uuid references public.casa_exemptions(id) on delete set null;

create function casa_private.task_points(p_minutes integer) returns integer language sql immutable set search_path='' as $$
 select least(10,greatest(1,round(coalesce(p_minutes,10)/10.0)))::integer
$$;

create function casa_private.balance(p_member uuid) returns integer language sql stable security definer set search_path='' as $$
 select casa_private.member_points(p_member) - coalesce((select sum(cost) from public.casa_redemptions where member_id=p_member),0)::integer
$$;

create function casa_private.house_today(p_household uuid) returns date language sql stable security definer set search_path='' as $$
 select (now() at time zone timezone)::date from public.casa_households where id=p_household
$$;

create function public.casa_redeem_exemption(p_task uuid, p_day date) returns jsonb
language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); t public.casa_tasks; today date; cost int; ex uuid; still uuid;
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 today := casa_private.house_today(h);
 if p_day < today or p_day > today+30 then raise exception 'Escolha uma data de hoje até 30 dias.'; end if;
 select * into t from public.casa_tasks where id=p_task and household_id=h and deleted_at is null;
 if t.id is null then raise exception 'Tarefa não encontrada.'; end if;
 perform pg_advisory_xact_lock(hashtext('casa_redeem:'||me::text));
 if not exists(select 1 from casa_private.assignments(h,p_day) a where a.task_id=p_task and a.effective_member_id=me)
  or exists(select 1 from public.casa_completions c where c.task_id=p_task and c.occurrence_date=p_day) then
  raise exception 'Essa tarefa não é sua nesse dia.'; end if;
 cost := greatest(4, 2*casa_private.task_points(t.duration_minutes));
 if casa_private.balance(me) < cost then raise exception 'Pontos insuficientes: a isenção custa % pts.', cost; end if;
 insert into public.casa_exemptions(household_id,member_id,task_id,day) values(h,me,p_task,p_day) returning id into ex;
 select a.effective_member_id into still from casa_private.assignments(h,p_day) a where a.task_id=p_task;
 if still is null then raise exception 'Ninguém mais está disponível nesse horário para assumir a tarefa.'; end if;
 insert into public.casa_redemptions(household_id,member_id,reward_name,cost,kind,task_id,day,exemption_id)
 values(h,me,'Isenção: '||t.title||' ('||to_char(p_day,'DD/MM')||')',cost,'isencao',p_task,p_day,ex);
 return casa_private.rewards_state(h);
end $$;

create function public.casa_redeem_day_off(p_day date) returns jsonb
language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); today date; pts int; cost int; ab uuid;
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 today := casa_private.house_today(h);
 if p_day < today or p_day > today+30 then raise exception 'Escolha uma data de hoje até 30 dias.'; end if;
 if exists(select 1 from public.casa_absences a where a.member_id=me and a.starts_on<=p_day and (a.ends_on is null or a.ends_on>=p_day)) then
  raise exception 'Você já está ausente nesse dia.'; end if;
 perform pg_advisory_xact_lock(hashtext('casa_redeem:'||me::text));
 select coalesce(sum(casa_private.task_points(t.duration_minutes)),0) into pts
 from casa_private.assignments(h,p_day) a join public.casa_tasks t on t.id=a.task_id
 where a.effective_member_id=me and not exists(select 1 from public.casa_completions c where c.task_id=a.task_id and c.occurrence_date=p_day);
 if pts=0 then raise exception 'Você não tem tarefas nesse dia.'; end if;
 cost := greatest(10, 2*pts);
 if casa_private.balance(me) < cost then raise exception 'Pontos insuficientes: a folga desse dia custa % pts.', cost; end if;
 insert into public.casa_absences(household_id,member_id,starts_on,ends_on,reason) values(h,me,p_day,p_day,'Folga (prêmio)') returning id into ab;
 insert into public.casa_redemptions(household_id,member_id,reward_name,cost,kind,day,absence_id)
 values(h,me,'Dia de folga ('||to_char(p_day,'DD/MM')||')',cost,'folga',p_day,ab);
 return casa_private.rewards_state(h);
end $$;

create or replace function public.casa_redeem_undo(p_redemption uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); r public.casa_redemptions;
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 select * into r from public.casa_redemptions where id=p_redemption and household_id=h and member_id=me;
 if r.id is null then raise exception 'Resgate não encontrado.'; end if;
 if r.created_at < now()-interval '24 hours' then raise exception 'Só dá para desfazer nas primeiras 24 horas.'; end if;
 if r.day is not null and r.day < casa_private.house_today(h) then raise exception 'Esse dia já passou.'; end if;
 delete from public.casa_redemptions where id=r.id;
 if r.exemption_id is not null then delete from public.casa_exemptions where id=r.exemption_id; end if;
 if r.absence_id is not null then delete from public.casa_absences where id=r.absence_id; end if;
 return casa_private.rewards_state(h);
end $$;

-- 2) Prêmio do mês em dinheiro.
alter table public.casa_house_settings add column monthly_pot numeric(10,2) check (monthly_pot is null or monthly_pot between 0 and 100000);

create table public.casa_monthly_prizes (
 household_id uuid not null references public.casa_households(id) on delete cascade,
 month date not null,
 place integer not null check (place between 1 and 3),
 member_id uuid not null references public.casa_members(id) on delete cascade,
 percent numeric(6,1) not null,
 amount numeric(10,2) not null,
 paid_at timestamptz,
 primary key (household_id, month, place)
);
alter table public.casa_monthly_prizes enable row level security;
revoke all on public.casa_monthly_prizes from anon, authenticated;
create policy house_prizes on public.casa_monthly_prizes for select to authenticated
 using (household_id in (select household_id from public.casa_members where user_id=(select auth.uid()) and is_active));
grant select on public.casa_monthly_prizes to authenticated;

create or replace function casa_private.settle_bonuses(p_household uuid) returns void
language plpgsql security definer set search_path='' as $$
declare today date; m_start date; m_end date; pot numeric; n int;
begin
 today := casa_private.house_today(p_household);
 if today is null then return; end if;
 m_start := (date_trunc('month', today) - interval '1 month')::date;
 m_end := (date_trunc('month', today) - interval '1 day')::date;
 if m_start < date '2026-12-01' then return; end if;
 select monthly_pot into pot from public.casa_house_settings where household_id=p_household;
 if pot is null or pot<=0 then return; end if;  -- fecha quando o valor estiver definido
 insert into casa_private.bonus_periods values(p_household,'premio',m_start) on conflict do nothing;
 get diagnostics n = row_count;
 if n=0 then return; end if;
 insert into public.casa_monthly_prizes(household_id,month,place,member_id,percent,amount)
 select p_household, m_start, x.place, x.member_id, x.pct, round(pot*(array[0.5,0.3,0.2])[x.place],2)
 from (select s.member_id, round(100.0*s.done/s.target,1) pct,
        row_number() over (order by s.done::numeric/s.target desc, s.done desc, s.member_id)::int place
       from casa_private.period_scores(p_household,m_start,m_end) s
       where s.target>0 and s.done>=ceil(s.target*0.8)) x
 where x.place<=3;
end $$;

create function public.casa_monthly_pot_save(p_value numeric) returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household();
begin
 if casa_private.my_member() is null then raise exception 'Entre em uma casa.'; end if;
 if not exists(select 1 from public.casa_households where id=h and owner_id=auth.uid()) then raise exception 'Só o responsável da casa define o valor.'; end if;
 if p_value is not null and (p_value<0 or p_value>100000) then raise exception 'Valor inválido.'; end if;
 insert into public.casa_house_settings(household_id,monthly_pot) values(h,p_value)
 on conflict (household_id) do update set monthly_pot=excluded.monthly_pot;
 perform casa_private.settle_bonuses(h);
 return casa_private.rewards_state(h);
end $$;

create function public.casa_monthly_prize_paid(p_month date, p_place integer, p_paid boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household();
begin
 if casa_private.my_member() is null then raise exception 'Entre em uma casa.'; end if;
 if not exists(select 1 from public.casa_households where id=h and owner_id=auth.uid()) then raise exception 'Só o responsável da casa marca o pagamento.'; end if;
 update public.casa_monthly_prizes set paid_at=case when p_paid then now() end where household_id=h and month=p_month and place=p_place;
 return casa_private.rewards_state(h);
end $$;

create or replace function casa_private.rewards_state(p_household uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object(
  'monthly_pot', (select monthly_pot from public.casa_house_settings where household_id=p_household),
  'rewards', coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'name',r.name,'cost',r.cost) order by r.cost, r.name) from public.casa_rewards r where r.household_id=p_household and r.deleted_at is null),'[]'::jsonb),
  'redemptions', coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'member_id',x.member_id,'reward_name',x.reward_name,'cost',x.cost,'created_at',x.created_at,'kind',x.kind,'day',x.day,'task_id',x.task_id) order by x.created_at desc)
                  from public.casa_redemptions x where x.household_id=p_household),'[]'::jsonb),
  'exemptions', coalesce((select jsonb_agg(jsonb_build_object('member_id',e.member_id,'task_id',e.task_id,'day',e.day))
                  from public.casa_exemptions e where e.household_id=p_household and e.day>=current_date-60),'[]'::jsonb),
  'prizes', coalesce((select jsonb_agg(jsonb_build_object('month',p.month,'place',p.place,'member_id',p.member_id,'percent',p.percent,'amount',p.amount,'paid',p.paid_at is not null) order by p.month desc, p.place)
                  from public.casa_monthly_prizes p where p.household_id=p_household and p.month>=current_date-400),'[]'::jsonb),
  'bonuses', '[]'::jsonb,
  'earned', coalesce((select jsonb_object_agg(m.id, casa_private.member_points(m.id)) from public.casa_members m where m.household_id=p_household),'{}'::jsonb))
$$;

create or replace function public.casa_rewards_state() returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household();
begin
 if h is null or casa_private.my_member() is null then raise exception 'Entre em uma casa.'; end if;
 insert into public.casa_house_settings(household_id,rewards_seeded) values(h,true) on conflict do nothing;
 perform casa_private.settle_bonuses(h);
 return casa_private.rewards_state(h);
end $$;

-- Os resgates comuns também conferem o saldo com a mesma função.
create or replace function public.casa_redeem(p_reward uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); r public.casa_rewards;
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 select * into r from public.casa_rewards where id=p_reward and household_id=h and deleted_at is null;
 if r.id is null then raise exception 'Prêmio não encontrado.'; end if;
 perform pg_advisory_xact_lock(hashtext('casa_redeem:'||me::text));
 if casa_private.balance(me) < r.cost then raise exception 'Pontos insuficientes para este prêmio.'; end if;
 insert into public.casa_redemptions(household_id,member_id,reward_name,cost) values(h,me,r.name,r.cost);
 return casa_private.rewards_state(h);
end $$;

-- A lista anterior não agradou: sai tudo.
update public.casa_rewards set deleted_at=now() where deleted_at is null;
delete from public.casa_bonuses;

do $$
declare f record;
begin
 for f in select p.oid::regprocedure as signature, p.proname as name, n.nspname as ns from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where (n.nspname='public' and p.proname in ('casa_redeem_exemption','casa_redeem_day_off','casa_redeem_undo','casa_monthly_pot_save','casa_monthly_prize_paid','casa_rewards_state','casa_redeem'))
     or (n.nspname='casa_private' and p.proname in ('is_exempt','task_points','balance','house_today','settle_bonuses','rewards_state'))
 loop
  execute format('revoke all on function %s from public,anon,authenticated',f.signature);
  if f.ns='public' then execute format('grant execute on function %s to authenticated',f.signature); end if;
 end loop;
end $$;
