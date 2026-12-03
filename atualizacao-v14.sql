-- =====================================================================
-- KNUPP TÊNIS · ÁREA DO ALUNO v14 · TURMAS COM MAIS DE UM NÍVEL
-- Cada turma pode ter vários níveis. Nenhum marcado = todos os níveis.
-- ATUALIZAÇÃO QUE NÃO APAGA NADA. Precisa da v13 já rodada.
-- =====================================================================

alter table public.turmas add column if not exists nivel_ids int[] not null default '{}';

-- as turmas que já existem ficam com o nível que já tinham
update public.turmas set nivel_ids = array[nivel_id]
 where nivel_id is not null and coalesce(array_length(nivel_ids, 1), 0) = 0;

-- salvar turma agora aceita vários níveis (p_nivel_ids)
drop function if exists public.admin_salvar_turma(bigint, text, int, time, int, int, bigint[], boolean);
create or replace function public.admin_salvar_turma(p_id bigint default null, p_nome text default null, p_dia int default 1, p_hora time default '18:00',
  p_nivel_id int default null, p_capacidade int default 4, p_aluno_ids bigint[] default null, p_ativo boolean default true,
  p_nivel_ids int[] default null) returns json
language plpgsql as $$
declare v_id bigint; v_niv int[];
begin
  if p_nivel_ids is not null then
    v_niv := (select coalesce(array_agg(distinct x order by x), '{}') from unnest(p_nivel_ids) x where x is not null);
  elsif p_nivel_id is not null then
    v_niv := array[p_nivel_id];
  else
    v_niv := '{}';
  end if;
  if p_id is null then
    insert into public.turmas (nome, dia_semana, hora, nivel_id, nivel_ids, capacidade, ativo)
    values (nullif(btrim(p_nome), ''), p_dia, p_hora, v_niv[1], v_niv, coalesce(p_capacidade, 4), coalesce(p_ativo, true)) returning id into v_id;
  else
    update public.turmas set nome = nullif(btrim(p_nome), ''), dia_semana = p_dia, hora = p_hora, nivel_id = v_niv[1], nivel_ids = v_niv,
           capacidade = coalesce(p_capacidade, 4), ativo = coalesce(p_ativo, true) where id = p_id returning id into v_id;
  end if;
  if v_id is not null and p_aluno_ids is not null then
    delete from public.turma_alunos where turma_id = v_id;
    insert into public.turma_alunos (turma_id, aluno_id) select v_id, unnest(p_aluno_ids) on conflict do nothing;
  end if;
  return json_build_object('ok', v_id is not null, 'id', v_id);
end $$;

-- painel: locais + níveis de cada turma
create or replace function public.admin_locais_mapa() returns json
language sql as $$
  select json_build_object(
    'alunos',   (select coalesce(json_object_agg(a.id, a.local), '{}') from public.alunos a where a.local is not null),
    'horarios', (select coalesce(json_object_agg(h.id, h.local), '{}') from public.horarios h
                  where h.local is not null and h.data >= public.hoje_br() - 60),
    'turmas_niveis', (select coalesce(json_object_agg(t.id, t.nivel_ids), '{}') from public.turmas t));
$$;

-- área do aluno: locais + níveis de cada turma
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
                where h.local is not null and h.data >= public.hoje_br() - 60),
    'turmas_niveis', (select coalesce(jsonb_object_agg(t.id, to_jsonb(t.nivel_ids)), '{}'::jsonb) from public.turmas t)
  )))::json;
end $$;

notify pgrst, 'reload schema';
