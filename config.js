/* =====================================================================
   MEGA PIZZA — configuração
   Preencha os dois valores abaixo com os dados do seu projeto Supabase.
   Onde achar: painel do Supabase → Project Settings → API.

   A chave "anon" é pública de propósito: ela só consegue ler o cardápio
   e criar pedido. Nunca coloque aqui a chave "service_role" — essa vai
   só no computador da pizzaria, dentro do agente de impressão.
   ===================================================================== */
window.MEGA_CONFIG = {
  /* Project Settings → API → Project URL */
  SUPABASE_URL: 'https://SEU-PROJETO.supabase.co',

  /* Project Settings → API → anon public */
  SUPABASE_ANON_KEY: 'COLE-AQUI-SUA-CHAVE-ANON',

  /* true  = quem chega faz login ou cadastro antes de ver o cardápio
     false = o cardápio abre direto e o cadastro só aparece no checkout

     Pedir cadastro na porta custa venda de cliente novo. Se notar queda
     de pedido, troque para false: quem já tem conta continua entrando
     pelo botão do checkout e nada se perde.
     Mesa nunca pede cadastro, independente desta linha. */
  EXIGIR_LOGIN: true
};
