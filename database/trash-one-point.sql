-- Tirar o lixo cheio vale 1 ponto, sem bônus por rapidez. Igual a alertPoints() em app.js.
do $$
declare f text; def text;
begin
 foreach f in array array['casa_private.member_points(uuid)','casa_private.period_scores(uuid,date,date)'] loop
  def:=pg_get_functiondef(f::regprocedure);
  if position('2 + case when a.done_at-a.created_at<=interval ''60 minutes'' then 1 else 0 end' in def)=0 then raise exception 'pattern not found in %',f; end if;
  execute replace(def,'2 + case when a.done_at-a.created_at<=interval ''60 minutes'' then 1 else 0 end','1');
 end loop;
end $$;
