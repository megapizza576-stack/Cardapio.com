-- =====================================================================
-- MEGA PIZZA — atualização 8: fechar a mesa
--
-- Rode DEPOIS do schema.sql e das atualizações 2 a 7.
-- Pode rodar mais de uma vez sem quebrar nada.
--
-- Quando o cliente paga e vai embora, a mesa precisa voltar a zero para
-- a próxima dupla que sentar. Mas apagar o pedido seria perder o
-- faturamento do dia. Então "fechar a mesa" apenas marca a hora do
-- fechamento: a comanda zera na tela, o histórico continua no banco e
-- os relatórios continuam certos.
-- =====================================================================

alter table public.pedidos add column if not exists mesa_fechada_em timestamptz;

create index if not exists pedidos_mesa_aberta_idx
  on public.pedidos (mesa) where tipo = 'mesa' and mesa_fechada_em is null;

-- ---------------------------------------------------------------------
-- Fecha tudo que está aberto numa mesa e devolve o resumo
-- ---------------------------------------------------------------------
create or replace function public.fechar_mesa(p_mesa text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_qtd   integer;
  v_total numeric(10,2);
begin
  if not public.eh_equipe() then
    raise exception 'Só a equipe fecha mesa.';
  end if;

  with fechados as (
    update public.pedidos
       set mesa_fechada_em = now(),
           -- o que ficou pelo caminho é dado como entregue no fechamento
           status = case when status in ('cancelado','entregue') then status
                         else 'entregue' end
     where tipo = 'mesa'
       and mesa = p_mesa
       and mesa_fechada_em is null
    returning total, status
  )
  select count(*), coalesce(sum(total) filter (where status <> 'cancelado'), 0)
    into v_qtd, v_total
    from fechados;

  return jsonb_build_object('mesa', p_mesa, 'pedidos', v_qtd, 'total', v_total);
end $$;

grant execute on function public.fechar_mesa(text) to authenticated;

-- Conferir o que está aberto agora, por mesa:
-- select mesa, count(*), sum(total) from public.pedidos
--  where tipo = 'mesa' and mesa_fechada_em is null group by mesa order by mesa;
