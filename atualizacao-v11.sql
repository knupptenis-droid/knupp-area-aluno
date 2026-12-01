-- =====================================================================
-- KNUPP TÊNIS · ÁREA DO ALUNO v11 · ABA NÚMEROS
-- Ficha completa do aluno, entradas e saídas com motivo, ex-alunos,
-- alerta de quem pode sair, ocupação das turmas, aniversariantes.
-- ATUALIZAÇÃO QUE NÃO APAGA NADA. Precisa da v10 já rodada.
-- =====================================================================

alter table public.alunos add column if not exists nascimento   date;
alter table public.alunos add column if not exists origem       text;
alter table public.alunos add column if not exists objetivo     text;
alter table public.alunos add column if not exists saiu_em      date;
alter table public.alunos add column if not exists motivo_saida text;
alter table public.alunos add column if not exists obs_saida    text;
alter table public.alunos add column if not exists voltar_em    date;
alter table public.alunos add column if not exists ex_cadastro  boolean not null default false;

-- tudo que a aba Números precisa, numa chamada só
create or replace function public.admin_numeros() returns json
language plpgsql as $$
declare v_hoje date := public.hoje_br(); v_mes date := date_trunc('month', public.hoje_br())::date;
begin
  perform public.gerar_mensalidades(v_hoje);
  return json_build_object(
    'hoje', v_hoje,
    'alunos', (select coalesce(json_agg(json_build_object(
        'id', a.id, 'nome', a.nome, 'whatsapp', a.whatsapp, 'ativo', a.ativo, 'nivel_ids', a.nivel_ids,
        'valor_mensal', a.valor_mensal, 'responsavel', a.responsavel, 'observacao', a.observacao,
        'aluno_desde', a.aluno_desde, 'criado_em', a.criado_em::date, 'nascimento', a.nascimento, 'origem', a.origem, 'objetivo', a.objetivo,
        'saiu_em', a.saiu_em, 'motivo_saida', a.motivo_saida, 'obs_saida', a.obs_saida, 'voltar_em', a.voltar_em, 'ex_cadastro', a.ex_cadastro,
        'em_dia', public.em_dia(a.id),
        'plano_ate', public.plano_ativo_ate(a.id),
        'plano_nome', (select split_part(m.observacao, ' #', 1) from public.mensalidades m where m.aluno_id = a.id and m.plano is not null and m.status = 'pago'
                        order by m.competencia desc limit 1),
        'turma_ids', (select coalesce(json_agg(ta.turma_id), '[]') from public.turma_alunos ta where ta.aluno_id = a.id),
        'presencas', (select coalesce(json_agg(json_build_object('data', x.data, 'status', x.status) order by x.data desc), '[]') from (
                        select au.data, p.status from public.presencas p join public.aulas au on au.id = p.aula_id
                         where p.aluno_id = a.id and au.status = 'realizada' order by au.data desc limit 6) x),
        'subidas', (select coalesce(json_agg(json_build_object('em', s.em::date, 'para', s.para) order by s.em), '[]') from public.nivel_subidas s where s.aluno_id = a.id),
        'planos', (select coalesce(json_agg(json_build_object('nome', p.itens -> 0 ->> 'nome', 'em', coalesce(p.pago_em, p.criado_em)::date) order by p.id), '[]')
                     from public.pedidos p where p.aluno_id = a.id and p.tipo = 'plano' and p.status in ('pago','separado','entregue'))
      ) order by a.nome), '[]') from public.alunos a),
    'financeiro', (select coalesce(json_agg(json_build_object('mes', to_char(competencia, 'YYYY-MM'), 'previsto', previsto, 'recebido', recebido) order by competencia), '[]') from (
        select competencia, sum(valor) filter (where status <> 'isento') as previsto, sum(valor) filter (where status = 'pago') as recebido
          from public.mensalidades where competencia >= v_mes - interval '11 months' and competencia <= v_mes group by competencia) f),
    'atraso', (select json_build_object('valor', coalesce(sum(m.valor + public.mens_multa(m)), 0), 'alunos', count(distinct m.aluno_id))
                 from public.mensalidades m where public.mens_atrasada(m)),
    'a_receber', (select coalesce(sum(valor), 0) from public.mensalidades where competencia = v_mes and status in ('pendente','informado')),
    'turmas', (select coalesce(json_agg(json_build_object('id', t.id, 'nome', t.nome, 'dia_semana', t.dia_semana, 'hora', t.hora, 'nivel_id', t.nivel_id,
        'capacidade', t.capacidade, 'aluno_ids', (select coalesce(json_agg(ta.aluno_id), '[]') from public.turma_alunos ta join public.alunos a on a.id = ta.aluno_id
                                                    where ta.turma_id = t.id and a.ativo)) order by t.dia_semana, t.hora), '[]')
        from public.turmas t where t.ativo)
  );
end $$;

-- ficha: dados extras
create or replace function public.admin_aluno_ficha(p_id bigint, p_nascimento date default null, p_origem text default null,
  p_objetivo text default null, p_aluno_desde date default null) returns json
language plpgsql as $$
begin
  update public.alunos set nascimento = p_nascimento, origem = nullif(btrim(p_origem), ''), objetivo = nullif(btrim(p_objetivo), ''),
         aluno_desde = coalesce(p_aluno_desde, aluno_desde) where id = p_id;
  return json_build_object('ok', found);
end $$;

-- aluno saiu (guarda data e motivo) / voltou
create or replace function public.admin_aluno_saida(p_id bigint, p_saiu date default null, p_motivo text default null,
  p_obs text default null, p_voltar date default null) returns json
language plpgsql as $$
begin
  update public.alunos set ativo = false, saiu_em = coalesce(p_saiu, public.hoje_br()), motivo_saida = nullif(btrim(p_motivo), ''),
         obs_saida = nullif(btrim(p_obs), ''), voltar_em = p_voltar where id = p_id;
  return json_build_object('ok', found);
end $$;

create or replace function public.admin_aluno_voltou(p_id bigint) returns json
language plpgsql as $$
begin
  update public.alunos set ativo = true, saiu_em = null, motivo_saida = null, obs_saida = null, voltar_em = null,
         observacao = concat_ws(' · ', nullif(observacao, ''), 'Voltou em ' || to_char(public.hoje_br(), 'MM/YYYY')) where id = p_id;
  return json_build_object('ok', found);
end $$;

-- cadastro rápido de quem saiu antes do sistema
create or replace function public.admin_ex_aluno(p_nome text, p_whatsapp text default null, p_entrou date default null,
  p_saiu date default null, p_motivo text default null, p_obs text default null, p_voltar date default null) returns json
language plpgsql as $$
declare v_id bigint;
begin
  if coalesce(btrim(p_nome), '') = '' then return json_build_object('ok', false, 'motivo', 'nome'); end if;
  insert into public.alunos (nome, whatsapp, wpp_chave, ativo, ex_cadastro, aluno_desde, saiu_em, motivo_saida, obs_saida, voltar_em)
  values (btrim(p_nome), case when nullif(p_whatsapp, '') is not null then public.wpp_numero(p_whatsapp) end,
          case when nullif(p_whatsapp, '') is not null then public.wpp_chave(p_whatsapp) end,
          false, true, p_entrou, p_saiu, nullif(btrim(p_motivo), ''), nullif(btrim(p_obs), ''), p_voltar)
  returning id into v_id;
  return json_build_object('ok', true, 'id', v_id);
end $$;

notify pgrst, 'reload schema';
