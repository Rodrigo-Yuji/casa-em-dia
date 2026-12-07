-- Desfazer no aviso de lixo:
--  * 'undo'   → quem marcou "Já tirei" desfaz em até 24 h (o aviso reabre com a mesma pessoa, sem novo aviso;
--               se já existe outro aviso aberto do mesmo lixo, o registro marcado por engano é apagado).
--  * 'cancel' → quem apertou "Lixo cheio" por engano cancela o aviso aberto.
create or replace function public.casa_alert_update(p_alert uuid, p_action text) returns jsonb language plpgsql security definer set search_path='' as $$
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
   update public.casa_alerts set done_by=null, done_at=null where id=a.id;
  end if;
  return public.casa_alerts();
 end if;
 if a.done_at is not null then return public.casa_alerts(); end if;
 if p_action='done' then
  update public.casa_alerts set done_by=me, done_at=now() where id=a.id;
 elsif p_action='claim' then
  update public.casa_alerts set assignee_id=me, notified_member=me, notified_at=now() where id=a.id;
 elsif p_action='pass' then
  if a.assignee_id is distinct from me then raise exception 'Só a pessoa da vez pode passar o aviso.'; end if;
  nxt := casa_private.alert_pick(h, a.kind, me);
  if nxt is null then raise exception 'Não há mais ninguém disponível agora.'; end if;
  update public.casa_alerts set assignee_id=nxt where id=a.id;
 elsif p_action='cancel' then
  if a.reported_by is distinct from me then raise exception 'Só quem avisou pode cancelar.'; end if;
  delete from public.casa_alerts where id=a.id;
 else raise exception 'Ação inválida.'; end if;
 return public.casa_alerts();
end $$;
revoke all on function public.casa_alert_update(uuid,text) from public,anon;
grant execute on function public.casa_alert_update(uuid,text) to authenticated;
