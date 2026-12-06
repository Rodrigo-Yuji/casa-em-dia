-- Pontos calculados no servidor, para que o resgate de prêmios confira o saldo.
-- Regra (a mesma do app):
--   tarefa = duração/10 arredondada, entre 1 e 10 pontos; +1 quando cobre a tarefa de outra pessoa;
--   "Lixo cheio" resolvido = 2 pontos, +1 se resolvido em até 60 minutos.
create or replace function casa_private.member_points(p_member uuid) returns integer language sql stable security definer set search_path='' as $$
 select coalesce((select sum(least(10,greatest(1,round(coalesce(t.duration_minutes,10)/10.0)))::integer
                    + case when c.original_member_id is not null and c.original_member_id<>c.completed_by then 1 else 0 end)
                  from public.casa_completions c left join public.casa_tasks t on t.id=c.task_id
                  where c.completed_by=p_member),0)
      + coalesce((select sum(2 + case when a.done_at-a.created_at<=interval '60 minutes' then 1 else 0 end)
                  from public.casa_alerts a where a.done_by=p_member),0)
$$;

create or replace function casa_private.rewards_state(p_household uuid) returns jsonb language sql stable security definer set search_path='' as $$
 select jsonb_build_object(
  'house_reward', coalesce((select house_reward from public.casa_house_settings where household_id=p_household),'Delivery especial no domingo, escolhido por quem fez mais pontos 🍕'),
  'rewards', coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'name',r.name,'cost',r.cost) order by r.cost, r.name) from public.casa_rewards r where r.household_id=p_household and r.deleted_at is null),'[]'::jsonb),
  'redemptions', coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'member_id',x.member_id,'reward_name',x.reward_name,'cost',x.cost,'created_at',x.created_at) order by x.created_at desc)
                  from public.casa_redemptions x where x.household_id=p_household),'[]'::jsonb),
  'earned', coalesce((select jsonb_object_agg(m.id, casa_private.member_points(m.id)) from public.casa_members m where m.household_id=p_household),'{}'::jsonb))
$$;

create or replace function public.casa_redeem(p_reward uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); r public.casa_rewards; spent integer;
begin
 if me is null then raise exception 'Entre em uma casa.'; end if;
 select * into r from public.casa_rewards where id=p_reward and household_id=h and deleted_at is null;
 if r.id is null then raise exception 'Prêmio não encontrado.'; end if;
 perform pg_advisory_xact_lock(hashtext('casa_redeem:'||me::text));
 select coalesce(sum(cost),0) into spent from public.casa_redemptions where member_id=me;
 if casa_private.member_points(me)-spent < r.cost then raise exception 'Pontos insuficientes para este prêmio.'; end if;
 insert into public.casa_redemptions(household_id,member_id,reward_name,cost) values(h,me,r.name,r.cost);
 return casa_private.rewards_state(h);
end $$;

revoke all on function casa_private.member_points(uuid) from public,anon,authenticated;
revoke all on function casa_private.rewards_state(uuid) from public,anon,authenticated;
revoke all on function public.casa_redeem(uuid) from public,anon;
grant execute on function public.casa_redeem(uuid) to authenticated;
