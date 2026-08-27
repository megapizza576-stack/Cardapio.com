-- =====================================================================
-- MEGA PIZZA — banco de dados
-- Cole este arquivo inteiro no SQL Editor do Supabase e clique em Run.
-- Pode rodar mais de uma vez sem quebrar nada.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- 1. CARDÁPIO
-- Uma única linha guarda todo o conteúdo do site (nome, hero, horários,
-- produtos e preços) no mesmo formato que a área administrativa já usa.
-- É isso que faz a edição feita no celular da pizzaria aparecer para
-- todo mundo, em vez de ficar presa no navegador de quem editou.
-- ---------------------------------------------------------------------
create table if not exists public.cardapio (
  id            smallint primary key default 1 check (id = 1),
  dados         jsonb not null,
  atualizado_em timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- 2. TAXAS DE ENTREGA POR BAIRRO
-- ---------------------------------------------------------------------
create table if not exists public.taxas_entrega (
  id     uuid primary key default gen_random_uuid(),
  bairro text not null unique,
  taxa   numeric(10,2) not null default 0 check (taxa >= 0),
  ativo  boolean not null default true
);

-- Bairros atendidos em Ipameri. As taxas abaixo estão todas em R$ 7,00
-- como ponto de partida: ajuste cada uma pelo Table Editor do Supabase ou
-- rodando o arquivo supabase/bairros.sql, que já vem com uma linha por
-- bairro pronta para você digitar o valor.
insert into public.taxas_entrega (bairro, taxa) values
  ('Vila Carvalho',           7.00),
  ('Vila Santa Maria',        7.00),
  ('Vila Filomena',           7.00),
  ('Vila Peixoto',            7.00),
  ('Vila São João Batista',   7.00),
  ('Vila Domingues',          7.00),
  ('Vila Baioch',             7.00),
  ('Vila Duque de Caxias',    7.00),
  ('Vila Estrela',            7.00),
  ('Vila Souza',              7.00),
  ('Dom Vital',               7.00),
  ('Bairro da Pecuária',      7.00)
on conflict (bairro) do nothing;

-- ---------------------------------------------------------------------
-- 3. PEDIDOS
-- Numeração vem de uma sequência do banco: nunca mais dois pedidos #001
-- na mesma noite.
-- ---------------------------------------------------------------------
create sequence if not exists public.pedido_numero_seq start 100;

create table if not exists public.pedidos (
  id               uuid primary key default gen_random_uuid(),
  numero           integer not null unique default nextval('public.pedido_numero_seq'),
  token            uuid not null default gen_random_uuid(),  -- link de acompanhamento do cliente
  criado_em        timestamptz not null default now(),
  atualizado_em    timestamptz not null default now(),

  status           text not null default 'novo'
                   check (status in ('novo','aceito','preparando','pronto','saiu','entregue','cancelado')),

  cliente_nome     text not null,
  cliente_telefone text not null,

  tipo             text not null check (tipo in ('entrega','retirada')),
  cep              text,
  rua              text,
  numero_endereco  text,
  complemento      text,
  bairro           text,
  referencia       text,

  itens            jsonb not null default '[]'::jsonb,
  subtotal         numeric(10,2) not null default 0,
  taxa_entrega     numeric(10,2) not null default 0,
  desconto         numeric(10,2) not null default 0,
  total            numeric(10,2) not null default 0,

  pagamento        text not null check (pagamento in ('pix','dinheiro','cartao_entrega','na_mesa')),
  troco_para       numeric(10,2),
  observacao       text,

  impresso_caixa   boolean not null default false,
  impresso_cozinha boolean not null default false,
  motivo_recusa    text
);

create index if not exists pedidos_status_idx    on public.pedidos (status);
create index if not exists pedidos_criado_em_idx on public.pedidos (criado_em desc);

-- atualizado_em automático
create or replace function public.touch_atualizado_em()
returns trigger language plpgsql as $$
begin
  new.atualizado_em := now();
  return new;
end $$;

drop trigger if exists pedidos_touch on public.pedidos;
create trigger pedidos_touch before update on public.pedidos
  for each row execute function public.touch_atualizado_em();

-- ---------------------------------------------------------------------
-- 4. SEGURANÇA (RLS)
-- Cliente (chave anon): só lê cardápio e taxas. Não enxerga pedido de
-- ninguém e não escreve direto na tabela de pedidos.
-- Equipe (usuário logado): enxerga e altera tudo.
-- ---------------------------------------------------------------------
alter table public.cardapio      enable row level security;
alter table public.taxas_entrega enable row level security;
alter table public.pedidos       enable row level security;

drop policy if exists cardapio_leitura_publica on public.cardapio;
create policy cardapio_leitura_publica on public.cardapio
  for select using (true);

drop policy if exists cardapio_escrita_equipe on public.cardapio;
create policy cardapio_escrita_equipe on public.cardapio
  for all to authenticated using (true) with check (true);

drop policy if exists taxas_leitura_publica on public.taxas_entrega;
create policy taxas_leitura_publica on public.taxas_entrega
  for select using (ativo);

drop policy if exists taxas_escrita_equipe on public.taxas_entrega;
create policy taxas_escrita_equipe on public.taxas_entrega
  for all to authenticated using (true) with check (true);

drop policy if exists pedidos_equipe on public.pedidos;
create policy pedidos_equipe on public.pedidos
  for all to authenticated using (true) with check (true);

-- ---------------------------------------------------------------------
-- 5. CRIAR PEDIDO
-- O cliente não insere na tabela: chama esta função. Ela confere cada
-- preço contra o cardápio salvo e recalcula a taxa pelo bairro, então
-- ninguém consegue mandar uma pizza grande por R$ 0,01 mexendo no
-- navegador.
-- ---------------------------------------------------------------------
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
  if length(v_tel) < 10 then raise exception 'Informe um WhatsApp válido com DDD.'; end if;

  v_tipo := coalesce(payload->>'tipo','entrega');
  if v_tipo not in ('entrega','retirada') then raise exception 'Tipo de pedido inválido.'; end if;

  v_pagamento := coalesce(payload->>'pagamento','');
  if v_pagamento not in ('pix','dinheiro','cartao_entrega') then
    raise exception 'Forma de pagamento inválida.';
  end if;

  if jsonb_array_length(coalesce(payload->'itens','[]'::jsonb)) = 0 then
    raise exception 'A comanda está vazia.';
  end if;

  -- confere item por item contra o cardápio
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

  -- taxa recalculada aqui, nunca vinda do navegador
  if v_tipo = 'entrega' then
    v_bairro := trim(coalesce(payload->>'bairro',''));
    if v_bairro = '' then raise exception 'Escolha o bairro da entrega.'; end if;
    select taxa into v_taxa from public.taxas_entrega where bairro = v_bairro and ativo;
    if v_taxa is null then raise exception 'Não entregamos nesse bairro: %', v_bairro; end if;
    if trim(coalesce(payload->>'rua','')) = '' or trim(coalesce(payload->>'numero_endereco','')) = '' then
      raise exception 'Informe rua e número.';
    end if;
    -- entrega grátis acima de R$ 80: apague esta linha se não quiser
    -- a taxa do bairro entra sempre, sem cortesia por valor de pedido
  end if;

  v_total := v_subtotal + v_taxa;

  if v_pagamento = 'dinheiro' and payload ? 'troco_para' and payload->>'troco_para' <> '' then
    v_troco := (payload->>'troco_para')::numeric;
    if v_troco < v_total then raise exception 'O valor do troco é menor que o total do pedido.'; end if;
  end if;

  insert into public.pedidos (
    cliente_nome, cliente_telefone, tipo,
    cep, rua, numero_endereco, complemento, bairro, referencia,
    itens, subtotal, taxa_entrega, total,
    pagamento, troco_para, observacao
  ) values (
    v_nome, v_tel, v_tipo,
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

-- ---------------------------------------------------------------------
-- 6. ACOMPANHAR PEDIDO
-- Devolve só o status, e só para quem tem o número + token do próprio
-- pedido. Nenhum dado de outro cliente vaza.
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
           'criado_em', criado_em
         )
  from public.pedidos
  where numero = p_numero and token = p_token;
$$;

grant execute on function public.status_pedido(integer, uuid) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 7. TEMPO REAL
-- Faz o painel receber pedido novo sem precisar atualizar a página.
-- ---------------------------------------------------------------------
do $$
begin
  alter publication supabase_realtime add table public.pedidos;
exception
  when duplicate_object then null;   -- já estava publicada
end $$;

-- ---------------------------------------------------------------------
-- 8. RESUMO DO DIA (usado pelo painel)
-- ---------------------------------------------------------------------
create or replace view public.resumo_hoje as
select
  count(*)                                                as pedidos,
  coalesce(sum(total) filter (where status <> 'cancelado'), 0) as faturamento,
  coalesce(round(avg(total) filter (where status <> 'cancelado'), 2), 0) as ticket_medio,
  count(*) filter (where tipo = 'entrega')                as entregas,
  count(*) filter (where tipo = 'retirada')               as retiradas
from public.pedidos
where criado_em >= date_trunc('day', now() at time zone 'America/Sao_Paulo');
