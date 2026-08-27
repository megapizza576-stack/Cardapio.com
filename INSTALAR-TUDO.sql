-- ═══════════════════════════════════════════════════════════════════
-- MEGA PIZZA — INSTALAÇÃO COMPLETA DO BANCO
--
-- Este arquivo junta as treze etapas numa só. Cole tudo no SQL Editor do
-- Supabase e clique em Run uma vez.
--
-- ANTES DE RODAR, faça o usuário do administrador:
--   Authentication → Users → Add user → Create new user
--   E-mail: megapizza576@gmail.com
--   Marque "Auto confirm user"
--
-- Rodar de novo não quebra nada: tudo aqui foi escrito para ser repetível.
-- ═══════════════════════════════════════════════════════════════════



-- ═══════ ETAPA 1/13 · schema.sql ═══════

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

-- ═══════ ETAPA 2/13 · v2-clientes-e-mesas.sql ═══════

-- =====================================================================
-- MEGA PIZZA — atualização 2: clientes com login, pedidos de mesa
--
-- Rode DEPOIS do schema.sql, no SQL Editor do Supabase.
-- Pode rodar mais de uma vez sem quebrar nada.
--
-- O que muda de mais importante: até agora, "estar logado" era o mesmo
-- que "ser da equipe". Com o cliente também tendo login, isso vira um
-- buraco — ele enxergaria os pedidos de todo mundo. A partir daqui,
-- quem manda é a tabela equipe: só quem está nela administra.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. QUEM É DA EQUIPE
-- ---------------------------------------------------------------------
create table if not exists public.equipe (
  user_id   uuid primary key references auth.users(id) on delete cascade,
  nome      text,
  papel     text not null default 'admin'
            check (papel in ('admin','atendente','cozinha','entregador')),
  criado_em timestamptz not null default now()
);

alter table public.equipe enable row level security;

create or replace function public.eh_equipe()
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (select 1 from public.equipe where user_id = auth.uid());
$$;

grant execute on function public.eh_equipe() to anon, authenticated;

drop policy if exists equipe_le_a_si_mesma on public.equipe;
create policy equipe_le_a_si_mesma on public.equipe
  for select to authenticated using (user_id = auth.uid() or public.eh_equipe());

-- >>> IMPORTANTE <<<
-- Cadastre aqui o seu usuário administrador. Troque o e-mail pelo que
-- você criou em Authentication → Users. Sem isso, ninguém administra.
insert into public.equipe (user_id, nome, papel)
select id, 'Administrador', 'admin' from auth.users
where email = 'megapizza576@gmail.com'
on conflict (user_id) do nothing;

-- ---------------------------------------------------------------------
-- 2. CLIENTES
-- Uma linha por cliente, ligada ao login dele.
-- ---------------------------------------------------------------------
create table if not exists public.clientes (
  id              uuid primary key references auth.users(id) on delete cascade,
  nome_completo   text not null,
  email           text,
  telefone        text not null,
  nascimento      date,
  cep             text,
  rua             text,
  numero_endereco text,
  complemento     text,
  bairro          text,
  referencia      text,
  criado_em       timestamptz not null default now(),
  atualizado_em   timestamptz not null default now()
);

drop trigger if exists clientes_touch on public.clientes;
create trigger clientes_touch before update on public.clientes
  for each row execute function public.touch_atualizado_em();

alter table public.clientes enable row level security;

drop policy if exists cliente_ve_o_proprio on public.clientes;
create policy cliente_ve_o_proprio on public.clientes
  for select to authenticated using (id = auth.uid() or public.eh_equipe());

drop policy if exists cliente_cria_o_proprio on public.clientes;
create policy cliente_cria_o_proprio on public.clientes
  for insert to authenticated with check (id = auth.uid());

drop policy if exists cliente_edita_o_proprio on public.clientes;
create policy cliente_edita_o_proprio on public.clientes
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

-- ---------------------------------------------------------------------
-- 3. PEDIDOS: dono e mesa
-- ---------------------------------------------------------------------
alter table public.pedidos add column if not exists cliente_id uuid references auth.users(id);
alter table public.pedidos add column if not exists mesa text;

create index if not exists pedidos_cliente_idx on public.pedidos (cliente_id);

-- tipo agora aceita 'mesa'
alter table public.pedidos drop constraint if exists pedidos_tipo_check;
alter table public.pedidos add constraint pedidos_tipo_check
  check (tipo in ('entrega','retirada','mesa'));

-- ---------------------------------------------------------------------
-- 4. REGRAS DE ACESSO REFEITAS
-- Antes: "authenticated" mandava em tudo. Agora: só a equipe.
-- ---------------------------------------------------------------------
drop policy if exists cardapio_escrita_equipe on public.cardapio;
create policy cardapio_escrita_equipe on public.cardapio
  for all to authenticated using (public.eh_equipe()) with check (public.eh_equipe());

drop policy if exists taxas_escrita_equipe on public.taxas_entrega;
create policy taxas_escrita_equipe on public.taxas_entrega
  for all to authenticated using (public.eh_equipe()) with check (public.eh_equipe());

drop policy if exists pedidos_equipe on public.pedidos;
create policy pedidos_equipe on public.pedidos
  for all to authenticated using (public.eh_equipe()) with check (public.eh_equipe());

-- o cliente logado enxerga os pedidos dele, e só leitura
drop policy if exists pedidos_do_cliente on public.pedidos;
create policy pedidos_do_cliente on public.pedidos
  for select to authenticated using (cliente_id = auth.uid());

-- ---------------------------------------------------------------------
-- 5. CRIAR PEDIDO, agora com mesa e com dono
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

-- ---------------------------------------------------------------------
-- 6. LISTA DE CLIENTES PARA A ABA DA ADMINISTRAÇÃO
-- Junta o cadastro com o histórico de pedidos de cada um.
-- ---------------------------------------------------------------------
create or replace view public.clientes_resumo
with (security_invoker = true) as
select
  c.id,
  c.nome_completo,
  c.email,
  c.telefone,
  c.nascimento,
  c.bairro,
  c.rua,
  c.numero_endereco,
  c.complemento,
  c.referencia,
  c.criado_em,
  count(p.id) filter (where p.status <> 'cancelado')                  as pedidos,
  coalesce(sum(p.total) filter (where p.status <> 'cancelado'), 0)    as total_gasto,
  max(p.criado_em)                                                    as ultimo_pedido
from public.clientes c
left join public.pedidos p on p.cliente_id = c.id
group by c.id;

grant select on public.clientes_resumo to authenticated;

-- ═══════ ETAPA 3/13 · v3-chat.sql ═══════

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

-- ═══════ ETAPA 4/13 · v4-entrega-sempre.sql ═══════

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

-- ═══════ ETAPA 5/13 · v5-pix-liberacao.sql ═══════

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

-- ═══════ ETAPA 6/13 · v6-mesa-direto.sql ═══════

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

-- ═══════ ETAPA 7/13 · v7-mesa-paga-no-caixa.sql ═══════

-- =====================================================================
-- MEGA PIZZA — atualização 7: mesa acerta no caixa
--
-- Rode DEPOIS do schema.sql e das atualizações 2 a 6.
-- Pode rodar mais de uma vez sem quebrar nada.
--
-- Quem pede na mesa não escolhe forma de pagamento no site: acerta no
-- caixa na hora de ir embora, como em qualquer restaurante. O pedido
-- passa a nascer com pagamento 'na_mesa'.
-- =====================================================================

alter table public.pedidos drop constraint if exists pedidos_pagamento_check;
alter table public.pedidos add constraint pedidos_pagamento_check
  check (pagamento in ('pix','dinheiro','cartao_entrega','na_mesa'));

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
  -- 'na_mesa' = acerta no caixa quando o cliente for embora
  if v_pagamento not in ('pix','dinheiro','cartao_entrega','na_mesa') then
    raise exception 'Forma de pagamento inválida.';
  end if;
  if v_tipo = 'mesa' then
    v_pagamento := 'na_mesa';   -- na mesa não se escolhe forma de pagamento
  elsif v_pagamento = 'na_mesa' then
    raise exception 'Essa forma de pagamento só vale para pedido de mesa.';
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

-- ═══════ ETAPA 8/13 · v8-fechar-mesa.sql ═══════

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

-- ═══════ ETAPA 9/13 · v9-mesa-limpeza.sql ═══════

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

-- ═══════ ETAPA 10/13 · v10-comanda-da-mesa.sql ═══════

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

-- ═══════ ETAPA 11/13 · v11-limpar-comanda.sql ═══════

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

-- ═══════ ETAPA 12/13 · v12-desempenho.sql ═══════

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

-- ═══════ ETAPA 13/13 · bairros.sql ═══════

-- =====================================================================
-- MEGA PIZZA — bairros e taxas de entrega (Ipameri, GO)
--
-- Use este arquivo quando quiser mexer só nas taxas, sem rodar o
-- schema.sql inteiro. Pode rodar quantas vezes quiser: bairro que já
-- existe tem a taxa atualizada, bairro novo é criado.
--
-- Troque os valores abaixo pelos preços reais de entrega e cole tudo no
-- SQL Editor do Supabase.
-- =====================================================================

insert into public.taxas_entrega (bairro, taxa, ativo) values
  ('Vila Carvalho',           7.00, true),
  ('Vila Santa Maria',        7.00, true),
  ('Vila Filomena',           7.00, true),
  ('Vila Peixoto',            7.00, true),
  ('Vila São João Batista',   7.00, true),
  ('Vila Domingues',          7.00, true),
  ('Vila Baioch',             7.00, true),
  ('Vila Duque de Caxias',    7.00, true),
  ('Vila Estrela',            7.00, true),
  ('Vila Souza',              7.00, true),
  ('Dom Vital',               7.00, true),
  ('Bairro da Pecuária',      7.00, true)
on conflict (bairro) do update
  set taxa = excluded.taxa,
      ativo = excluded.ativo;

-- ---------------------------------------------------------------------
-- Tirar um bairro do ar sem apagar o histórico dos pedidos antigos:
-- ---------------------------------------------------------------------
-- update public.taxas_entrega set ativo = false where bairro = 'Vila Estrela';

-- ---------------------------------------------------------------------
-- Acrescentar um bairro que ficou de fora:
-- ---------------------------------------------------------------------
-- insert into public.taxas_entrega (bairro, taxa) values ('Nome do bairro', 7.00)
-- on conflict (bairro) do nothing;

-- ---------------------------------------------------------------------
-- Conferir como ficou (é exatamente esta lista que o cliente vê):
-- ---------------------------------------------------------------------
select bairro, taxa, ativo from public.taxas_entrega order by bairro;


-- ═══════════════════════════════════════════════════════════════════
-- CONFERÊNCIA FINAL
-- ═══════════════════════════════════════════════════════════════════

insert into public.equipe (user_id, nome, papel)
select id, 'Administrador', 'admin' from auth.users
where email = 'megapizza576@gmail.com'
on conflict (user_id) do nothing;

select u.email, e.papel, 'pronto para administrar' as situacao
  from public.equipe e join auth.users u on u.id = e.user_id;

select * from public.uso_do_banco;
