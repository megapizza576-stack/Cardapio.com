# Arquitetura

O desenho de onde cada coisa mora e o que já existe de verdade.

```
                          MEGA PIZZA
                              │
                  ┌───────────┴───────────┐
                  │                       │
               CLIENTE                  ADMIN
             index.html          index.html · painel.html
                  │                       │
              Cardápio                Dashboard
              Carrinho                 Pedidos
              Checkout                Clientes
              Comanda                 Impressão
             (mesa/QR)                (impressão)
                  │                       │
                  └───────────┬───────────┘
                              │
                             API
                    Supabase · RPC + RLS
                              │
                        BANCO DE DADOS
              cardapio · pedidos · clientes
              taxas_entrega · equipe · mensagens
                              │
                  ┌───────────┴───────────┐
                  │                       │
              WhatsApp                Impressão
           (só suporte)               agente.js
                                          │
                                        Epson
```

## O que cada parte é, na prática

| Parte | Onde vive | Situação |
|---|---|---|
| Cardápio, carrinho, checkout | `index.html` | Pronto |
| Pizza meio a meio | `index.html` | Pronto |
| Pix com QR Code e valor embutido | `index.html` | Pronto |
| Retenção do pedido até o Pix ser confirmado | `painel.html` + `v5-pix-liberacao.sql` | Pronto (confirmação manual) |
| Comanda de mesa | `index.html` + `?mesa=N` | Pronto |
| Aba Mesas e QR Codes das mesas | `index.html` + `qrcodes.html` | Pronto |
| Conta do cliente | `index.html` + tabela `clientes` | Pronto |
| Área administrativa (produtos, preços, horários) | `index.html` | Pronto |
| Aba Pedidos, Clientes e Conversas | `index.html` | Pronto |
| Chat cliente ↔ pizzaria | `index.html` + tabela `mensagens` | Pronto |
| Painel de pedidos ao vivo | `painel.html` | Pronto |
| Mensagens no painel, com bipe | `painel.html` | Pronto |
| API e regras de acesso | `supabase/*.sql` | Pronto, falta rodar no seu projeto |
| Banco de dados | Supabase | Falta criar |
| Impressão automática ao confirmar | `impressora/agente.js` | Escrito, nunca testado numa Epson de verdade |
| WhatsApp | botão no topo da página | Só suporte: saiu do fluxo de pedido |

## Duas decisões que explicam o resto

**O navegador não fala com a impressora.** Quem imprime é o `agente.js`, rodando no computador da pizzaria: ele pergunta ao banco se há pedido novo e manda para a Epson. Por isso a impressão continua funcionando com o cliente pedindo do celular dele, na rua.

**O preço é conferido no banco.** A função `criar_pedido` compara cada item com o cardápio publicado e recalcula a taxa pelo bairro. O site só mostra os valores; quem decide o que vale é o servidor.

## Enquanto o Supabase não está ligado

O sistema funciona num modo reduzido, para você testar: o cardápio usa a cópia local, os bairros vêm de uma lista embutida e o pedido confirmado fica gravado no próprio navegador, aparecendo na aba Pedidos.

Serve para conhecer o fluxo inteiro. Não serve para atender: o pedido feito no celular do cliente fica no celular dele, e nada é impresso.

## O que ainda não existe

Cupons de desconto, programa de fidelidade, área do entregador, Pix com QR Code automático e relatórios por período. Nenhum deles exige refazer o que está aí — o banco já guarda o que precisam.
