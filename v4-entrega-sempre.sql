-- =====================================================================
-- MEGA PIZZA — atualização 4: entrega sempre cobrada
--
-- Rode DEPOIS do schema.sql e do v2-clientes-e-mesas.sql.
-- Pode rodar mais de uma vez sem quebrar nada.
--
-- Antes existia cortesia de entrega acima de R$ 80. Foi retirada: a taxa
-- do bairro entra em todo pedido de entrega, sem exceção.
--
-- Quem manda no valor é a tabela taxas_entrega. Para conferir ou mudar:
--   select bairro, taxa from public.taxas_entrega order by bairro;
-- =====================================================================

create or replace function public.criar_pedido(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_dados      jsonb;
  v_item       jsonb;
  v_produto    jsonb;
  v_precos     numeric[];
  v_unit       numeric;
  v_qtd        integer;
  v_subtotal   numeric(10,2) := 0;
  v_taxa       numeric(10,2) := 0;
  v_total      numeric(10,2) := 0;
  v_tipo       text;
  v_bairro     text;
  v_mesa       text;
  v_pagamento  text;
  v_nome       text;
  v_tel        text;
  v_troco      numeric(10,2);
  v_pedido     public.pedidos%rowtype;
begin
  select dados into v_dados from public.cardapio where id = 1;
  if v_dados is null then
    raise exception 'Cardápio ainda não foi publicado.';
  end if;

  v_nome := trim(coalesce(payload->>'cliente_nome',''));
  v_tel  := regexp_replace(coalesce(payload->>'cliente_telefone',''), '\D', '', 'g');
  if length(v_nome) < 2 then raise exception 'Informe o nome do cliente.'; end if;

  v_tipo := coalesce(payload->>'tipo','entrega');
  if v_tipo not in ('entrega','retirada','mesa') then raise exception 'Tipo de pedido inválido.'; end if;

  -- na mesa o telefone é opcional: o cliente está na frente do atendente
  if v_tipo <> 'mesa' and length(v_tel) < 10 then
    raise exception 'Informe um WhatsApp válido com DDD.';
  end if;

  v_pagamento := coalesce(payload->>'pagamento','');
  if v_pagamento not in ('pix','dinheiro','cartao_entrega') then
    raise exception 'Forma de pagamento inválida.';
  end if;

  if jsonb_array_length(coalesce(payload->'itens','[]'::jsonb)) = 0 then
    raise exception 'O carrinho está vazio.';
  end if;

  for v_item in select * from jsonb_array_elements(payload->'itens')
  loop
    select p into v_produto
    from jsonb_array_elements(v_dados->'products') p
    where p->>'id' = v_item->>'productId';

    if v_produto is null then
      raise exception 'Produto fora do cardápio: %', v_item->>'name';
    end if;

    v_precos := array(
      select (value)::numeric from jsonb_each_text(coalesce(v_produto->'sizes','{}'::jsonb))
      union all
      select (o->>'price')::numeric from jsonb_array_elements(coalesce(v_produto->'options','[]'::jsonb)) o
      union all
      select (v_produto->>'price')::numeric where v_produto ? 'price'
    );

    v_unit := (v_item->>'unitPrice')::numeric;
    v_qtd  := greatest(1, least(50, coalesce((v_item->>'qty')::integer, 1)));

    if not (v_unit = any(v_precos)) then
      raise exception 'Preço inválido para %.', v_produto->>'name';
    end if;

    v_subtotal := v_subtotal + (v_unit * v_qtd);
  end loop;

  if v_tipo = 'entrega' then
    v_bairro := trim(coalesce(payload->>'bairro',''));
    if v_bairro = '' then raise exception 'Escolha o bairro da entrega.'; end if;
    select taxa into v_taxa from public.taxas_entrega where bairro = v_bairro and ativo;
    if v_taxa is null then raise exception 'Não entregamos nesse bairro: %', v_bairro; end if;
    if trim(coalesce(payload->>'rua','')) = '' or trim(coalesce(payload->>'numero_endereco','')) = '' then
      raise exception 'Informe rua e número.';
    end if;
    -- a taxa do bairro entra sempre, sem cortesia por valor de pedido
  elsif v_tipo = 'mesa' then
    v_mesa := trim(coalesce(payload->>'mesa',''));
    if v_mesa = '' then raise exception 'Informe o número da mesa.'; end if;
  end if;

  v_total := v_subtotal + v_taxa;

  if v_pagamento = 'dinheiro' and payload ? 'troco_para' and payload->>'troco_para' <> '' then
    v_troco := (payload->>'troco_para')::numeric;
    if v_troco < v_total then raise exception 'O valor do troco é menor que o total do pedido.'; end if;
  end if;

  insert into public.pedidos (
    cliente_id, cliente_nome, cliente_telefone, tipo, mesa,
    cep, rua, numero_endereco, complemento, bairro, referencia,
    itens, subtotal, taxa_entrega, total,
    pagamento, troco_para, observacao
  ) values (
    auth.uid(), v_nome, v_tel, v_tipo, nullif(v_mesa,''),
    nullif(trim(coalesce(payload->>'cep','')),''),
    nullif(trim(coalesce(payload->>'rua','')),''),
    nullif(trim(coalesce(payload->>'numero_endereco','')),''),
    nullif(trim(coalesce(payload->>'complemento','')),''),
    nullif(v_bairro,''),
    nullif(trim(coalesce(payload->>'referencia','')),''),
    payload->'itens', v_subtotal, v_taxa, v_total,
    v_pagamento, v_troco,
    nullif(trim(coalesce(payload->>'observacao','')),'')
  ) returning * into v_pedido;

  return jsonb_build_object(
    'numero',       v_pedido.numero,
    'token',        v_pedido.token,
    'subtotal',     v_pedido.subtotal,
    'taxa_entrega', v_pedido.taxa_entrega,
    'total',        v_pedido.total
  );
end $$;

grant execute on function public.criar_pedido(jsonb) to anon, authenticated;
