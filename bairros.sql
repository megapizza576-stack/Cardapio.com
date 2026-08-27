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
