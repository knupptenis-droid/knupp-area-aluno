-- =====================================================================
-- KNUPP TÊNIS · ÁREA DO ALUNO v23 · HISTÓRICO DAS REPOSIÇÕES
-- Mostra, para cada crédito de cada aluno, quando e onde ele foi usado
-- (e as tentativas que foram canceladas no caminho).
-- SÓ LEITURA: NÃO ALTERA NADA NO BANCO. Precisa da v22 já rodada.
-- =====================================================================

create or replace function public.admin_creditos_historico() returns json
language sql stable as $$
  select coalesce(json_agg(x order by x.ordem desc), '[]'::json) from (
    select c.id, c.aluno_id, a.nome, a.ativo, c.origem, c.tipo, c.motivo, c.criado_em, c.expira_em,
      case when c.status = 'disponivel' and c.expira_em <= now() then 'vencido' else c.status end as status,
      (select json_agg(json_build_object('id', r.id, 'data', h.data, 'hora', h.hora, 'local', h.local,
                'status', r.status, 'pedido_em', r.criado_em, 'perdeu', r.perdeu_credito, 'atualizado_em', r.atualizado_em)
              order by r.criado_em)
         from public.reservas r join public.horarios h on h.id = r.horario_id
        where r.credito_id = c.id or r.id = c.reserva_id) as reservas,
      greatest(c.atualizado_em, c.criado_em) as ordem
    from public.creditos c join public.alunos a on a.id = c.aluno_id
    where c.status <> 'removido'
  ) x;
$$;

notify pgrst, 'reload schema';
