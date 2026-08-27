-- =====================================================================
-- MEGA PIZZA — atualização 6: mesa entra direto
--
-- Rode DEPOIS do schema.sql, v2, v3, v4 e v5.
-- Pode rodar mais de uma vez sem quebrar nada.
--
-- Numa mesa o cliente está sentado na pizzaria e paga no fim. Segurar o
-- pedido esperando confirmação de Pix, ou esperando alguém clicar em
-- Aceitar, só atrasa a cozinha. Então:
--
--   • pedido de MESA nasce já "aceito" e vai direto para a impressora;
--   • entrega e retirada seguem como antes — Pix continua retido até
--     alguém confirmar o recebimento, porque aí o dinheiro vem antes
--     da comida sair de casa.
-- =====================================================================

create or replace function public.segurar_pix()
returns trigger language plpgsql as $$
begin
  if new.tipo = 'mesa' then
    -- na mesa nada fica retido: entra na fila da cozinha na hora
    if new.status in ('novo','aguardando_pagamento') then
      new.status := 'aceito';
    end if;
    return new;
  end if;

  if new.pagamento = 'pix' and new.status = 'novo' and not new.pago then
    new.status := 'aguardando_pagamento';
  end if;
  return new;
end $$;

drop trigger if exists pedidos_segurar_pix on public.pedidos;
create trigger pedidos_segurar_pix before insert on public.pedidos
  for each row execute function public.segurar_pix();

-- Confere como está: pedidos de mesa não devem aparecer como retidos.
-- select numero, tipo, pagamento, status from public.pedidos
--  where tipo = 'mesa' order by numero desc limit 10;
