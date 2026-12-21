-- =====================================================================
-- KNUPP TÊNIS · ÁREA DO ALUNO v22 · AVISOS NO TELEGRAM
-- Monta o texto da notificação que o servidor manda para o seu Telegram
-- quando o aluno pede reposição, compra, informa pagamento etc.
-- ATUALIZAÇÃO QUE NÃO APAGA NADA. Precisa da v21 já rodada.
-- =====================================================================

create or replace function public.tg_esc(p text) returns text
language sql immutable as $$ select replace(replace(replace(coalesce(p, ''), '&', '&amp;'), '<', '&lt;'), '>', '&gt;') $$;

create or replace function public.tg_dia(d date) returns text
language sql immutable as $$
  select (array['dom','seg','ter','qua','qui','sex','sáb'])[extract(dow from d)::int + 1] || ' ' || to_char(d, 'DD/MM') $$;

create or replace function public.tg_hora(h time) returns text
language sql immutable as $$ select replace(to_char(h, 'HH24"h"MI'), 'h00', 'h') $$;

create or replace function public.tg_mes(d date) returns text
language sql immutable as $$
  select (array['janeiro','fevereiro','março','abril','maio','junho','julho','agosto','setembro','outubro','novembro','dezembro'])[extract(month from d)::int] $$;

create or replace function public.tg_brl(v numeric) returns text
language sql immutable as $$ select 'R$ ' || replace(replace(replace(to_char(coalesce(v, 0), 'FM999G999G990D00'), ',', '#'), '.', ','), '#', '.') $$;

-- p_fn: ação do aluno · p_args: o que ele mandou · p_res: resposta da ação
create or replace function public.notif_texto(p_fn text, p_whatsapp text, p_args jsonb, p_res jsonb) returns text
language plpgsql stable as $$
declare v_tipo text; v_tipos jsonb; v_txt text; v_nome text; r record; v_n int;
begin
  if coalesce((p_res ->> 'ok')::boolean, false) is not true then return null; end if;
  v_tipo := case p_fn when 'aluno_reservar' then 'reposicao' when 'aluno_cancelar' then 'cancelou'
                      when 'aluno_informar_pagamento' then 'pagamento' when 'aluno_pagar_cartao' then 'pagamento'
                      when 'aluno_informar_pedido' then 'pagamento' when 'aluno_criar_pedido' then 'compra'
                      when 'aluno_indicar' then 'indicacao' end;
  if v_tipo is null then return null; end if;
  select valor into v_tipos from public.config where chave = 'telegram_tipos';
  if v_tipos is not null and jsonb_typeof(v_tipos) = 'array' and not (v_tipos ? v_tipo) then return null; end if;

  if p_fn = 'aluno_reservar' then
    select a.nome, h.data, h.hora into r from public.alunos a, public.horarios h
     where a.id = (p_args ->> 'p_aluno_id')::bigint and h.id = (p_args ->> 'p_horario_id')::bigint;
    if not found then return null; end if;
    v_txt := '🎾 <b>Pedido de reposição</b>' || chr(10) || public.tg_esc(r.nome) || ' · ' || public.tg_dia(r.data) || ' às ' || public.tg_hora(r.hora)
             || chr(10) || 'Confirme em Reposições.';

  elsif p_fn = 'aluno_cancelar' then
    select a.nome, h.data, h.hora into r from public.reservas x join public.alunos a on a.id = x.aluno_id join public.horarios h on h.id = x.horario_id
     where x.id = (p_args ->> 'p_reserva_id')::bigint;
    if not found then return null; end if;
    v_txt := '↩️ <b>Reposição cancelada pelo aluno</b>' || chr(10) || public.tg_esc(r.nome) || ' · ' || public.tg_dia(r.data) || ' às ' || public.tg_hora(r.hora)
             || case when (p_res ->> 'perdeu_credito')::boolean then chr(10) || '(já estava confirmada: perdeu o crédito)' else '' end;

  elsif p_fn = 'aluno_informar_pagamento' then
    select a.nome, m.competencia, m.valor into r from public.mensalidades m join public.alunos a on a.id = m.aluno_id where m.id = (p_args ->> 'p_mensalidade')::bigint;
    if not found then return null; end if;
    v_txt := '💸 <b>Pagamento informado (PIX)</b>' || chr(10) || public.tg_esc(r.nome) || ' · mensalidade de ' || public.tg_mes(r.competencia)
             || ' · ' || public.tg_brl(r.valor) || chr(10) || 'Confira no banco e marque como pago no Financeiro.';

  elsif p_fn = 'aluno_pagar_cartao' then
    select a.nome, m.competencia, m.observacao into r from public.mensalidades m join public.alunos a on a.id = m.aluno_id where m.id = (p_args ->> 'p_mensalidade')::bigint;
    if not found then return null; end if;
    v_txt := '💳 <b>Vai pagar no cartão na aula</b>' || chr(10) || public.tg_esc(r.nome) || ' · mensalidade de ' || public.tg_mes(r.competencia)
             || coalesce(' · ' || public.tg_esc(substring(r.observacao from 'R\$ [0-9.,]+')), '');

  elsif p_fn in ('aluno_criar_pedido', 'aluno_informar_pedido') then
    select p.id, p.tipo, p.total, p.pagamento, p.itens, p.status, a.nome into r from public.pedidos p join public.alunos a on a.id = p.aluno_id
     where p.id = coalesce((p_res ->> 'pedido_id')::bigint, (p_args ->> 'p_pedido')::bigint);
    if not found then return null; end if;
    v_n := jsonb_array_length(coalesce(r.itens, '[]'::jsonb));
    v_nome := case r.tipo
      when 'plano' then coalesce(r.itens -> 0 ->> 'nome', 'Plano') || coalesce(' · ' || (r.itens -> 0 ->> 'opcoes'), '')
      when 'aulas' then case when coalesce((r.itens -> 0 ->> 'qtd')::int, 1) = 1 then '1 aula avulsa' else (r.itens -> 0 ->> 'qtd') || ' aulas avulsas' end
      else coalesce(r.itens -> 0 ->> 'nome', 'Pedido') || case when v_n > 1 then ' + ' || (v_n - 1) || case when v_n = 2 then ' item' else ' itens' end else '' end end;
    if p_fn = 'aluno_criar_pedido' then
      v_txt := case r.tipo when 'plano' then '⭐ <b>Fechou plano</b>' when 'aulas' then '🎟️ <b>Compra de aula</b>' else '🛍️ <b>Pedido na loja</b>' end
               || chr(10) || public.tg_esc(r.nome) || ' · ' || public.tg_esc(v_nome) || chr(10) || public.tg_brl(r.total)
               || ' · ' || case when r.pagamento = 'cartao' then 'cartão' else 'PIX' end || ' · pedido #' || r.id;
    else
      v_txt := '💸 <b>Pagamento informado</b>' || chr(10) || public.tg_esc(r.nome) || ' · ' || public.tg_esc(v_nome) || chr(10)
               || public.tg_brl(r.total) || ' · pedido #' || r.id || chr(10) || 'Confira no banco e clique em Recebi na Loja.';
    end if;

  elsif p_fn = 'aluno_indicar' then
    select a.nome into v_nome from public.alunos a where a.id = (p_args ->> 'p_aluno_id')::bigint;
    v_txt := '🤝 <b>Nova indicação</b>' || chr(10) || public.tg_esc(v_nome) || ' indicou ' || public.tg_esc(p_args ->> 'p_nome')
             || coalesce(' · ' || public.tg_esc(p_args ->> 'p_wpp_amigo'), '');
  end if;
  return v_txt;
end $$;

-- painel: guarda o chat do Telegram
create or replace function public.admin_telegram_chat(p_chat text) returns json
language plpgsql as $$
begin
  if p_chat is null then delete from public.config where chave = 'telegram_chat';
  else insert into public.config (chave, valor) values ('telegram_chat', to_jsonb(p_chat))
       on conflict (chave) do update set valor = excluded.valor; end if;
  return json_build_object('ok', true);
end $$;

create or replace function public.telegram_chat() returns text
language sql stable as $$ select valor #>> '{}' from public.config where chave = 'telegram_chat' $$;

notify pgrst, 'reload schema';
