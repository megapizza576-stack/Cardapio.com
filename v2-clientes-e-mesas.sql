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
where email = 'admin@megapizza.com.br'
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
