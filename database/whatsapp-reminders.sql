-- Avisos pelo WhatsApp (CallMeBot), no máximo dois por pessoa por dia:
--  manha: resumo das tarefas do dia, só se houver tarefa pendente;
--  noite: lembrete das tarefas que já passaram do horário e não foram feitas, só se houver.
-- Nada é enviado entre 22h e 8h (horário da casa). Contatos e chaves ficam só no schema privado.

create table casa_private.whatsapp_contacts (
 member_id uuid primary key references public.casa_members(id) on delete cascade,
 phone text not null check (phone ~ '^\+[1-9][0-9]{9,14}$'),
 apikey text not null check (apikey ~ '^[A-Za-z0-9_-]{4,64}$'),
 enabled boolean not null default true,
 morning time not null default '08:00' check (morning >= '08:00' and morning <= '12:00'),
 evening time not null default '20:00' check (evening >= '17:00' and evening <= '21:30'),
 last_test_at timestamptz,
 updated_at timestamptz not null default now()
);
create table casa_private.whatsapp_deliveries (
 member_id uuid not null references public.casa_members(id) on delete cascade,
 kind text not null check (kind in ('manha','noite')),
 day date not null,
 claimed_at timestamptz not null default now(),
 sent_at timestamptz,
 attempts integer not null default 1,
 skipped boolean not null default false,
 primary key (member_id, kind, day)
);
alter table casa_private.whatsapp_contacts enable row level security;
alter table casa_private.whatsapp_deliveries enable row level security;
revoke all on casa_private.whatsapp_contacts, casa_private.whatsapp_deliveries from public, anon, authenticated;

-- Tarefas de uma pessoa num dia (casa + controles privados), ainda não feitas.
-- p_until limita às que já passaram do horário (lembrete da noite).
create function casa_private.whatsapp_member_tasks(p_household uuid, p_member uuid, p_day date, p_until time default null)
returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('title',x.title,'emoji',x.emoji,'due_time',to_char(x.due_time,'HH24:MI')) order by x.due_time, x.title),'[]'::jsonb)
 from (
  select t.title, t.emoji, t.due_time
  from casa_private.assignments(p_household, p_day) a
  join public.casa_tasks t on t.id=a.task_id and t.active and t.deleted_at is null
  where a.effective_member_id=p_member
   and (p_until is null or t.due_time<=p_until)
   and not exists(select 1 from public.casa_completions c where c.task_id=t.id and c.occurrence_date=p_day)
  union all
  select t.title, t.emoji, t.due_time
  from public.casa_pair_controls g
  cross join lateral casa_private.pair_assignments(g.id, p_day) a
  join public.casa_pair_tasks t on t.id=a.task_id and t.active and t.deleted_at is null
  where g.household_id=p_household and p_member in (g.member_a, g.member_b)
   and a.effective_member_id=p_member
   and (p_until is null or t.due_time<=p_until)
   and not exists(select 1 from public.casa_pair_completions c where c.task_id=t.id and c.occurrence_date=p_day)
 ) x
$$;

-- Chamado pelo agendador (a cada minuto). Devolve só as mensagens que precisam sair agora.
-- Quando não há tarefa, registra o dia como "pulado" para não recalcular a cada minuto.
create function public.casa_whatsapp_due() returns jsonb language plpgsql security definer set search_path='' as $$
declare r record; k text; tasks jsonb; result jsonb:='[]'::jsonb;
begin
 for r in
  select c.member_id, c.phone, c.apikey, c.morning, c.evening, m.name, m.household_id, h.name as house_name,
         (now() at time zone h.timezone)::date as day, (now() at time zone h.timezone)::time as lt
  from casa_private.whatsapp_contacts c
  join public.casa_members m on m.id=c.member_id and m.is_active and m.user_id is not null
  join public.casa_households h on h.id=m.household_id
  where c.enabled
 loop
  continue when r.lt < '08:00' or r.lt >= '22:00';
  foreach k in array array['manha','noite'] loop
   continue when k='manha' and not (r.lt >= r.morning and r.lt < r.morning + interval '2 hours');
   continue when k='noite' and not (r.lt >= r.evening and r.lt < r.evening + interval '90 minutes');
   continue when exists(select 1 from casa_private.whatsapp_deliveries d where d.member_id=r.member_id and d.kind=k and d.day=r.day
     and (d.sent_at is not null or d.attempts>=3 or d.claimed_at>now()-interval '2 minutes'));
   tasks := casa_private.whatsapp_member_tasks(r.household_id, r.member_id, r.day, case when k='noite' then r.lt end);
   if jsonb_array_length(tasks)=0 then
    insert into casa_private.whatsapp_deliveries(member_id,kind,day,attempts,sent_at,skipped) values(r.member_id,k,r.day,0,now(),true)
    on conflict (member_id,kind,day) do update set sent_at=now(), skipped=true;
    continue;
   end if;
   result := result || jsonb_build_array(jsonb_build_object('member_id',r.member_id,'kind',k,'day',r.day,'phone',r.phone,'apikey',r.apikey,
     'name',r.name,'household_id',r.household_id,'house_name',r.house_name,'tasks',tasks));
  end loop;
 end loop;
 return result;
end $$;

create function public.casa_whatsapp_claim(p_member uuid, p_kind text, p_day date) returns boolean language plpgsql security definer set search_path='' as $$
declare claimed uuid;
begin
 insert into casa_private.whatsapp_deliveries(member_id,kind,day) values(p_member,p_kind,p_day)
 on conflict (member_id,kind,day) do update set claimed_at=now(), attempts=casa_private.whatsapp_deliveries.attempts+1
 where casa_private.whatsapp_deliveries.sent_at is null and casa_private.whatsapp_deliveries.attempts<3
   and casa_private.whatsapp_deliveries.claimed_at<now()-interval '2 minutes'
 returning member_id into claimed;
 return claimed is not null;
end $$;

create function public.casa_whatsapp_finish(p_member uuid, p_kind text, p_day date) returns void language sql security definer set search_path='' as $$
 update casa_private.whatsapp_deliveries set sent_at=now() where member_id=p_member and kind=p_kind and day=p_day
$$;

-- Teste: no máximo um por minuto por pessoa.
create function public.casa_whatsapp_test_contact(p_user uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare c record;
begin
 update casa_private.whatsapp_contacts w set last_test_at=now()
 from public.casa_members m
 where m.id=w.member_id and m.user_id=p_user and m.is_active
   and m.household_id=(select m2.household_id from public.casa_members m2 left join public.casa_user_preferences p on p.user_id=m2.user_id
       where m2.user_id=p_user and m2.is_active
       order by coalesce(m2.household_id=p.current_household_id,false) desc, coalesce(m2.household_id=p.default_household_id,false) desc, m2.created_at, m2.id limit 1)
   and (w.last_test_at is null or w.last_test_at < now()-interval '1 minute')
 returning w.phone, w.apikey, w.morning, w.evening, m.name into c;
 if c is null then return null; end if;
 return jsonb_build_object('phone',c.phone,'apikey',c.apikey,'name',c.name,'morning',to_char(c.morning,'HH24:MI'),'evening',to_char(c.evening,'HH24:MI'));
end $$;

-- Usadas pelo aplicativo (pessoa logada, casa em uso). A chave nunca volta para o aparelho.
create function casa_private.my_member() returns uuid language sql stable security definer set search_path='' as $$
 select id from public.casa_members where household_id=public.casa_my_household() and user_id=(select auth.uid()) and is_active limit 1
$$;
create function public.casa_whatsapp_settings() returns jsonb language sql stable security definer set search_path='' as $$
 select case when c.member_id is null then jsonb_build_object('configured',false,'morning','08:00','evening','20:00')
  else jsonb_build_object('configured',true,'enabled',c.enabled,'phone_end',right(c.phone,4),
       'morning',to_char(c.morning,'HH24:MI'),'evening',to_char(c.evening,'HH24:MI')) end
 from (select 1) one left join casa_private.whatsapp_contacts c on c.member_id=casa_private.my_member()
$$;
create function public.casa_whatsapp_save(p_phone text, p_apikey text, p_enabled boolean, p_morning time, p_evening time)
returns jsonb language plpgsql security definer set search_path='' as $$
declare m uuid:=casa_private.my_member(); v text; k text:=nullif(trim(coalesce(p_apikey,'')),''); old casa_private.whatsapp_contacts;
begin
 if m is null then raise exception 'Entre em uma casa e vincule seu perfil.'; end if;
 select * into old from casa_private.whatsapp_contacts where member_id=m;
 v := regexp_replace(coalesce(p_phone,''),'\D','','g');
 if v='' and old.member_id is not null then v := substr(old.phone,2); end if;
 if length(v) in (10,11) then v := '55'||v; end if;
 if v !~ '^[1-9][0-9]{9,14}$' then raise exception 'Número inválido. Use DDD + número, por exemplo 11 91234-5678.'; end if;
 if k is null then
  if old.member_id is null then raise exception 'Informe a chave (apikey) que o CallMeBot enviou no WhatsApp.'; end if;
  k := old.apikey;
 end if;
 if k !~ '^[A-Za-z0-9_-]{4,64}$' then raise exception 'Chave inválida. Copie só os números/letras que o CallMeBot enviou.'; end if;
 if p_morning is null or p_morning<'08:00' or p_morning>'12:00' then raise exception 'O resumo da manhã deve ser entre 08:00 e 12:00.'; end if;
 if p_evening is null or p_evening<'17:00' or p_evening>'21:30' then raise exception 'O lembrete da noite deve ser entre 17:00 e 21:30.'; end if;
 insert into casa_private.whatsapp_contacts(member_id,phone,apikey,enabled,morning,evening,updated_at)
 values(m,'+'||v,k,coalesce(p_enabled,true),p_morning,p_evening,now())
 on conflict (member_id) do update set phone=excluded.phone, apikey=excluded.apikey, enabled=excluded.enabled,
   morning=excluded.morning, evening=excluded.evening, updated_at=now();
 return public.casa_whatsapp_settings();
end $$;
create function public.casa_whatsapp_remove() returns void language sql security definer set search_path='' as $$
 delete from casa_private.whatsapp_contacts where member_id=casa_private.my_member()
$$;

do $$
declare f record;
begin
 for f in select p.oid::regprocedure as signature, p.proname as name, n.nspname as ns from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where (n.nspname='public' and p.proname like 'casa_whatsapp_%') or (n.nspname='casa_private' and p.proname in ('whatsapp_member_tasks','my_member'))
 loop
  execute format('revoke all on function %s from public,anon,authenticated',f.signature);
  if f.name in ('casa_whatsapp_settings','casa_whatsapp_save','casa_whatsapp_remove') then
   execute format('grant execute on function %s to authenticated',f.signature);
  elsif f.ns='public' then
   execute format('grant execute on function %s to service_role',f.signature);
  end if;
 end loop;
end $$;
