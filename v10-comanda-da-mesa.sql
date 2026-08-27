-- =====================================================================
-- MEGA PIZZA — atualização 10: ver a comanda pela própria mesa
--
-- Rode DEPOIS do schema.sql e das atualizações 2 a 9.
-- Pode rodar mais de uma vez sem quebrar nada.
--
-- Quem abre o cardápio pelo QR da mesa passa a ver o que já foi pedido
-- ali, com o total. Serve para o cliente conferir e para o atendente
-- lançar mais uma rodada sem precisar do painel.
--
-- Devolve só os pedidos em aberto do dia, e só de uma mesa por vez.
-- Nome, telefone e endereço não saem daqui.
-- =====================================================================

create or replace function public.comanda_da_mesa(p_mesa text)
returns jsonb
language sql
security definer
set search_path = public
as $$
  select coalesce(
    jsonb_build_object(
      'mesa',  p_mesa,
      'total', coalesce(sum(total), 0),
      'pedidos', coalesce(jsonb_agg(
        jsonb_build_object(
          'numero',    numero,
          'criado_em', criado_em,
          'status',    status,
          'total',     total,
          'itens',     itens
        ) order by numero
      ), '[]'::jsonb)
    ), '{}'::jsonb)
  from public.pedidos
  where tipo = 'mesa'
    and mesa = p_mesa
    and status in ('aguardando_pagamento','novo','aceito','preparando','pronto','saiu')
    and criado_em >= date_trunc('day', now() at time zone 'America/Sao_Paulo');
$$;

grant execute on function public.comanda_da_mesa(text) to anon, authenticated;
