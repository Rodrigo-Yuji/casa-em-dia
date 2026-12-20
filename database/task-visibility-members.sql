-- "Quem vê": qualquer conjunto de moradores, no lugar de grupos de duas pessoas.
alter table public.casa_pair_controls add column members uuid[];
update public.casa_pair_controls set members=array(select x from unnest(array[member_a,member_b]) x where x is not null order by x);
alter table public.casa_pair_controls alter column members set not null, alter column member_a drop not null, add constraint casa_pair_controls_members_check check (cardinality(members)>0);
create unique index casa_pair_controls_members_idx on public.casa_pair_controls(household_id,members);
comment on column public.casa_pair_controls.member_a is 'Sem uso: ver members';
comment on column public.casa_pair_controls.member_b is 'Sem uso: ver members';

-- Troca pontual nas funções existentes; falha se algum trecho não for encontrado.
create function pg_temp.patch(f text, pat text, rep text) returns void language plpgsql as $$
declare s text:=pg_get_functiondef(f::regprocedure); o text:=regexp_replace(s,pat,rep,'g');
begin if o=s then raise exception 'sem mudança em %: %',f,pat; end if; execute o; end $$;
select pg_temp.patch('casa_private.pair_assignments(uuid,date)','select g\.member_a from public\.casa_pair_controls g where g\.id=p_control union all select g\.member_b from','select unnest(g.members) from');
-- Viagem marcada na casa vale também para as tarefas privadas.
select pg_temp.patch('casa_private.pair_assignments(uuid,date)','public\.casa_pair_absences a where a\.control_id=p_control and ','public.casa_absences a where ');
select pg_temp.patch('public.casa_pair_complete_task(uuid,uuid,date,uuid)','public\.casa_pair_absences where control_id=g\.id and ','public.casa_absences where ');
select pg_temp.patch('public.casa_pair_complete_task(uuid,uuid,date,uuid)','Encerre a ausência neste controle','Encerre sua ausência');
select pg_temp.patch('public.casa_pair_snapshot(uuid)','m\.id in\(g\.member_a,g\.member_b\)','m.id=any(g.members)');
select pg_temp.patch('public.casa_pair_snapshot(uuid)','public\.casa_pair_absences a where a\.control_id=g\.id','public.casa_absences a where a.member_id=any(g.members)');
select pg_temp.patch('public.casa_pair_can_access(uuid)','m\.id in\(g\.member_a,g\.member_b\)','m.id=any(g.members) ');
select pg_temp.patch('casa_private.whatsapp_member_tasks(uuid,uuid,date,time)','p_member in \(g\.member_a, g\.member_b\)','p_member=any(g.members)');
select pg_temp.patch('public.casa_pair_save_task(uuid,jsonb)','\(assignee is distinct from g\.member_a and assignee is distinct from g\.member_b\)','not (assignee=any(g.members))');
select pg_temp.patch('public.casa_household_remove_member(uuid)','m\.id in\(g\.member_a,g\.member_b\)\s+and other\.id=case when g\.member_a=m\.id then g\.member_b else g\.member_a end','m.id=any(g.members) and other.id=any(g.members) and other.id<>m.id');
select pg_temp.patch('public.casa_pair_list()','and public\.casa_pair_can_access\(g\.id\)','and public.casa_pair_can_access(g.id) and exists(select 1 from public.casa_pair_tasks t where t.control_id=g.id and t.deleted_at is null)');
-- Conclusões copiadas de uma tarefa privada não dão pontos.
select pg_temp.patch('casa_private.member_points(uuid)','where c\.completed_by=p_member','where c.completed_by=p_member and not c.exempt');
select pg_temp.patch('casa_private.check_after()','if cur is null then return new; end if;','if cur is null or current_setting(''casa.moving'',true)=''1'' then return new; end if;');
drop function public.casa_pair_create(text,uuid);
drop function public.casa_pair_save_absence(uuid,uuid,date,date,text);
drop function public.casa_pair_end_absence(uuid,uuid);

-- Salva a tarefa para a casa toda (p_members nulo) ou só para alguns moradores.
-- Se quem vê mudou, a tarefa e as vinculadas a ela são recriadas no novo grupo, com o histórico.
create function public.casa_save_task_for(p_task jsonb, p_members uuid[]) returns void language plpgsql security definer set search_path to '' as $$
declare h uuid:=public.casa_my_household(); me uuid:=casa_private.my_member(); ms uuid[]; target uuid; cur uuid; tid uuid:=(p_task->>'id')::uuid;
 in_house boolean; rows jsonb; comps jsonb; map jsonb; r jsonb; task jsonb:=p_task;
begin
 if h is null or me is null then raise exception 'Entre em uma casa.'; end if;
 perform 1 from public.casa_households where id=h for update;
 if p_members is not null then
  ms:=array(select distinct x from unnest(p_members) x order by x);
  if not (me=any(ms)) then raise exception 'Você precisa estar entre quem vê a tarefa.'; end if;
  if exists(select 1 from unnest(ms) x where not exists(select 1 from public.casa_members m where m.id=x and m.household_id=h and m.is_active)) then raise exception 'Escolha moradores desta casa.'; end if;
  insert into public.casa_pair_controls(household_id,name,members,created_by) values(h,'Privada',ms,auth.uid()) on conflict(household_id,members) do nothing;
  select id into target from public.casa_pair_controls where household_id=h and members=ms;
 end if;
 if tid is not null then
  select exists(select 1 from public.casa_tasks where id=tid and household_id=h and deleted_at is null) into in_house;
  if not in_house then
   select t.control_id into cur from public.casa_pair_tasks t join public.casa_pair_controls g on g.id=t.control_id where t.id=tid and g.household_id=h and t.deleted_at is null and public.casa_pair_can_access(g.id);
   if cur is null then raise exception 'Tarefa indisponível.'; end if;
  end if;
  if cur is distinct from target then
   if in_house then
    with recursive c(id) as (select tid union select t.id from c join public.casa_tasks x on x.id=c.id join public.casa_tasks t on t.after_task_id=c.id or t.id=x.after_task_id where t.deleted_at is null)
    select jsonb_agg(to_jsonb(t)),jsonb_object_agg(t.id,gen_random_uuid()) into rows,map from public.casa_tasks t join c on c.id=t.id;
    select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) into comps from public.casa_completions x where map ? x.task_id::text;
   else
    with recursive c(id) as (select tid union select t.id from c join public.casa_pair_tasks x on x.id=c.id join public.casa_pair_tasks t on t.after_task_id=c.id or t.id=x.after_task_id where t.deleted_at is null)
    select jsonb_agg(to_jsonb(t)),jsonb_object_agg(t.id,gen_random_uuid()) into rows,map from public.casa_pair_tasks t join c on c.id=t.id;
    select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) into comps from public.casa_pair_completions x where map ? x.task_id::text;
   end if;
   perform set_config('casa.moving','1',true);
   -- Primeiro sem vínculo, depois liga as tarefas entre si.
   for r in select * from jsonb_array_elements(rows) loop
    if target is null then
     insert into public.casa_tasks(id,household_id,title,emoji,assignee_id,starts_on,due_time,recurrence,interval_days,duration_minutes,active,created_at,description)
     values((map->>(r->>'id'))::uuid,h,r->>'title',r->>'emoji',(r->>'assignee_id')::uuid,(r->>'starts_on')::date,(r->>'due_time')::time,case when r->>'recurrence'='after' then 'daily' else r->>'recurrence' end,(r->>'interval_days')::integer,(r->>'duration_minutes')::integer,(r->>'active')::boolean,(r->>'created_at')::timestamptz,r->>'description');
    else
     insert into public.casa_pair_tasks(id,control_id,title,emoji,assignee_id,starts_on,due_time,recurrence,interval_days,duration_minutes,active,created_at,description)
     values((map->>(r->>'id'))::uuid,target,r->>'title',r->>'emoji',case when (r->>'assignee_id')::uuid=any(ms) then (r->>'assignee_id')::uuid else me end,(r->>'starts_on')::date,(r->>'due_time')::time,case when r->>'recurrence'='after' then 'daily' else r->>'recurrence' end,(r->>'interval_days')::integer,(r->>'duration_minutes')::integer,(r->>'active')::boolean,(r->>'created_at')::timestamptz,r->>'description');
    end if;
   end loop;
   for r in select * from jsonb_array_elements(rows) x where x->>'recurrence'='after' loop
    if target is null then update public.casa_tasks set recurrence='after',after_task_id=(map->>(r->>'after_task_id'))::uuid,after_days=(r->>'after_days')::integer where id=(map->>(r->>'id'))::uuid and map ? (r->>'after_task_id');
    else update public.casa_pair_tasks set recurrence='after',after_task_id=(map->>(r->>'after_task_id'))::uuid,after_days=(r->>'after_days')::integer where id=(map->>(r->>'id'))::uuid and map ? (r->>'after_task_id'); end if;
    -- A anterior já tinha sido excluída: sem vínculo possível, fica arquivada em vez de virar diária.
    if not map ? (r->>'after_task_id') then
     if target is null then update public.casa_tasks set active=false where id=(map->>(r->>'id'))::uuid; else update public.casa_pair_tasks set active=false where id=(map->>(r->>'id'))::uuid; end if;
    end if;
   end loop;
   perform set_config('casa.moving','',true);
   if target is null then
    insert into public.casa_completions(household_id,task_id,task_title,occurrence_date,original_member_id,completed_by,completed_at,exempt)
    select h,(map->>(x->>'task_id'))::uuid,x->>'task_title',(x->>'occurrence_date')::date,(x->>'original_member_id')::uuid,(x->>'completed_by')::uuid,(x->>'completed_at')::timestamptz,true from jsonb_array_elements(comps) x;
   else
    insert into public.casa_pair_completions(control_id,task_id,task_title,occurrence_date,original_member_id,completed_by,completed_at)
    select target,(map->>(x->>'task_id'))::uuid,x->>'task_title',(x->>'occurrence_date')::date,(x->>'original_member_id')::uuid,(x->>'completed_by')::uuid,(x->>'completed_at')::timestamptz from jsonb_array_elements(comps) x;
   end if;
   if in_house then update public.casa_tasks set active=false,deleted_at=now() where map ? id::text;
   else update public.casa_pair_tasks set active=false,deleted_at=now() where map ? id::text; end if;
   task:=task||jsonb_build_object('id',map->>tid::text);
   if map ? (task->>'after_task_id') then task:=task||jsonb_build_object('after_task_id',map->>(task->>'after_task_id')); end if;
  end if;
 end if;
 if target is null then perform public.casa_save_task(task); else perform public.casa_pair_save_task(target,task); end if;
end $$;
revoke all on function public.casa_save_task_for(jsonb,uuid[]) from public, anon;
grant execute on function public.casa_save_task_for(jsonb,uuid[]) to authenticated;
