-- =====================================================================
-- MEGA PIZZA — atualização 5: pedido em Pix só entra depois de pago
--
-- Rode DEPOIS do schema.sql, v2, v3 e v4.
-- Pode rodar mais de uma vez sem quebrar nada.
--
-- Como funciona: pedido pago em Pix nasce com status "aguardando_pagamento".
-- Nesse estado ele não imprime e não vai para a cozinha. Quando alguém
-- confirma o recebimento no painel, ele vira "aceito" na mesma hora e a
-- Epson imprime sozinha.
--
-- Por que a confirmação é humana: uma chave Pix comum não avisa o sistema
-- quando recebe dinheiro. Só um provedor de pagamentos (com CNPJ e taxa
-- por transação) manda esse aviso automático.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Novo estado e marcas de pagamento
-- ---------------------------------------------------------------------
alter table public.pedidos drop constraint if exists pedidos_status_check;
alter table public.pedidos add constraint pedidos_status_check
  check (status in ('aguardando_pagamento','novo','aceito','preparando',
                    'pronto','saiu','entregue','cancelado'));

alter table public.pedidos add column if not exists pago boolean not null default false;
alter table public.pedidos add column if not exists pago_em timestamptz;
alter table public.pedidos add column if not exists cliente_avisou boolean not null default false;

-- ---------------------------------------------------------------------
-- 2. Pedido em Pix nasce retido
-- ---------------------------------------------------------------------
create or replace function public.segurar_pix()
returns trigger language plpgsql as $$
begin
  if new.pagamento = 'pix' and new.status = 'novo' and not new.pago then
    new.status := 'aguardando_pagamento';
  end if;
  return new;
end $$;

drop trigger if exists pedidos_segurar_pix on public.pedidos;
create trigger pedidos_segurar_pix before insert on public.pedidos
  for each row execute function public.segurar_pix();

-- ---------------------------------------------------------------------
-- 3. O cliente avisa que pagou
-- Não libera nada sozinho: só acende o aviso no painel. Quem libera é
-- quem viu o dinheiro na conta.
-- ---------------------------------------------------------------------
create or replace function public.avisar_pagamento(p_numero integer, p_token uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare v_ok boolean;
begin
  update public.pedidos
     set cliente_avisou = true
   where numero = p_numero and token = p_token and status = 'aguardando_pagamento'
  returning true into v_ok;

  if v_ok is null then
    return jsonb_build_object('ok', false, 'motivo', 'Pedido não encontrado ou já liberado.');
  end if;
  return jsonb_build_object('ok', true);
end $$;

grant execute on function public.avisar_pagamento(integer, uuid) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 4. A pizzaria confirma o recebimento e o pedido é liberado
-- ---------------------------------------------------------------------
create or replace function public.confirmar_pagamento(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare v_pedido public.pedidos%rowtype;
begin
  if not public.eh_equipe() then
    raise exception 'Só a equipe confirma pagamento.';
  end if;

  update public.pedidos
     set pago = true, pago_em = now(),
         status = case when status = 'aguardando_pagamento' then 'aceito' else status end
   where id = p_id
  returning * into v_pedido;

  if v_pedido.id is null then
    raise exception 'Pedido não encontrado.';
  end if;

  -- a partir daqui o agente de impressão pega o pedido na próxima rodada
  return jsonb_build_object('numero', v_pedido.numero, 'status', v_pedido.status);
end $$;

grant execute on function public.confirmar_pagamento(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- 5. O acompanhamento do cliente também mostra o novo estado
-- ---------------------------------------------------------------------
create or replace function public.status_pedido(p_numero integer, p_token uuid)
returns jsonb
language sql
security definer
set search_path = public
as $$
  select jsonb_build_object(
           'numero', numero,
           'status', status,
           'tipo', tipo,
           'total', total,
           'pago', pago,
           'cliente_avisou', cliente_avisou,
           'criado_em', criado_em
         )
  from public.pedidos
  where numero = p_numero and token = p_token;
$$;

grant execute on function public.status_pedido(integer, uuid) to anon, authenticated;
