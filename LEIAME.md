# Agente de impressão

Roda no computador da pizzaria. A cada poucos segundos ele pergunta ao
servidor se existe pedido para imprimir, monta a comanda e manda para a
Epson. O navegador nunca fala com a impressora — é isso que faz a impressão
sair sozinha, sem ninguém clicar em nada.

```bash
npm install
copy config.exemplo.json config.json    # no Windows
npm run testar                          # sai um papel de teste
npm start                               # deixa rodando
```

O `npm run testar` é o atalho para descobrir onde a impressão para: ele
checa Node, dependências, configuração e conversa com a Epson, dizendo em
qual dos quatro pontos falhou. Para tentar achar a impressora sozinho:

```bash
npm run testar -- printer:auto
```

**A impressão automática só funciona depois que o Supabase estiver no ar**,
porque o agente lê os pedidos de lá. Enquanto isso, imprima pelo próprio
site: na área administrativa, aba Pedidos, cada comanda tem o botão
**🖨 Imprimir comanda**, que usa a impressora já instalada no Windows.

O passo a passo completo, com os endereços de impressora aceitos, está em
[../INSTALACAO.md](../INSTALACAO.md#6-ligar-a-impressora).

**Atenção:** o `config.json` guarda a chave `service_role`, que dá acesso
total ao banco. Ele nunca vai para o GitHub — o `.gitignore` do projeto já
bloqueia. Esse arquivo existe só neste computador.
