-- Lixo cheio: se a pessoa da vez não responde (ex.: está no trabalho), o aviso passa sozinho.
alter table public.casa_alerts add column if not exists skipped uuid[] not null default '{}';
alter table public.casa_alerts add column if not exists claimed boolean not null default false;

drop function if exists casa_private.alert_pick(uuid,text,uuid);
create or replace function casa_private.alert_pick(p_household uuid, p_kind text, p_exclude uuid[] default '{}')
returns uuid language sql stable security definer set search_path to '' as $$
 with h as (select (now() at time zone timezone)::date as day from public.casa_households where id=p_household),
 last_doer as (select done_by from public.casa_alerts where household_id=p_household and kind=p_kind and done_at is not null order by done_at desc limit 1),
 cand as (
  select m.id,
   exists(select 1 from public.casa_alerts a where a.household_id=p_household and m.id=any(a.skipped) and a.created_at>now()-interval '4 hours') as away,
   (select count(*) from public.casa_alerts a where a.household_id=p_household and a.done_by=m.id and a.done_at>now()-interval '30 days') as cnt,
   exists(select 1 from public.casa_alerts a where a.household_id=p_household and a.kind<>p_kind and a.done_at is null and a.assignee_id=m.id) as busy
  from public.casa_members m, h
  where m.household_id=p_household and m.is_active and not (m.id = any(p_exclude))
   and not exists(select 1 from public.casa_absences b where b.member_id=m.id and b.starts_on<=h.day and (b.ends_on is null or b.ends_on>=h.day))
 )
 select id from cand order by away, cnt, busy, (id = (select done_by from last_doer)) nulls first, random() limit 1 $$;
revoke all on function casa_private.alert_pick(uuid,text,uuid[]) from public, anon, authenticated;

-- Sem resposta em 20 minutos: próxima pessoa. Se todos foram tentados, fica aberto para quem chegar.
create or replace function casa_private.alert_rotate()
returns integer language plpgsql security definer set search_path to '' as $$
declare a record; n integer:=0;
begin
 for a in select x.* from public.casa_alerts x join public.casa_households h on h.id=x.household_id
  where x.done_at is null and not x.claimed and x.assignee_id is not null
   and x.notified_member=x.assignee_id and x.notified_at<now()-interval '20 minutes'
   and (now() at time zone h.timezone)::time>='08:00' and (now() at time zone h.timezone)::time<'22:00'
  for update of x skip locked
 loop
  update public.casa_alerts set skipped=array_append(a.skipped,a.assignee_id),
   assignee_id=casa_private.alert_pick(a.household_id,a.kind,array_append(a.skipped,a.assignee_id)) where id=a.id;
  n:=n+1;
 end loop;
 return n;
end $$;
revoke all on function casa_private.alert_rotate() from public, anon, authenticated;

create or replace function public.casa_alert_update(p_alert uuid, p_action text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); a public.casa_alerts; nxt uuid;
begin
 if me is null then raise exception 'Entre em uma casa e vincule seu perfil.'; end if;
 select * into a from public.casa_alerts where id=p_alert and household_id=h for update;
 if a.id is null then raise exception 'Aviso não encontrado.'; end if;
 if p_action='undo' then
  if a.done_at is null then return public.casa_alerts(); end if;
  if a.done_by is distinct from me then raise exception 'Só quem marcou pode desfazer.'; end if;
  if a.done_at < now()-interval '24 hours' then raise exception 'Só dá para desfazer nas primeiras 24 horas.'; end if;
  if exists(select 1 from public.casa_alerts where household_id=h and kind=a.kind and done_at is null) then
   delete from public.casa_alerts where id=a.id;
  else
   update public.casa_alerts set done_by=null, done_at=null, notified_at=now() where id=a.id;
  end if;
  return public.casa_alerts();
 end if;
 if a.done_at is not null then return public.casa_alerts(); end if;
 if p_action='done' then
  update public.casa_alerts set done_by=me, done_at=now() where id=a.id;
 elsif p_action='claim' then
  update public.casa_alerts set assignee_id=me, notified_member=me, notified_at=now(), claimed=true where id=a.id;
 elsif p_action in ('pass','away') then
  if p_action='pass' and a.assignee_id is distinct from me then raise exception 'Só a pessoa da vez pode passar o aviso.'; end if;
  if a.assignee_id is null then return public.casa_alerts(); end if;
  nxt := casa_private.alert_pick(h, a.kind, array_append(a.skipped,a.assignee_id));
  if nxt is null and p_action='pass' then raise exception 'Não há mais ninguém disponível agora.'; end if;
  update public.casa_alerts set skipped=array_append(a.skipped,a.assignee_id), assignee_id=nxt, claimed=false,
   notified_member=case when nxt=me then me else notified_member end, notified_at=case when nxt=me then now() else notified_at end where id=a.id;
 elsif p_action='cancel' then
  if a.reported_by is distinct from me then raise exception 'Só quem avisou pode cancelar.'; end if;
  delete from public.casa_alerts where id=a.id;
 else raise exception 'Ação inválida.'; end if;
 return public.casa_alerts();
end $$;

select cron.schedule('casa-alert-rotate','* * * * *','select casa_private.alert_rotate()');
