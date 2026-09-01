# Mega Pizza

Sistema de pedidos da Mega Pizza: cardápio digital para o cliente, painel de
pedidos em tempo real para a pizzaria e impressão automática na Epson térmica.

```
Cliente (index.html) ──┐
                       ├──> Supabase (banco) ──> agente.js ──> Epson
Pizzaria (painel.html) ┘
```

> **Instalando pela primeira vez?** Siga o
> [COMECE-AQUI.md](COMECE-AQUI.md): do zero até receber pedido de verdade,
> na ordem certa, em uns 30 minutos.

## O que tem aqui

| Caminho | O que é |
|---|---|
| `index.html` | Cardápio do cliente: carrinho, checkout e acompanhamento do pedido |
| `painel.html` | Painel da pizzaria: pedidos ao vivo, status, resumo do dia |
| `qrcodes.html` | Gera os QR Codes das mesas, prontos para imprimir |
| `ferramentas/verificar-projeto.py` | Passa o pente fino no projeto e aponta o que está quebrado |
| `config.js` | Endereço e chave pública do servidor — os dois arquivos acima leem daqui |
| `supabase/INSTALAR-TUDO.sql` | **Atalho:** as doze etapas do banco num arquivo só |
| `supabase/schema.sql` | Cria o banco inteiro. Cola no SQL Editor e roda |
| `supabase/v2-clientes-e-mesas.sql` | Segunda parte do banco: conta do cliente, mesas e separação da equipe |
| `supabase/v3-chat.sql` | Terceira parte: conversa entre cliente e pizzaria |
| `supabase/v4-entrega-sempre.sql` | Quarta parte: taxa de entrega cobrada em todo pedido |
| `supabase/v5-pix-liberacao.sql` | Quinta parte: pedido em Pix só entra na cozinha depois de pago |
| `supabase/v6-mesa-direto.sql` | Sexta parte: pedido de mesa entra direto, sem espera |
| `supabase/v7-mesa-paga-no-caixa.sql` | Sétima parte: mesa acerta no caixa |
| `supabase/v8-fechar-mesa.sql` | Oitava parte: fechar a mesa sem perder o histórico |
| `supabase/v9-mesa-limpeza.sql` | Nona parte: mesa limpa ou suja |
| `supabase/v10-comanda-da-mesa.sql` | Décima parte: comanda da mesa visível pelo QR |
| `supabase/v11-limpar-comanda.sql` | Décima primeira: limpar a comanda de cada mesa |
| `supabase/v12-desempenho.sql` | Décima segunda: índices, medição de uso e arquivamento |
| `supabase/bairros.sql` | Só os bairros e as taxas de entrega, para ajustar quando quiser |
| `impressora/` | Agente que imprime na Epson, com `npm run testar` para diagnosticar |
| [`COMECE-AQUI.md`](COMECE-AQUI.md) | **Comece por aqui:** GitHub + Supabase, do zero ao ar |
| [`INSTALACAO.md`](INSTALACAO.md) | Passo a passo detalhado e o que fazer quando algo falha |
| [`ARQUITETURA.md`](ARQUITETURA.md) | O desenho do sistema e o que já existe de cada parte |

## Publicar no GitHub Pages

O site é feito de arquivos estáticos, então o próprio GitHub hospeda de
graça e com HTTPS — que o Supabase exige.

### Pelo site do GitHub (sem instalar nada)

1. Em [github.com/new](https://github.com/new), crie um repositório
   **público** chamado `mega-pizza`. Não marque nenhuma opção extra.
2. Na tela seguinte, clique em **uploading an existing file**.
3. Arraste para lá todos os arquivos e pastas deste projeto.
4. Escreva "primeira versão" e clique em **Commit changes**.
5. Vá em **Settings** → **Pages**. Em *Source*, escolha **Deploy from a
   branch**; em *Branch*, escolha `main` e a pasta `/ (root)`. Clique em **Save**.
6. Espere um ou dois minutos e recarregue a página. O endereço aparece no
   topo:

```
https://SEU-USUARIO.github.io/mega-pizza/            → cardápio
https://SEU-USUARIO.github.io/mega-pizza/painel.html → painel da equipe
```

### Pelo terminal, se preferir

```bash
git init
git add .
git commit -m "primeira versão"
git branch -M main
git remote add origin https://github.com/SEU-USUARIO/mega-pizza.git
git push -u origin main
```

Depois é só fazer o passo 5 acima.

### Atualizar depois

Editou alguma coisa? No site do GitHub, abra o arquivo, clique no lápis,
edite e commite. Pelo terminal:

```bash
git add .
git commit -m "o que mudou"
git push
```

O Pages republica sozinho em cerca de um minuto.

### Domínio próprio

Se você tem um domínio (ex.: `megapizza.com.br`), coloque em **Settings** →
**Pages** → *Custom domain* e aponte o DNS do domínio para o GitHub. Aí o
cardápio fica no seu endereço, não no `github.io`.

## Antes de subir: as duas chaves

O repositório é público, então vale saber o que pode e o que não pode ficar
nele.

**Pode:** a chave `anon` no `config.js`. Ela é pública por natureza e só
consegue ler o cardápio e criar pedido. Quem protege o banco são as regras
de acesso (RLS) que o `schema.sql` cria — ninguém enxerga pedido de outro
cliente nem altera preço por fora.

**Não pode, nunca:** a chave `service_role`. Ela ignora todas as regras e
dá acesso total ao banco. Ela vive só no `impressora/config.json`, no
computador da pizzaria, e o `.gitignore` deste repositório já bloqueia esse
arquivo. Se ela vazar num commit, troque a chave no Supabase na hora —
apagar o commit depois não resolve.

## Como fica o dia a dia

**Cliente:** monta o carrinho → nome e WhatsApp → endereço, e a taxa aparece
sozinha pelo bairro → pagamento → confirma. Recebe o número do pedido e
acompanha o status na própria tela. Se criar conta, os dados já vêm
preenchidos no pedido seguinte.

**Na mesa:** o QR Code da mesa abre o cardápio em modo comanda — sem
endereço, sem taxa, marcado como *Mesa 5* no painel e na comanda impressa.

**Mensagem do cliente** também cai no painel com bipe, no botão Mensagens, e
a resposta sai dali mesmo.

**Pizzaria:** o pedido cai no painel com um bipe e já sai impresso na Epson. **Aceitar** manda para a
impressora. Depois é só ir tocando: forno → pronto → saiu → entregue. O
cliente vê cada etapa.

**Impressora desligada?** O pedido não some: fica marcado como não impresso e
sai assim que ela voltar.

## Ainda não está pronto

Ficou de fora de propósito, para não atrasar o que faz a loja girar: cupons,
fidelidade, área do entregador, Pix com QR Code automático e relatórios por
período. Todos encaixam sem refazer nada — o banco já guarda o que eles
precisam.
