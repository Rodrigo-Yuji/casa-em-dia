-- Empate no prêmio do mês: quem empata na porcentagem da própria meta divide igualmente
-- o dinheiro das posições que ocupa juntos (ex.: três com 100% → cada um recebe 1/3 do total).
alter table public.casa_monthly_prizes drop constraint casa_monthly_prizes_pkey;
alter table public.casa_monthly_prizes add primary key (household_id, month, member_id);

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
 if pot is null or pot<=0 then return; end if;
 insert into casa_private.bonus_periods values(p_household,'premio',m_start) on conflict do nothing;
 get diagnostics n = row_count;
 if n=0 then return; end if;
 insert into public.casa_monthly_prizes(household_id,month,place,member_id,percent,amount)
 select p_household, m_start, x.place, x.member_id, round(100*x.r,1),
        round(pot*(select coalesce(sum(u.sh),0) from unnest(array[0.5,0.3,0.2]) with ordinality u(sh,i)
                   where u.i between x.place and x.place+x.k-1)/x.k, 2)
 from (select s.member_id, s.r, rank() over (order by s.r desc)::int place, count(*) over (partition by s.r)::int k
       from (select member_id, done::numeric/target r from casa_private.period_scores(p_household,m_start,m_end)
             where target>0 and done>=ceil(target*0.8)) s) x
 where x.place<=3;
end $$;

drop function public.casa_monthly_prize_paid(date,integer,boolean);
create function public.casa_monthly_prize_paid(p_month date, p_member uuid, p_paid boolean) returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household();
begin
 if casa_private.my_member() is null then raise exception 'Entre em uma casa.'; end if;
 if not exists(select 1 from public.casa_households where id=h and owner_id=auth.uid()) then raise exception 'Só o responsável da casa marca o pagamento.'; end if;
 update public.casa_monthly_prizes set paid_at=case when p_paid then now() end where household_id=h and month=p_month and member_id=p_member;
 return casa_private.rewards_state(h);
end $$;
revoke all on function casa_private.settle_bonuses(uuid) from public,anon,authenticated;
revoke all on function public.casa_monthly_prize_paid(date,uuid,boolean) from public,anon;
grant execute on function public.casa_monthly_prize_paid(date,uuid,boolean) to authenticated;
