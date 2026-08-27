-- =====================================================================
-- MEGA PIZZA — atualização 3: chat com o cliente
--
-- Rode DEPOIS do schema.sql e do v2-clientes-e-mesas.sql.
-- Pode rodar mais de uma vez sem quebrar nada.
--
-- Uma conversa por cliente, contínua — não uma por pedido. Assim o
-- histórico do que já foi combinado continua ali na próxima vez.
-- =====================================================================

create table if not exists public.mensagens (
  id         uuid primary key default gen_random_uuid(),
  cliente_id uuid not null references auth.users(id) on delete cascade,
  autor      text not null check (autor in ('cliente','loja')),
  texto      text not null check (char_length(trim(texto)) between 1 and 1000),
  criado_em  timestamptz not null default now(),
  lida       boolean not null default false
);

create index if not exists mensagens_cliente_idx on public.mensagens (cliente_id, criado_em);

alter table public.mensagens enable row level security;

-- o cliente lê a própria conversa
drop policy if exists mensagens_leitura on public.mensagens;
create policy mensagens_leitura on public.mensagens
  for select to authenticated
  using (cliente_id = auth.uid() or public.eh_equipe());

-- o cliente só escreve como 'cliente', e só na própria conversa
drop policy if exists mensagens_cliente_escreve on public.mensagens;
create policy mensagens_cliente_escreve on public.mensagens
  for insert to authenticated
  with check (cliente_id = auth.uid() and autor = 'cliente');

-- a equipe escreve como 'loja' em qualquer conversa
drop policy if exists mensagens_loja_escreve on public.mensagens;
create policy mensagens_loja_escreve on public.mensagens
  for insert to authenticated
  with check (public.eh_equipe() and autor = 'loja');

-- marcar como lida
drop policy if exists mensagens_marcar_lida on public.mensagens;
create policy mensagens_marcar_lida on public.mensagens
  for update to authenticated
  using (cliente_id = auth.uid() or public.eh_equipe())
  with check (cliente_id = auth.uid() or public.eh_equipe());

-- chega no aparelho sem precisar atualizar a página
do $$
begin
  alter publication supabase_realtime add table public.mensagens;
exception
  when duplicate_object then null;   -- já estava publicada
end $$;

-- ---------------------------------------------------------------------
-- Lista de conversas para a aba Conversas da administração
-- ---------------------------------------------------------------------
create or replace view public.conversas
with (security_invoker = true) as
select
  c.id                                             as cliente_id,
  c.nome_completo,
  c.telefone,
  max(m.criado_em)                                 as ultima_em,
  count(*) filter (where m.autor = 'cliente' and not m.lida) as nao_lidas,
  (array_agg(m.texto order by m.criado_em desc))[1]          as ultima_mensagem
from public.clientes c
join public.mensagens m on m.cliente_id = c.id
group by c.id;

grant select on public.conversas to authenticated;
