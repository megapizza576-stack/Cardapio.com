# Instalação

Do zero até o primeiro pedido impresso. Reserve uma hora na primeira vez.

---

## Atalho: instalar tudo de uma vez

Se você não quer rodar arquivo por arquivo, use `supabase/INSTALAR-TUDO.sql`.
Ele junta as doze etapas na ordem certa, já com o e-mail do administrador
preenchido, e termina mostrando uma linha de conferência.

1. Crie o projeto no Supabase (passo 1 abaixo).
2. Crie seu usuário em **Authentication → Users** (passo 2 abaixo).
3. Cole o `INSTALAR-TUDO.sql` inteiro no **SQL Editor** e clique em **Run**.
4. Siga do passo 3 em diante.

O resto desta página explica cada etapa separadamente, para quando você
precisar mexer só numa parte.

---

## 1. Criar o banco

1. Crie uma conta em [supabase.com](https://supabase.com) e um projeto novo.
   Escolha a região **South America (São Paulo)** — menos atraso.
2. No menu lateral: **SQL Editor** → **New query**.
3. Cole o conteúdo inteiro de `supabase/schema.sql` e clique em **Run**.
4. Os bairros de Ipameri já vêm cadastrados, mas todos com taxa de R$ 7,00 —
   um valor de partida, não o seu preço. Ajuste antes de abrir para o
   cliente: ou direto em **Table Editor** → `taxas_entrega`, ou editando os
   valores de `supabase/bairros.sql` e rodando esse arquivo no SQL Editor.
   É esse número que entra no total do pedido.

5. Ainda no **SQL Editor**, abra o arquivo
   `supabase/v2-clientes-e-mesas.sql`, **troque o e-mail que aparece perto do
   topo** pelo e-mail que você vai usar como administrador (o do próximo
   passo) e rode. Ele cria o cadastro de clientes, os pedidos de mesa e a
   tabela `equipe`.
6. Rode também, nesta ordem: `supabase/v3-chat.sql` (conversa entre cliente e
   pizzaria), `supabase/v4-entrega-sempre.sql` (taxa de entrega em todo
   pedido) e `supabase/v5-pix-liberacao.sql` (pedido em Pix retido até a
   confirmação do pagamento) , `supabase/v6-mesa-direto.sql` (pedido de mesa
   entra direto na cozinha) , `supabase/v7-mesa-paga-no-caixa.sql` (mesa
   acerta no caixa, sem escolher pagamento no site) e
   `supabase/v8-fechar-mesa.sql` (botão de fechar a mesa) e
   `supabase/v9-mesa-limpeza.sql` (mesa limpa ou suja) e
   `supabase/v10-comanda-da-mesa.sql` (o cliente vê a comanda da mesa) e
   `supabase/v11-limpar-comanda.sql` (limpar a comanda de uma mesa) e
   `supabase/v12-desempenho.sql` (índices e medição de uso, para quando o
   movimento crescer).

A entrega é cobrada em todo pedido, sem cortesia por valor. O preço sai da
tabela `taxas_entrega`, por bairro. Se um dia quiser dar entrega grátis
acima de certo valor, a regra precisa entrar em dois lugares: na função
`criar_pedido` (no `v4-entrega-sempre.sql`) e na constante
`ENTREGA_GRATIS_ACIMA` no `index.html`. O banco é quem manda; o site só
mostra.

## 2. Criar o login da equipe

1. **Authentication** → **Users** → **Add user** → **Create new user**.
2. E-mail e senha (ex.: `admin@megapizza.com.br`). Marque *Auto confirm user*.
   Use o mesmo e-mail que você colocou no `v2-clientes-e-mesas.sql`.
3. Se você criou o usuário **depois** de rodar o SQL, rode este comando para
   inscrever a pessoa na equipe — sem isso ela entra no site, mas não
   administra nada:

```sql
insert into public.equipe (user_id, nome, papel)
select id, 'Administrador', 'admin' from auth.users
where email = 'admin@megapizza.com.br'
on conflict (user_id) do nothing;
```

4. Em **Authentication** → **Providers** → **Email**, deixe *Enable signup*
   **ligado**. Seus clientes precisam poder criar conta.

> Antes, ligar o cadastro público era perigoso, porque qualquer conta virava
> administrador. Agora não: quem manda no cardápio e nos pedidos é a tabela
> `equipe`, e ninguém entra nela sozinho — só por comando seu no SQL Editor.
> Cliente que cria conta enxerga apenas os próprios pedidos.

Para dar acesso a mais gente depois (atendente, cozinha, entregador), crie o
usuário em **Users** e rode o mesmo `insert` trocando o e-mail e o papel.

## 3. Conectar o site ao banco

Em **Project Settings** → **API**, copie:

- **Project URL**
- **anon public**

Cole os dois no `config.js`:

```js
window.MEGA_CONFIG = {
  SUPABASE_URL: 'https://abcdefgh.supabase.co',
  SUPABASE_ANON_KEY: 'eyJhbGciOi...'
};
```

## 4. Publicar o cardápio pela primeira vez

A tabela `cardapio` nasce vazia. Para preencher:

1. Abra o `index.html` (pode ser um duplo clique, direto do seu computador).
2. Entre na área administrativa com o e-mail e a senha do passo 2.
3. Clique em **Salvar alterações**.

Pronto: o cardápio foi publicado no servidor. Daí em diante, toda alteração
de preço aparece para qualquer cliente na hora — que era o problema do
arquivo antigo, onde a edição ficava presa no navegador de quem editou.

## 5. Subir o site

Está no [README](README.md#publicar-no-github-pages): repositório no GitHub,
Pages ligado, endereço pronto.

Depois de publicado, teste um pedido de mentira pelo celular e veja se ele
aparece em `painel.html`. Se aparecer, o mais difícil já passou.

## 6. Ligar a impressora

No computador da pizzaria (Windows serve):

1. Instale o [Node.js](https://nodejs.org), versão LTS.
2. Copie a pasta `impressora` para o PC.
3. Abra o Prompt de Comando nessa pasta e rode:

```bash
npm install
```

4. Copie `config.exemplo.json` para `config.json` e preencha. A
   `serviceRoleKey` está em **Project Settings** → **API** → *service_role*.

   O agente vem configurado para imprimir assim que o cliente confirma
   (`"imprimirQuando": "novo"`). Se preferir que a comanda só saia depois
   de alguém conferir e aceitar no painel, troque para `"aceito"` — poupa
   papel quando o pedido é recusado, mas atrasa a cozinha.

**Endereço da impressora**, conforme a ligação da sua Epson:

| Como está ligada | O que escrever em `impressoraCaixa` |
|---|---|
| Rede/Ethernet | `tcp://192.168.0.100:9100` — troque pelo IP da Epson |
| USB no Windows | `printer:Nome Da Impressora`, o nome exato de Dispositivos e Impressoras |
| USB, achar sozinho | `printer:auto` |

Se a Epson for de rede e você não souber o IP, imprima a folha de teste dela
(costuma ser segurar o botão *Feed* ao ligar): o IP vem no papel.

O sistema imprime uma via só, a do caixa: número, cliente, endereço,
itens, total, pagamento e troco. Uma impressora basta.

5. Ligue o agente:

```bash
npm start
```

A janela mostra cada impressão. Deixe aberta — fechando, para de imprimir.

### Subir sozinho quando o PC liga

Aperte `Windows + R`, digite `shell:startup` e Enter. Crie nessa pasta um
atalho para um arquivo `iniciar.bat` com o conteúdo:

```bat
cd /d C:\caminho\para\impressora
npm start
```

---

## Mesas: o QR Code de cada mesa

Um pedido feito na mesa não tem endereço nem taxa. O cardápio entende isso
sozinho quando o número da mesa vem no endereço:

```
https://SEU-USUARIO.github.io/mega-pizza/?mesa=5
```

Você não precisa montar isso à mão: abra `qrcodes.html`, que fica junto do
cardápio em `seusite.com/qrcodes.html`. Confira o endereço, escolha quantas
mesas tem e clique em **Imprimir** — sai uma folha com um cartão por mesa,
com o número grande e o código já apontando para a mesa certa.

Quem abrir por esse QR Code vê uma faixa vermelha no topo, o carrinho passa a
se chamar **Comanda · Mesa 5**, o checkout pula endereço e entrega, e o
telefone vira opcional — o cliente está aí na sua frente. No painel e no papel
impresso, o pedido sai marcado como **MESA 5**.

Quem abrir o endereço normal, sem `?mesa=`, continua vendo o cardápio de
delivery como sempre.

---

## Quando alguma coisa não funciona

**O cardápio abre mas os preços são os antigos.** O `config.js` está em
branco ou com os dados errados. Abra o console do navegador (F12) e veja se
aparece erro do Supabase.

**"Preço inválido" ao confirmar o pedido.** O cardápio publicado no banco
está diferente do que o cliente tem em tela — normal logo depois de mudar
preço com alguém no meio do pedido. O cliente recarrega a página e refaz.

**O painel não recebe pedido novo sem atualizar a página.** O tempo real não
subiu. Confira se a última linha do `schema.sql`
(`alter publication supabase_realtime add table public.pedidos`) rodou sem
erro.

**O agente reclama de conexão com a impressora.** Teste o caminho: se for
rede, veja se o PC alcança o IP da Epson; se for USB, confira se o nome em
`config.json` é idêntico ao de Dispositivos e Impressoras, acentos
inclusive.

**Saiu papel com caracteres estranhos.** Sua Epson usa outra tabela de
caracteres. O agente já tira os acentos antes de imprimir, então o texto
deve sair limpo — se ainda vier torto, me diga o modelo exato.

**"Não foi possível carregar" nas abas Pedidos ou Clientes.** O seu usuário
não está na tabela `equipe`. Rode o `insert` do passo 2 com o e-mail certo e
entre de novo.

**O cliente cria conta mas nada acontece.** Se o Supabase estiver exigindo
confirmação de e-mail, ele precisa clicar no link que chegou antes de entrar.
Para tirar essa exigência: **Authentication** → **Providers** → **Email** →
desligue *Confirm email*.

**Nada imprime.** Pare o agente e rode `npm run testar` dentro da pasta
`impressora`. Ele diz em qual ponto parou: Node, dependências, arquivo de
configuração ou a própria Epson. Enquanto isso, imprima pelo site: na área
administrativa, aba Pedidos, cada comanda tem **🖨 Imprimir comanda**, que
usa a impressora instalada no Windows e não depende do agente nem do banco.

**Um pedido não imprimiu.** Ele continua na fila: o agente só marca como
impresso depois que a impressora confirma. Ou espere a próxima rodada, ou
clique em *imprimir de novo* na comanda dentro do painel.
