# Comece aqui

Do zero até a pizzaria recebendo pedido de verdade. Uns 30 minutos, uma
vez só. Faça na ordem — cada passo depende do anterior.

O site fica no GitHub, que é de graça. Os dados ficam no Supabase, que
também é de graça até 50.000 pessoas ativas por mês. Nenhum dos dois pede
cartão.

---

## Parte 1 — O banco (Supabase)

Sem esta parte, cada aparelho guarda os próprios dados: o pedido feito no
celular do cliente não chega no seu computador. É aqui que isso se resolve.

**1.1** Entre em [supabase.com](https://supabase.com), crie a conta e
clique em **New project**.
Região: **South America (São Paulo)**. Guarde a senha do banco que ele
pedir.
Espere uns 2 minutos até o projeto ficar pronto.

**1.2** Menu lateral → **Authentication** → **Users** → **Add user** →
**Create new user**.
E-mail: o seu, de administrador. Senha: com 6 caracteres ou mais.
Marque **Auto confirm user**.

**1.3** Menu lateral → **SQL Editor** → **New query**.
Abra o arquivo `supabase/INSTALAR-TUDO.sql`, copie tudo, cole ali e clique
em **Run**.

> Se o e-mail que você criou no passo 1.2 for diferente do que está no
> arquivo, troque antes de rodar: ele aparece no cabeçalho e no comando do
> fim.

No final ele mostra uma linha com o seu e-mail e **"pronto para
administrar"**. Se aparecer, o banco está de pé.

**1.4** **Authentication** → **Providers** → **Email**:
deixe **Enable signup** ligado, desligue **Confirm email**.
Sem isso, cada cliente precisa abrir o e-mail antes de pedir.

**1.5** **Project Settings** → **API**. Deixe esta tela aberta: você vai
copiar dois valores dela no próximo passo.

---

## Parte 2 — O site (GitHub)

**2.1** Abra o arquivo `config.js` e cole os dois valores da tela anterior:

```js
SUPABASE_URL:      'https://abcdefgh.supabase.co',   // Project URL
SUPABASE_ANON_KEY: 'eyJhbGciOi...',                  // anon public
```

A chave `anon` pode ficar visível no site — é pública por natureza, e quem
protege o banco são as regras de acesso que o SQL criou. A outra chave, a
`service_role`, não vai para o GitHub em hipótese alguma.

**2.2** Suba os arquivos no repositório. Se já existe um repositório
publicado, substitua os arquivos antigos pelos desta pasta.

O `index.html` precisa ficar na raiz, senão o endereço do cardápio não
abre direto.

**2.3** **Settings** → **Pages** → Source: *Deploy from a branch*, Branch:
`main`, pasta `/ (root)` → **Save**.
Um ou dois minutos depois, o endereço aparece no topo dessa mesma tela.

**2.4** Abra o site, clique em **⚙️** e entre com o e-mail e a senha do
passo 1.2.

> Se pedir **só a senha**, o site não achou o banco: revise o `config.js`
> e confirme que ele subiu para o GitHub.

**2.5** Ainda na área administrativa, clique em **Salvar alterações**.
Isso publica o cardápio no banco. A partir daqui, preço que você mudar
aparece para todo cliente na hora.

---

## Parte 3 — A impressora (opcional)

O sistema funciona sem isso: na aba **Pedidos** cada comanda tem o botão
**🖨 Imprimir comanda**, que usa a impressora já instalada no Windows.

Para a comanda sair sozinha, sem ninguém clicar:

**3.1** No computador da pizzaria, instale o [Node.js](https://nodejs.org)
(versão LTS) e copie a pasta `impressora` para lá.

**3.2** Abra o Prompt de Comando nessa pasta e rode `npm install`.

**3.3** Copie `config.exemplo.json` para `config.json` e preencha. A
`serviceRoleKey` fica em **Project Settings → API → service_role** — essa
chave existe só neste computador.

**3.4** Rode `npm run testar`. Ele diz onde parou, se parar. Saindo o papel
de teste, rode `npm start` e deixe a janela aberta.

---

## Parte 4 — As mesas (opcional)

Abra `qrcodes.html`, confira o endereço do site, escolha quantas mesas tem
e clique em **Imprimir**. Recorte e cole um cartão em cada mesa.

Quem ler o código pede direto da mesa: sem endereço, sem taxa, sem escolher
pagamento, e o pedido entra já aceito na cozinha.

---

## Conferência final

Três testes que provam que está tudo ligado:

1. **Dois aparelhos.** Faça um pedido pelo celular e veja se ele aparece no
   computador, na aba Pedidos. Se aparecer, o banco está funcionando.
2. **Cardápio compartilhado.** Mude um preço na área administrativa, salve,
   e abra o site noutro aparelho. O preço novo tem que estar lá.
3. **Mesa.** Abra o site com `?mesa=1` no fim do endereço. Tem que aparecer
   a faixa vermelha da mesa 1.

---

## Depois que estiver rodando

- **Ajuste as taxas de entrega** em `supabase/bairros.sql` ou direto na
  tabela `taxas_entrega`. Os 12 bairros de Ipameri entram a R$ 7,00, que é
  um valor de partida, não o seu preço.
- **Não coloque fotos pesadas nos produtos.** O cardápio inteiro viaja
  junto; fotos grandes consomem os 5 GB mensais rápido. Prefira imagens
  hospedadas fora, guardando só o endereço.
- **Confira o uso do banco** de vez em quando com
  `select * from public.uso_do_banco;` no SQL Editor.
- **Troque a senha do administrador** se ela já circulou por mensagem.

Se algo travar, o [INSTALACAO.md](INSTALACAO.md) tem uma seção "Quando
alguma coisa não funciona" com os erros mais prováveis e o que fazer.
