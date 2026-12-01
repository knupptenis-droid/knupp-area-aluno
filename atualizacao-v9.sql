-- =====================================================================
-- ÁREA DO ALUNO · ATUALIZAÇÃO v9 — estoque da loja
-- Rode UMA vez no SQL Editor do Supabase (não apaga nada).
--  • Cada combinação (ex.: "Preta / M / Masculino") pode ter uma quantidade.
--    Sem quantidade = venda livre. Quantidade 0 = esgotado.
--  • Quando você marca um pedido da loja como Pago (ou Separado/Entregue),
--    o estoque baixa sozinho. Se cancelar depois, volta.
--  • Combinação que chega a 0 fica indisponível para os alunos na hora.
-- =====================================================================

alter table public.produtos add column if not exists estoque jsonb not null default '{}';
alter table public.pedidos  add column if not exists estoque_baixado boolean not null default false;

-- salva variações + estoque + indisponíveis de um produto (tela "Estoque" do painel)
create or replace function public.admin_estoque_produto(p_id text, p_variacoes jsonb default null,
  p_estoque jsonb default '{}', p_indisponiveis jsonb default '[]') returns json
language plpgsql as $$
begin
  update public.produtos
     set variacoes = coalesce(p_variacoes, variacoes),
         estoque = coalesce(p_estoque, '{}'),
         indisponiveis = coalesce(p_indisponiveis, '[]')
   where id = p_id;
  return json_build_object('ok', found);
end $$;

-- baixa (sinal 1) ou devolve (sinal -1) o estoque dos itens de um pedido
create or replace function public.pedido_mexe_estoque(p_itens jsonb, p_sinal int) returns void
language plpgsql as $$
declare it jsonb; k text; n int;
begin
  for it in select * from jsonb_array_elements(coalesce(p_itens, '[]')) loop
    continue when it ->> 'produto_id' is null;
    k := coalesce(it ->> 'opcoes', '');
    select (estoque ->> k)::int into n from public.produtos where id = it ->> 'produto_id' and estoque ? k;
    continue when n is null;
    n := greatest(0, n - p_sinal * coalesce((it ->> 'qtd')::int, 1));
    update public.produtos
       set estoque = jsonb_set(estoque, array[k], to_jsonb(n)),
           indisponiveis = case when n <= 0 then (case when indisponiveis ? k then indisponiveis else indisponiveis || to_jsonb(k) end)
                                else indisponiveis - k end
     where id = it ->> 'produto_id';
  end loop;
end $$;

create or replace function public.pedidos_estoque_gatilho() returns trigger
language plpgsql as $$
begin
  if new.tipo <> 'loja' then return new; end if;
  if new.status in ('pago','separado','entregue') and not old.estoque_baixado then
    perform public.pedido_mexe_estoque(new.itens, 1);
    new.estoque_baixado := true;
  elsif new.status = 'cancelado' and old.estoque_baixado then
    perform public.pedido_mexe_estoque(new.itens, -1);
    new.estoque_baixado := false;
  end if;
  return new;
end $$;
drop trigger if exists pedidos_estoque on public.pedidos;
create trigger pedidos_estoque before update of status on public.pedidos
  for each row execute function public.pedidos_estoque_gatilho();

-- a loja passa a mandar o estoque (para mostrar "últimas unidades")
create or replace function public.loja_listar() returns json
language sql stable as $$
  select json_build_object(
    'produtos', (select coalesce(json_agg(json_build_object('id', p.id, 'nome', p.nome, 'categoria', p.categoria, 'condicao', p.condicao,
        'descricao', p.descricao, 'foto', p.foto, 'preco', p.preco, 'parcelas', p.parcelas, 'variacoes', p.variacoes,
        'indisponiveis', p.indisponiveis, 'estoque', p.estoque, 'n_fotos', jsonb_array_length(p.fotos)) order by p.ordem desc, p.nome), '[]')
      from public.produtos p where p.ativo),
    'config', (select json_object_agg(chave, valor) from public.config
                where chave in ('preco_aula','loja_taxas','loja_entrega','loja_categorias')))
$$;

notify pgrst, 'reload schema';
