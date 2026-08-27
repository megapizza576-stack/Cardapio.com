-- =====================================================================
-- MEGA PIZZA — atualização 11: limpar a comanda de uma mesa
--
-- Rode DEPOIS do schema.sql e das atualizações 2 a 10.
-- Pode rodar mais de uma vez sem quebrar nada.
--
-- Zerar a comanda põe o valor da mesa em R$ 0,00 e deixa os pedidos
-- riscados na lista. Limpar a comanda tira esses riscados da tela, mesa
-- por mesa, para quem senta depois começar com a lista vazia.
--
-- Nada é apagado: guardamos a hora da limpeza e passamos a mostrar só o
-- que veio depois dela. O histórico e o faturamento seguem inteiros.
-- =====================================================================

alter table public.mesas_limpeza
  add column if not exists comanda_limpa_em timestamptz;

create or replace function public.limpar_comanda(p_mesa text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare v_abertos integer;
begin
  if not public.eh_equipe() then
    raise exception 'Só a equipe limpa comanda.';
  end if;

  -- protege contra limpar uma mesa que ainda está consumindo
  select count(*) into v_abertos
    from public.pedidos
   where tipo = 'mesa' and mesa = p_mesa
     and status in ('aguardando_pagamento','novo','aceito','preparando','pronto','saiu');

  if v_abertos > 0 then
    raise exception 'A mesa % ainda tem % pedido(s) em aberto. Zere a comanda antes.',
      p_mesa, v_abertos;
  end if;

  insert into public.mesas_limpeza (mesa, comanda_limpa_em, atualizado_em)
  values (p_mesa, now(), now())
  on conflict (mesa) do update
    set comanda_limpa_em = now(), atualizado_em = now();

  return jsonb_build_object('mesa', p_mesa, 'limpa_em', now());
end $$;

grant execute on function public.limpar_comanda(text) to authenticated;
