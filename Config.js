/* =====================================================================
   MEGA PIZZA — configuração
   Preencha os dois valores abaixo com os dados do seu projeto Supabase.
   Onde achar: painel do Supabase → Project Settings → API.
 
   A chave abaixo é a pública (sb_publishable_...): ela só consegue ler o
   cardápio e criar pedido, e pode ficar visível no site. A outra chave,
   a secreta (sb_secret_...), NUNCA vem para cá — ela ignora todas as
   proteções do banco e vive só no computador da pizzaria, dentro do
   agente de impressão.
   ===================================================================== */
window.MEGA_CONFIG = {
  /* Project Settings → API → Project URL */
  SUPABASE_URL: 'https://kikydfebqdxvwkkqqfke.supabase.co',
 
  /* Settings → API Keys → Legacy API keys → anon public
     (a chave nova, sb_publishable_..., ainda é recusada pelo login) */
  SUPABASE_ANON_KEY: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Imtpa3lkZmVicWR4dndra3FxZmtlIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODc4NTUxOTYsImV4cCI6MjEwMzQzMTE5Nn0.P-Qayr-1Qs7Visv7r1_FSsxBSr5IGcAh1LXAMbr0o8o',
 
  /* true  = quem chega faz login ou cadastro antes de ver o cardápio
     false = o cardápio abre direto e o cadastro só aparece no checkout
 
     Pedir cadastro na porta custa venda de cliente novo. Se notar queda
     de pedido, troque para false: quem já tem conta continua entrando
     pelo botão do checkout e nada se perde.
     Mesa nunca pede cadastro, independente desta linha. */
  EXIGIR_LOGIN: true
};
 
