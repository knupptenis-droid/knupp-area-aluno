-- =====================================================================
-- KNUPP TÊNIS · ÁREA DO ALUNO v13 · LOCAIS DAS AULAS
-- Local de cada aluno (ex.: condomínio) e local de cada horário de reposição.
-- ATUALIZAÇÃO QUE NÃO APAGA NADA. Precisa da v12 já rodada.
-- =====================================================================

alter table public.alunos   add column if not exists local text;
alter table public.horarios add column if not exists local text;

-- grava o local de um aluno ou de um horário (vazio = local principal)
create or replace function public.admin_definir_local(p_tipo text, p_id bigint, p_local text) returns json
language plpgsql as $$
declare v text := nullif(trim(coalesce(p_local, '')), '');
begin
  if p_tipo = 'aluno' then
    update public.alunos set local = v where id = p_id;
  elsif p_tipo = 'horario' then
    update public.horarios set local = v where id = p_id;
  else
    return json_build_object('ok', false);
  end if;
  return json_build_object('ok', found);
end $$;

-- mapa de locais para o painel
create or replace function public.admin_locais_mapa() returns json
language sql as $$
  select json_build_object(
    'alunos',   (select coalesce(json_object_agg(a.id, a.local), '{}') from public.alunos a where a.local is not null),
    'horarios', (select coalesce(json_object_agg(h.id, h.local), '{}') from public.horarios h
                  where h.local is not null and h.data >= public.hoje_br() - 60));
$$;

-- área do aluno com os locais
create or replace function public.aluno_area_v13(p_whatsapp text) returns json
language plpgsql as $$
declare v_base jsonb;
begin
  v_base := public.aluno_area_v10(p_whatsapp)::jsonb;
  if not coalesce((v_base ->> 'ok')::boolean, false) then return v_base::json; end if;
  return (v_base || jsonb_build_object('locais', jsonb_build_object(
    'alunos', (select coalesce(jsonb_object_agg(a.id, a.local), '{}'::jsonb) from public.alunos a
                where a.local is not null
                  and a.id in (select (x ->> 'id')::bigint from jsonb_array_elements(coalesce(v_base -> 'alunos', '[]'::jsonb)) x)),
    'horarios', (select coalesce(jsonb_object_agg(h.id, h.local), '{}'::jsonb) from public.horarios h
                where h.local is not null and h.data >= public.hoje_br() - 60)
  )))::json;
end $$;

notify pgrst, 'reload schema';
