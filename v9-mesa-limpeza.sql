-- =====================================================================
-- MEGA PIZZA — atualização 9: mesa limpa ou suja
--
-- Rode DEPOIS do schema.sql e das atualizações 2 a 8.
-- Pode rodar mais de uma vez sem quebrar nada.
--
-- Ao fechar a conta, a mesa fica suja: tem louça, copo e migalha em cima.
-- Ela entra em vermelho na aba Mesas e só volta a verde quando alguém
-- marcar que limpou. Assim ninguém manda cliente sentar numa mesa que
-- ainda não foi arrumada.
-- =====================================================================

create table if not exists public.mesas_limpeza (
  mesa          text primary key,
  suja          boolean not null default false,
  atualizado_em timestamptz not null default now()
);

alter table public.mesas_limpeza enable row level security;

drop policy if exists mesas_limpeza_equipe on public.mesas_limpeza;
create policy mesas_limpeza_equipe on public.mesas_limpeza
  for all to authenticated using (public.eh_equipe()) with check (public.eh_equipe());

-- ---------------------------------------------------------------------
-- Fechar a mesa passa a sujá-la automaticamente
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

  -- cliente saiu, louça ficou
  insert into public.mesas_limpeza (mesa, suja, atualizado_em)
  values (p_mesa, true, now())
  on conflict (mesa) do update set suja = true, atualizado_em = now();

  return jsonb_build_object('mesa', p_mesa, 'pedidos', v_qtd, 'total', v_total, 'suja', true);
end $$;

grant execute on function public.fechar_mesa(text) to authenticated;

-- ---------------------------------------------------------------------
-- Marcar limpa ou suja pelo botão
-- ---------------------------------------------------------------------
create or replace function public.marcar_limpeza(p_mesa text, p_suja boolean)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.eh_equipe() then
    raise exception 'Só a equipe marca limpeza.';
  end if;

  insert into public.mesas_limpeza (mesa, suja, atualizado_em)
  values (p_mesa, p_suja, now())
  on conflict (mesa) do update set suja = p_suja, atualizado_em = now();

  return jsonb_build_object('mesa', p_mesa, 'suja', p_suja);
end $$;

grant execute on function public.marcar_limpeza(text, boolean) to authenticated;
