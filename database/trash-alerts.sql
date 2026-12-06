-- Aviso "Lixo cheio!": qualquer morador aperta, o app escolhe de quem é a vez
-- (quem não está ausente hoje e tirou menos vezes nos últimos 30 dias; evita repetir o último),
-- e a pessoa da vez recebe notificação no celular e no WhatsApp (se configurado), fora do horário 22h–8h.

create table public.casa_alerts (
 id uuid primary key default gen_random_uuid(),
 household_id uuid not null references public.casa_households(id) on delete cascade,
 kind text not null default 'lixo' check (kind in ('lixo')),
 reported_by uuid not null references public.casa_members(id),
 assignee_id uuid references public.casa_members(id),
 created_at timestamptz not null default now(),
 done_by uuid references public.casa_members(id),
 done_at timestamptz,
 notified_member uuid references public.casa_members(id),
 notified_at timestamptz
);
create unique index casa_alerts_one_open on public.casa_alerts(household_id, kind) where done_at is null;
create index casa_alerts_house_created on public.casa_alerts(household_id, created_at desc);
alter table public.casa_alerts enable row level security;
revoke all on public.casa_alerts from anon, authenticated;
create policy house_alerts on public.casa_alerts for select to authenticated
 using (household_id in (select household_id from public.casa_members where user_id=(select auth.uid()) and is_active));
grant select on public.casa_alerts to authenticated;

-- Escolhe a vez: presentes hoje, menos vezes nos últimos 30 dias, sem repetir o último.
create function casa_private.alert_pick(p_household uuid, p_kind text, p_exclude uuid default null) returns uuid
language sql stable security definer set search_path='' as $$
 with h as (select (now() at time zone timezone)::date as day from public.casa_households where id=p_household),
 last_doer as (select done_by from public.casa_alerts where household_id=p_household and kind=p_kind and done_at is not null order by done_at desc limit 1),
 cand as (
  select m.id, m.created_at,
   (select count(*) from public.casa_alerts a where a.household_id=p_household and a.kind=p_kind and a.done_by=m.id and a.done_at>now()-interval '30 days') as cnt
  from public.casa_members m, h
  where m.household_id=p_household and m.is_active and m.id is distinct from p_exclude
   and not exists(select 1 from public.casa_absences b where b.member_id=m.id and b.starts_on<=h.day and (b.ends_on is null or b.ends_on>=h.day))
 )
 select id from cand order by cnt, (id = (select done_by from last_doer)) nulls first, random() limit 1
$$;

create function public.casa_alerts() returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(to_jsonb(a) - 'notified_at' order by a.created_at desc),'[]'::jsonb)
 from (select * from public.casa_alerts where household_id=public.casa_my_household()
       and (done_at is null or created_at>now()-interval '30 days') order by created_at desc limit 200) a
$$;

create function public.casa_alert_raise(p_kind text default 'lixo') returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); who uuid;
begin
 if me is null then raise exception 'Entre em uma casa e vincule seu perfil.'; end if;
 if exists(select 1 from public.casa_alerts where household_id=h and kind=p_kind and done_at is null) then return public.casa_alerts(); end if;
 who := casa_private.alert_pick(h, p_kind);
 insert into public.casa_alerts(household_id,kind,reported_by,assignee_id,notified_member,notified_at)
 values(h,p_kind,me,who,case when who=me then me end,case when who=me then now() end)
 on conflict do nothing;
 return public.casa_alerts();
end $$;

create function public.casa_alert_update(p_alert uuid, p_action text) returns jsonb language plpgsql security definer set search_path='' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); a public.casa_alerts; nxt uuid;
begin
 if me is null then raise exception 'Entre em uma casa e vincule seu perfil.'; end if;
 select * into a from public.casa_alerts where id=p_alert and household_id=h for update;
 if a.id is null then raise exception 'Aviso não encontrado.'; end if;
 if a.done_at is not null then return public.casa_alerts(); end if;
 if p_action='done' then
  update public.casa_alerts set done_by=me, done_at=now() where id=a.id;
 elsif p_action='claim' then
  update public.casa_alerts set assignee_id=me, notified_member=me, notified_at=now() where id=a.id;
 elsif p_action='pass' then
  if a.assignee_id is distinct from me then raise exception 'Só a pessoa da vez pode passar o aviso.'; end if;
  nxt := casa_private.alert_pick(h, a.kind, me);
  if nxt is null then raise exception 'Não há mais ninguém disponível hoje.'; end if;
  update public.casa_alerts set assignee_id=nxt where id=a.id;
 else raise exception 'Ação inválida.'; end if;
 return public.casa_alerts();
end $$;

-- Agendador: avisos que precisam notificar a pessoa da vez agora (8h–22h no fuso da casa).
create function public.casa_alert_due() returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object(
   'alert_id',a.id,'kind',a.kind,'household_id',a.household_id,'house_name',h.name,
   'member_id',a.assignee_id,'name',m.name,'reported_by',r.name,
   'created_local',to_char(a.created_at at time zone h.timezone,'HH24:MI'),
   'subscriptions',(select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'endpoint',s.endpoint,'p256dh',s.p256dh,'auth',s.auth)),'[]'::jsonb)
                    from public.casa_push_subscriptions s where s.member_id=a.assignee_id),
   'whatsapp',(select jsonb_build_object('phone',w.phone,'apikey',w.apikey) from casa_private.whatsapp_contacts w where w.member_id=a.assignee_id and w.enabled)
 )),'[]'::jsonb)
 from public.casa_alerts a
 join public.casa_households h on h.id=a.household_id
 join public.casa_members m on m.id=a.assignee_id and m.is_active
 join public.casa_members r on r.id=a.reported_by
 where a.done_at is null and a.notified_member is distinct from a.assignee_id
   and a.created_at>now()-interval '12 hours'
   and (now() at time zone h.timezone)::time >= '08:00' and (now() at time zone h.timezone)::time < '22:00'
$$;
-- Marca antes de enviar: no máximo uma notificação por pessoa da vez.
create function public.casa_alert_mark_notified(p_alert uuid, p_member uuid) returns boolean language plpgsql security definer set search_path='' as $$
declare ok uuid;
begin
 update public.casa_alerts set notified_member=p_member, notified_at=now()
 where id=p_alert and assignee_id=p_member and done_at is null and notified_member is distinct from p_member
 returning id into ok;
 return ok is not null;
end $$;

do $$
declare f record;
begin
 for f in select p.oid::regprocedure as signature, p.proname as name from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where (n.nspname='public' and p.proname in ('casa_alerts','casa_alert_raise','casa_alert_update','casa_alert_due','casa_alert_mark_notified'))
     or (n.nspname='casa_private' and p.proname='alert_pick')
 loop
  execute format('revoke all on function %s from public,anon,authenticated',f.signature);
  if f.name in ('casa_alerts','casa_alert_raise','casa_alert_update') then
   execute format('grant execute on function %s to authenticated',f.signature);
  elsif f.name in ('casa_alert_due','casa_alert_mark_notified') then
   execute format('grant execute on function %s to service_role',f.signature);
  end if;
 end loop;
end $$;
