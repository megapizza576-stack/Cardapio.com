-- =====================================================================
-- MEGA PIZZA — atualização 12: preparar para volume
--
-- Rode DEPOIS do schema.sql e das atualizações 2 a 11.
-- Pode rodar mais de uma vez sem quebrar nada.
--
-- O plano gratuito do Supabase aguenta 50.000 pessoas ativas por mês. O
-- que aperta antes disso é o tamanho do banco (500 MB) e o tráfego
-- (5 GB por mês). Este arquivo faz três coisas:
--
--   1. cria os índices que faltam, para as buscas não ficarem lentas
--      quando a tabela de pedidos passar de alguns milhares de linhas;
--   2. instala um painel de acompanhamento, para você ver o quanto
--      está usando antes de estourar;
--   3. deixa pronta uma limpeza de histórico antigo, para quando fizer
--      falta.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. ÍNDICES
-- Sem eles, cada consulta lê a tabela inteira. Com 200 pedidos isso não
-- aparece; com 50.000, a tela demora.
-- ---------------------------------------------------------------------

-- a aba Pedidos filtra por período e status ao mesmo tempo
create index if not exists pedidos_periodo_status_idx
  on public.pedidos (criado_em desc, status);

-- a aba Mesas busca por tipo e mesa no dia
create index if not exists pedidos_tipo_mesa_idx
  on public.pedidos (tipo, mesa, criado_em desc);

-- o painel procura o que está em aberto
create index if not exists pedidos_abertos_idx
  on public.pedidos (status, criado_em desc)
  where status in ('aguardando_pagamento','novo','aceito','preparando','pronto','saiu');

-- a impressora procura o que ainda não saiu no papel
create index if not exists pedidos_nao_impressos_idx
  on public.pedidos (criado_em)
  where impresso_caixa = false or impresso_cozinha = false;

-- busca de cliente por telefone e por nome
create index if not exists clientes_telefone_idx on public.clientes (telefone);
create index if not exists clientes_nome_idx on public.clientes (lower(nome_completo));

-- conversas não lidas
create index if not exists mensagens_nao_lidas_idx
  on public.mensagens (cliente_id, criado_em desc)
  where lida = false;

-- ---------------------------------------------------------------------
-- 2. QUANTO ESTOU USANDO
-- Rode este select de vez em quando. O plano gratuito dá 500 MB.
-- ---------------------------------------------------------------------
create or replace view public.uso_do_banco as
select
  relname                                   as tabela,
  pg_size_pretty(pg_total_relation_size(c.oid)) as tamanho,
  pg_total_relation_size(c.oid)             as bytes,
  n_live_tup                                as linhas
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
left join pg_stat_user_tables s on s.relid = c.oid
where n.nspname = 'public' and c.relkind = 'r'
order by pg_total_relation_size(c.oid) desc;

grant select on public.uso_do_banco to authenticated;

-- Conferir:
--   select * from public.uso_do_banco;
--   select pg_size_pretty(pg_database_size(current_database())) as banco_inteiro;

-- ---------------------------------------------------------------------
-- 3. LIMPEZA DE HISTÓRICO
-- Não roda sozinha. Use quando o banco estiver perto do limite. Guarde
-- um resumo antes de apagar, para o faturamento antigo não sumir.
-- ---------------------------------------------------------------------
create table if not exists public.resumo_mensal (
  mes           date primary key,
  pedidos       integer not null,
  faturamento   numeric(12,2) not null,
  ticket_medio  numeric(10,2) not null,
  entregas      integer not null,
  retiradas     integer not null,
  mesas         integer not null,
  gerado_em     timestamptz not null default now()
);

alter table public.resumo_mensal enable row level security;

drop policy if exists resumo_equipe on public.resumo_mensal;
create policy resumo_equipe on public.resumo_mensal
  for all to authenticated using (public.eh_equipe()) with check (public.eh_equipe());

create or replace function public.arquivar_pedidos(p_meses integer default 12)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_corte date;
  v_apagados integer;
begin
  if not public.eh_equipe() then
    raise exception 'Só a equipe arquiva pedidos.';
  end if;

  v_corte := date_trunc('month', now() - (p_meses || ' months')::interval)::date;

  -- primeiro o resumo, depois o apagar: nunca ao contrário
  insert into public.resumo_mensal (mes, pedidos, faturamento, ticket_medio,
                                    entregas, retiradas, mesas)
  select date_trunc('month', criado_em)::date,
         count(*),
         coalesce(sum(total) filter (where status <> 'cancelado'), 0),
         coalesce(round(avg(total) filter (where status <> 'cancelado'), 2), 0),
         count(*) filter (where tipo = 'entrega'),
         count(*) filter (where tipo = 'retirada'),
         count(*) filter (where tipo = 'mesa')
    from public.pedidos
   where criado_em < v_corte
   group by 1
  on conflict (mes) do update
    set pedidos = excluded.pedidos,
        faturamento = excluded.faturamento,
        ticket_medio = excluded.ticket_medio,
        entregas = excluded.entregas,
        retiradas = excluded.retiradas,
        mesas = excluded.mesas,
        gerado_em = now();

  delete from public.pedidos where criado_em < v_corte;
  get diagnostics v_apagados = row_count;

  return jsonb_build_object('corte', v_corte, 'pedidos_apagados', v_apagados);
end $$;

grant execute on function public.arquivar_pedidos(integer) to authenticated;

-- Usar só quando precisar, guardando 12 meses:
--   select public.arquivar_pedidos(12);
