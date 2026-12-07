-- Prêmios justos: nada de dinheiro, favores ou atividades em conjunto.
--  * Prêmios individuais: prioridade no uso de coisas da casa.
--  * Morador do mês 👑: quem cumprir a maior parte da própria meta (mínimo 90%) ganha +30 pts.
--  * Meta da casa: semana com 90% dos pontos previstos dá +10 pts para cada um que tinha tarefas.
-- Os bônus são calculados pelo servidor, no primeiro acesso depois que a semana/mês fecha.

create table public.casa_bonuses (
 id uuid primary key default gen_random_uuid(),
 household_id uuid not null references public.casa_households(id) on delete cascade,
 member_id uuid not null references public.casa_members(id) on delete cascade,
 kind text not null check (kind in ('mes','casa')),
 period date not null,
 points integer not null check (points between 1 and 1000),
 created_at timestamptz not null default now(),
 unique (household_id, kind, period, member_id)
);
alter table public.casa_bonuses enable row level security;
revoke all on public.casa_bonuses from anon, authenticated;
create policy house_bonuses on public.casa_bonuses for select to authenticated
 using (household_id in (select household_id from public.casa_members where user_id=(select auth.uid()) and is_active));
grant select on public.casa_bonuses to authenticated;

create table casa_private.bonus_periods (
 household_id uuid not null references public.casa_households(id) on delete cascade,
 kind text not null, period date not null,
 primary key (household_id, kind, period)
);

-- Meta e pontos feitos por pessoa num período (mesma regra do app).
create function casa_private.period_scores(p_household uuid, p_from date, p_to date)
returns table(member_id uuid, target integer, done integer)
language sql stable security definer set search_path='' as $$
 with days as (select g::date d from generate_series(p_from, p_to, interval '1 day') g),
 plan as (
  select a.effective_member_id m, sum(least(10,greatest(1,round(coalesce(t.duration_minutes,10)/10.0))))::int pts
  from days cross join lateral casa_private.assignments(p_household, days.d) a
  join public.casa_tasks t on t.id=a.task_id
  where a.effective_member_id is not null group by 1),
 did as (
  select c.completed_by m, sum(least(10,greatest(1,round(coalesce(t.duration_minutes,10)/10.0)))
         + case when c.original_member_id is not null and c.original_member_id<>c.completed_by then 1 else 0 end)::int pts
  from public.casa_completions c left join public.casa_tasks t on t.id=c.task_id
  where c.household_id=p_household and c.occurrence_date between p_from and p_to group by 1),
 trash as (
  select a.done_by m, sum(2 + case when a.done_at-a.created_at<=interval '60 minutes' then 1 else 0 end)::int pts
  from public.casa_alerts a join public.casa_households h on h.id=a.household_id
  where a.household_id=p_household and a.done_at is not null
    and (a.done_at at time zone h.timezone)::date between p_from and p_to group by 1)
 select m.id, coalesce(plan.pts,0), coalesce(did.pts,0)+coalesce(trash.pts,0)
 from public.casa_members m
 left join plan on plan.m=m.id left join did on did.m=m.id left join trash on trash.m=m.id
 where m.household_id=p_household and m.is_active
$$;

create function casa_private.settle_bonuses(p_household uuid) returns void
language plpgsql security definer set search_path='' as $$
declare today date; this_week date; w date; m_start date; m_end date; tgt int; dn int; n int;
begin
 select (now() at time zone timezone)::date into today from public.casa_households where id=p_household;
 if today is null then return; end if;
 this_week := date_trunc('week', today)::date;
 -- Semanas fechadas (a partir do lançamento, no máximo 4 para trás).
 w := greatest(date '2026-11-30', this_week-28);
 while w < this_week loop
  insert into casa_private.bonus_periods values(p_household,'casa',w) on conflict do nothing;
  get diagnostics n = row_count;
  if n=1 then
   select coalesce(sum(target),0), coalesce(sum(done),0) into tgt, dn from casa_private.period_scores(p_household,w,w+6);
   if tgt>0 and dn>=ceil(tgt*0.9) then
    insert into public.casa_bonuses(household_id,member_id,kind,period,points)
    select p_household, s.member_id, 'casa', w, 10 from casa_private.period_scores(p_household,w,w+6) s where s.target>0
    on conflict do nothing;
   end if;
  end if;
  w := w+7;
 end loop;
 -- Mês anterior (a partir de dezembro/2026).
 m_start := (date_trunc('month', today) - interval '1 month')::date;
 m_end := (date_trunc('month', today) - interval '1 day')::date;
 if m_start >= date '2026-12-01' then
  insert into casa_private.bonus_periods values(p_household,'mes',m_start) on conflict do nothing;
  get diagnostics n = row_count;
  if n=1 then
   insert into public.casa_bonuses(household_id,member_id,kind,period,points)
   select p_household, s.member_id, 'mes', m_start, 30 from casa_private.period_scores(p_household,m_start,m_end) s
   where s.target>0 and s.done>=ceil(s.target*0.9)
   order by s.done::numeric/s.target desc, s.done desc, s.member_id limit 1
   on conflict do nothing;
  end if;
 end if;
end $$;

-- Pontos totais incluem os bônus.
create or replace function casa_private.member_points(p_member uuid) returns integer language sql stable security definer set search_path='' as $$
 select coalesce((select sum(least(10,greatest(1,round(coalesce(t.duration_minutes,10)/10.0)))::integer
                    + case when c.original_member_id is not null and c.original_member_id<>c.completed_by then 1 else 0 end)
                  from public.casa_completions c left join public.casa_tasks t on t.id=c.task_id
                  where c.completed_by=p_member),0)
      + coalesce((select sum(2 + case when a.done_at-a.created_at<=interval '60 minutes' then 1 else 0 end)
                  from public.casa_alerts a where a.done_by=p_member),0)
      + coalesce((select sum(points) from public.casa_bonuses b where b.member_id=p_member),0)::integer
$$;

create or replace function casa_private.rewards_state(p_household uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object(
  'house_reward', '+10 pts para cada um',
  'rewards', coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'name',r.name,'cost',r.cost) order by r.cost, r.name) from public.casa_rewards r where r.household_id=p_household and r.deleted_at is null),'[]'::jsonb),
  'redemptions', coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'member_id',x.member_id,'reward_name',x.reward_name,'cost',x.cost,'created_at',x.created_at) order by x.created_at desc)
                  from public.casa_redemptions x where x.household_id=p_household),'[]'::jsonb),
  'bonuses', coalesce((select jsonb_agg(jsonb_build_object('member_id',b.member_id,'kind',b.kind,'period',b.period,'points',b.points) order by b.period desc)
                  from (select * from public.casa_bonuses where household_id=p_household order by period desc limit 60) b),'[]'::jsonb),
  'earned', coalesce((select jsonb_object_agg(m.id, casa_private.member_points(m.id)) from public.casa_members m where m.household_id=p_household),'{}'::jsonb))
$$;

create or replace function public.casa_rewards_state() returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household();
begin
 if h is null or casa_private.my_member() is null then raise exception 'Entre em uma casa.'; end if;
 insert into public.casa_house_settings(household_id) values(h) on conflict do nothing;
 if not (select rewards_seeded from public.casa_house_settings where household_id=h) then
  insert into public.casa_rewards(household_id,name,cost) values
   (h,'Escolher o dia da máquina de lavar na semana',15),
   (h,'Sala e TV só para você por uma noite',20),
   (h,'Prioridade no banheiro de manhã por 1 semana',30),
   (h,'Prioridade no fogão na hora do jantar por 1 semana',30);
  update public.casa_house_settings set rewards_seeded=true where household_id=h;
 end if;
 perform casa_private.settle_bonuses(h);
 return casa_private.rewards_state(h);
end $$;

-- Casas que já tinham a lista antiga: troca os prêmios que eram favor ou atividade em conjunto.
update public.casa_rewards set deleted_at=now()
 where deleted_at is null and name in ('Escolher o filme ou a série da noite','Passar uma tarefa sua para outra pessoa',
  'Alguém faz sua sobremesa favorita','Café da manhã na cama','Escolher o delivery do fim de semana');
insert into public.casa_rewards(household_id,name,cost)
select s.household_id, v.name, v.cost from public.casa_house_settings s
cross join (values ('Escolher o dia da máquina de lavar na semana',15),('Sala e TV só para você por uma noite',20),
 ('Prioridade no banheiro de manhã por 1 semana',30),('Prioridade no fogão na hora do jantar por 1 semana',30)) v(name,cost)
where s.rewards_seeded
 and not exists(select 1 from public.casa_rewards r where r.household_id=s.household_id and r.name=v.name and r.deleted_at is null);

-- Lixo: o app carrega 62 dias para fechar o mês inteiro.
create or replace function public.casa_alerts() returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(to_jsonb(a) - 'notified_at' order by a.created_at desc),'[]'::jsonb)
 from (select * from public.casa_alerts where household_id=public.casa_my_household()
       and (done_at is null or created_at>now()-interval '62 days') order by created_at desc limit 300) a
$$;

revoke all on function casa_private.period_scores(uuid,date,date) from public,anon,authenticated;
revoke all on function casa_private.settle_bonuses(uuid) from public,anon,authenticated;
revoke all on function casa_private.member_points(uuid) from public,anon,authenticated;
revoke all on function casa_private.rewards_state(uuid) from public,anon,authenticated;
revoke all on function public.casa_rewards_state() from public,anon;
grant execute on function public.casa_rewards_state() to authenticated;
revoke all on function public.casa_alerts() from public,anon;
grant execute on function public.casa_alerts() to authenticated;
