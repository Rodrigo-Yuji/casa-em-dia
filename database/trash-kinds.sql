-- Dois lixos: cozinha e banheiro. Cada um tem seu aviso aberto independente.
-- A vez considera os dois lixos juntos (quem tirou menos qualquer lixo nos últimos 30 dias),
-- evita quem já está com o outro lixo aberto e não repete quem tirou por último o mesmo lixo.
alter table public.casa_alerts drop constraint if exists casa_alerts_kind_check;
update public.casa_alerts set kind='lixo_cozinha' where kind='lixo';
alter table public.casa_alerts alter column kind set default 'lixo_cozinha';
alter table public.casa_alerts add constraint casa_alerts_kind_check check (kind in ('lixo_cozinha','lixo_banheiro'));

create or replace function casa_private.alert_pick(p_household uuid, p_kind text, p_exclude uuid default null) returns uuid
language sql stable security definer set search_path='' as $$
 with h as (select (now() at time zone timezone)::date as day, (now() at time zone timezone)::time as t from public.casa_households where id=p_household),
 last_doer as (select done_by from public.casa_alerts where household_id=p_household and kind=p_kind and done_at is not null order by done_at desc limit 1),
 cand as (
  select m.id,
   (select count(*) from public.casa_alerts a where a.household_id=p_household and a.done_by=m.id and a.done_at>now()-interval '30 days') as cnt,
   exists(select 1 from public.casa_alerts a where a.household_id=p_household and a.kind<>p_kind and a.done_at is null and a.assignee_id=m.id) as busy
  from public.casa_members m, h
  where m.household_id=p_household and m.is_active and m.id is distinct from p_exclude
   and not exists(select 1 from public.casa_absences b where b.member_id=m.id and b.starts_on<=h.day and (b.ends_on is null or b.ends_on>=h.day))
   and casa_private.member_home(m.id, h.day, h.t)
 )
 select id from cand order by cnt, busy, (id = (select done_by from last_doer)) nulls first, random() limit 1
$$;

create or replace function public.casa_alert_raise(p_kind text default 'lixo_cozinha') returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); who uuid; k text:=case when p_kind='lixo' then 'lixo_cozinha' else p_kind end;
begin
 if me is null then raise exception 'Entre em uma casa e vincule seu perfil.'; end if;
 if k not in ('lixo_cozinha','lixo_banheiro') then raise exception 'Tipo de aviso inválido.'; end if;
 if exists(select 1 from public.casa_alerts where household_id=h and kind=k and done_at is null) then return public.casa_alerts(); end if;
 who := casa_private.alert_pick(h, k);
 insert into public.casa_alerts(household_id,kind,reported_by,assignee_id,notified_member,notified_at)
 values(h,k,me,who,case when who=me then me end,case when who=me then now() end)
 on conflict do nothing;
 return public.casa_alerts();
end $$;

revoke all on function casa_private.alert_pick(uuid,text,uuid) from public,anon,authenticated;
revoke all on function public.casa_alert_raise(text) from public,anon;
grant execute on function public.casa_alert_raise(text) to authenticated;
