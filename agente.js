/* =====================================================================
   MEGA PIZZA — agente de impressão
   Roda no computador da pizzaria. A cada poucos segundos ele pergunta ao
   servidor se existe pedido para imprimir, monta a comanda e manda para a
   Epson. O navegador nunca fala com a impressora — é isso que faz a
   impressão funcionar sem ninguém clicar em nada.
   ===================================================================== */
const fs = require('fs');
const path = require('path');
const { createClient } = require('@supabase/supabase-js');
const { ThermalPrinter, PrinterTypes } = require('node-thermal-printer');

const cfgPath = path.join(__dirname, 'config.json');
if (!fs.existsSync(cfgPath)) {
  console.error('Falta o arquivo config.json. Copie config.exemplo.json para config.json e preencha.');
  process.exit(1);
}
const cfg = JSON.parse(fs.readFileSync(cfgPath, 'utf8'));

const db = createClient(cfg.supabaseUrl, cfg.serviceRoleKey, {
  auth: { persistSession: false }
});

/* 'novo'   = imprime assim que o cliente confirma (padrão)
   'aceito' = imprime só depois de alguém aceitar no painel */
const STATUS_GATILHO = cfg.imprimirQuando || 'novo';
const INTERVALO = (cfg.intervaloSegundos || 5) * 1000;
const LARGURA = cfg.colunas || 42;

/* ------------------------------------------------------------------ */
/* formatação                                                          */
/* ------------------------------------------------------------------ */
const dinheiro = v => 'R$ ' + Number(v || 0).toFixed(2).replace('.', ',');

const PAGAMENTO = {
  pix: 'PIX', dinheiro: 'DINHEIRO', cartao_entrega: 'CARTAO NA ENTREGA',
  na_mesa: 'ACERTA NO CAIXA'
};

function linhaDupla(esq, dir) {
  const espaco = Math.max(1, LARGURA - esq.length - dir.length);
  return esq + ' '.repeat(espaco) + dir;
}

function hora(ts) {
  return new Date(ts).toLocaleString('pt-BR', {
    day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit',
    timeZone: cfg.fusoHorario || 'America/Sao_Paulo'
  });
}

/* Impressora térmica não tem acento: vira caractere quebrado no papel. */
function semAcento(s) {
  return String(s == null ? '' : s)
    .normalize('NFD').replace(/[\u0300-\u036f]/g, '')
    .replace(/[^\x20-\x7E\n]/g, '');
}

function conectar(destino) {
  return new ThermalPrinter({
    type: PrinterTypes.EPSON,
    interface: destino,
    width: LARGURA,
    removeSpecialCharacters: false,
    options: { timeout: 5000 }
  });
}

/* ------------------------------------------------------------------ */
/* via do caixa: tudo que o atendente precisa                          */
/* ------------------------------------------------------------------ */
async function imprimirCaixa(p) {
  const impressora = conectar(cfg.impressoraCaixa);

  impressora.alignCenter();
  impressora.setTextQuadArea();
  impressora.bold(true);
  impressora.println(semAcento(cfg.nomeLoja || 'MEGA PIZZA'));
  impressora.bold(false);
  impressora.setTextNormal();
  impressora.println('');
  impressora.setTextDoubleHeight();
  impressora.bold(true);
  impressora.println('PEDIDO #' + p.numero);
  impressora.bold(false);
  impressora.setTextNormal();
  impressora.println(hora(p.criado_em));
  impressora.println(
    p.tipo === 'entrega' ? '*** ENTREGA ***'
    : p.tipo === 'mesa'  ? '*** MESA ' + semAcento(p.mesa) + ' ***'
    : '*** RETIRADA NA LOJA ***');
  impressora.drawLine();

  impressora.alignLeft();
  impressora.bold(true);
  impressora.println(semAcento(p.cliente_nome));
  impressora.bold(false);
  impressora.println(semAcento(p.cliente_telefone));

  if (p.tipo === 'entrega') {
    impressora.println('');
    impressora.println(semAcento(p.rua + ', ' + p.numero_endereco));
    if (p.complemento) impressora.println(semAcento(p.complemento));
    impressora.println(semAcento(p.bairro) + (p.cep ? ' - ' + semAcento(p.cep) : ''));
    if (p.referencia) impressora.println(semAcento('Ref: ' + p.referencia));
  }

  impressora.drawLine();
  (p.itens || []).forEach(i => {
    impressora.bold(true);
    impressora.println(semAcento(linhaDupla(
      i.qty + 'x ' + i.name,
      dinheiro(i.unitPrice * i.qty)
    )));
    impressora.bold(false);
    if (i.variantLabel) impressora.println(semAcento('   ' + i.variantLabel));
  });

  impressora.drawLine();
  impressora.println(semAcento(linhaDupla('SUBTOTAL', dinheiro(p.subtotal))));
  if (Number(p.taxa_entrega) > 0) {
    impressora.println(semAcento(linhaDupla('ENTREGA', dinheiro(p.taxa_entrega))));
  } else if (p.tipo === 'entrega') {
    impressora.println(semAcento(linhaDupla('ENTREGA', 'GRATIS')));
  }
  if (Number(p.desconto) > 0) {
    impressora.println(semAcento(linhaDupla('DESCONTO', '-' + dinheiro(p.desconto))));
  }
  impressora.setTextDoubleHeight();
  impressora.bold(true);
  impressora.println(semAcento(linhaDupla('TOTAL', dinheiro(p.total))));
  impressora.bold(false);
  impressora.setTextNormal();

  impressora.drawLine();
  impressora.println('PAGAMENTO: ' + (PAGAMENTO[p.pagamento] || semAcento(p.pagamento)));
  if (p.troco_para) {
    impressora.bold(true);
    impressora.println('TROCO PARA ' + dinheiro(p.troco_para) +
      '  (levar ' + dinheiro(Number(p.troco_para) - Number(p.total)) + ')');
    impressora.bold(false);
  }

  if (p.observacao) {
    impressora.drawLine();
    impressora.println('OBS:');
    impressora.println(semAcento(p.observacao));
  }

  impressora.println('');
  impressora.alignCenter();
  impressora.println(semAcento('Obrigado pelo pedido!'));
  impressora.cut();

  await impressora.execute();
}

/* ------------------------------------------------------------------ */
/* laço principal                                                      */
/* ------------------------------------------------------------------ */
let rodando = false;

async function rodada() {
  if (rodando) return;
  rodando = true;
  try {
    // 'aguardando_pagamento' fica de fora de propósito: pedido em Pix só
    // imprime depois que alguém confirma o recebimento no painel.
    const statuses = STATUS_GATILHO === 'novo'
      ? ['novo', 'aceito', 'preparando']
      : ['aceito', 'preparando', 'pronto', 'saiu'];

    const { data, error } = await db
      .from('pedidos')
      .select('*')
      .in('status', statuses)
      .eq('impresso_caixa', false)
      .order('numero', { ascending: true })
      .limit(10);

    if (error) throw error;

    for (const p of data || []) {
      const patch = {};

      if (!p.impresso_caixa) {
        await imprimirCaixa(p);
        patch.impresso_caixa = true;
        console.log(new Date().toLocaleTimeString('pt-BR'), '· caixa   · pedido #' + p.numero);
      }
      // só existe a via do caixa; a marca da cozinha some junto para o
      // pedido não ficar preso na fila da impressora
      if (!p.impresso_cozinha) patch.impresso_cozinha = true;

      if (Object.keys(patch).length) {
        await db.from('pedidos').update(patch).eq('id', p.id);
      }
    }
  } catch (err) {
    // erro de rede ou impressora fora do ar: avisa e tenta de novo na
    // próxima rodada. O pedido continua marcado como não impresso.
    const m = err.message || String(err);
    console.error(new Date().toLocaleTimeString('pt-BR'), '· ERRO ·', m);
    if (/fetch|network|ENOTFOUND|ECONNREFUSED/i.test(m)) {
      console.error('   → não alcancei o Supabase. Confira supabaseUrl e a internet.');
    } else if (/JWT|apikey|invalid|401/i.test(m)) {
      console.error('   → chave recusada. Use a service_role, não a anon.');
    } else if (/relation|does not exist|schema/i.test(m)) {
      console.error('   → tabela não encontrada. Rode INSTALAR-TUDO.sql no Supabase.');
    } else if (/timeout|EHOSTUNREACH|ECONNRESET|printer/i.test(m)) {
      console.error('   → impressora não respondeu. Rode: npm run testar');
    }
  } finally {
    rodando = false;
  }
}

console.log('Agente de impressão da ' + (cfg.nomeLoja || 'Mega Pizza') + ' ligado.');
console.log(STATUS_GATILHO === 'novo'
  ? 'Imprimindo todo pedido confirmado, a cada ' + (INTERVALO / 1000) + 's.'
  : 'Imprimindo pedidos aceitos no painel, a cada ' + (INTERVALO / 1000) + 's.');
console.log('Impressora: ' + cfg.impressoraCaixa);
console.log('Deixe esta janela aberta. Ctrl+C encerra.');
console.log('Se nada sair no papel, pare com Ctrl+C e rode:  npm run testar\n');

rodada();
setInterval(rodada, INTERVALO);
