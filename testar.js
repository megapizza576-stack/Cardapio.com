/* =====================================================================
   MEGA PIZZA — teste da impressora

   Roda sozinho, sem depender do site nem do banco. Serve para descobrir
   onde a impressão está parando antes de culpar o sistema.

   Uso:  npm run testar
   ===================================================================== */
const fs = require('fs');
const path = require('path');

console.log('\n=== TESTE DA IMPRESSORA — MEGA PIZZA ===\n');

/* ---------------------------------------------------------------- 1 */
console.log('1) Node.js instalado');
console.log('   versão:', process.version);
const maior = Number(process.version.slice(1).split('.')[0]);
if (maior < 18) {
  console.log('   ⚠ versão antiga. Instale a versão LTS em nodejs.org\n');
} else {
  console.log('   ok\n');
}

/* ---------------------------------------------------------------- 2 */
console.log('2) Dependências instaladas');
let ThermalPrinter, PrinterTypes;
try {
  ({ ThermalPrinter, PrinterTypes } = require('node-thermal-printer'));
  console.log('   ok\n');
} catch (e) {
  console.log('   ✗ faltando. Rode:  npm install');
  console.log('   (precisa de internet nesta máquina)\n');
  process.exit(1);
}

/* ---------------------------------------------------------------- 3 */
console.log('3) Arquivo de configuração');
const cfgPath = path.join(__dirname, 'config.json');
if (!fs.existsSync(cfgPath)) {
  console.log('   ✗ config.json não existe.');
  console.log('   Copie config.exemplo.json para config.json e preencha.\n');
  process.exit(1);
}
let cfg;
try {
  cfg = JSON.parse(fs.readFileSync(cfgPath, 'utf8'));
} catch (e) {
  console.log('   ✗ config.json com erro de digitação (vírgula ou aspas):', e.message, '\n');
  process.exit(1);
}
if (!cfg.impressoraCaixa) {
  console.log('   ✗ falta "impressoraCaixa" no config.json\n');
  process.exit(1);
}
console.log('   impressora:', cfg.impressoraCaixa);
console.log('   ok\n');

/* ---------------------------------------------------------------- 4 */
console.log('4) Conversando com a impressora...');

const destino = process.argv[2] || cfg.impressoraCaixa;
const impressora = new ThermalPrinter({
  type: PrinterTypes.EPSON,
  interface: destino,
  width: cfg.colunas || 42,
  options: { timeout: 6000 }
});

(async () => {
  let conectada = false;
  try {
    conectada = await impressora.isPrinterConnected();
  } catch (e) {
    conectada = false;
  }

  if (!conectada) {
    console.log('   ✗ não consegui falar com', destino, '\n');
    console.log('   O que checar, na ordem:\n');
    if (destino.startsWith('tcp://')) {
      const ip = destino.replace('tcp://', '').split(':')[0];
      console.log('   • A Epson está ligada e com papel?');
      console.log('   • O IP está certo? Imprima a folha de teste dela');
      console.log('     (costuma ser segurar o botão Feed ao ligar).');
      console.log('   • Este computador alcança a impressora? Rode:  ping ' + ip);
      console.log('   • Firewall do Windows liberando a porta 9100?');
    } else {
      console.log('   • O nome está idêntico ao de Dispositivos e Impressoras,');
      console.log('     acentos e espaços inclusive?');
      console.log('   • Tente:  npm run testar -- printer:auto');
      console.log('   • Imprima uma página de teste pelo Windows primeiro.');
      console.log('     Se nem por lá sair, o problema é o driver, não o sistema.');
    }
    console.log('');
    process.exit(1);
  }

  console.log('   ok, impressora respondeu\n');
  console.log('5) Mandando o papel de teste...');

  impressora.alignCenter();
  impressora.setTextQuadArea();
  impressora.bold(true);
  impressora.println('MEGA PIZZA');
  impressora.bold(false);
  impressora.setTextNormal();
  impressora.println('');
  impressora.println('TESTE DE IMPRESSAO');
  impressora.println(new Date().toLocaleString('pt-BR'));
  impressora.drawLine();
  impressora.alignLeft();
  impressora.println('Se voce esta lendo isto no papel,');
  impressora.println('a impressora esta pronta.');
  impressora.println('');
  impressora.println('Agora rode:  npm start');
  impressora.println('e faca um pedido de teste no site.');
  impressora.drawLine();
  impressora.alignCenter();
  impressora.println('caixa: ' + destino);
  impressora.cut();

  try {
    await impressora.execute();
    console.log('   ok — confira o papel\n');
    console.log('Tudo certo. Deixe o agente rodando com:  npm start\n');
  } catch (e) {
    console.log('   ✗ a impressora respondeu mas recusou o papel:', e.message, '\n');
    process.exit(1);
  }
})();
