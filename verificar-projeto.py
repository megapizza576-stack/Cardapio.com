#!/usr/bin/env python3
"""
Passa o pente fino no projeto e lista o que está quebrado.

Uso:  python3 ferramentas/verificar-projeto.py

Confere sintaxe dos arquivos, botões sem ação ligada, getElementById sem
elemento, funções nunca usadas, chamadas a tabelas e funções que não
existem no SQL, status e formas de pagamento que o banco não aceita,
arquivos citados na documentação e chave real esquecida no config.js.
"""
import io, os, re, json, subprocess

import sys
# raiz do projeto: a pasta acima desta
RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
problemas = []
avisos = []

def ler(rel):
    return io.open(os.path.join(RAIZ, rel), encoding='utf-8').read()

def corpo_script(html):
    m = re.search(r'<script>\n\(function\(\)\{(.*)\n\}\)\(\);\n</script>', html, re.S)
    return m.group(1) if m else ''

# ---------------------------------------------------------------- 1. sintaxe
for arq in ['index.html', 'painel.html', 'qrcodes.html']:
    js = corpo_script(ler(arq))
    if not js:
        problemas.append(f'{arq}: não achei o bloco de script principal')
        continue
    io.open('/tmp/chk.js', 'w', encoding='utf-8').write('(function(){' + js + '\n})();')
    r = subprocess.run(['node', '--check', '/tmp/chk.js'], capture_output=True, text=True)
    if r.returncode:
        problemas.append(f'{arq}: erro de sintaxe → {r.stderr.strip().splitlines()[0]}')

r = subprocess.run(['node', '--check', os.path.join(RAIZ, 'impressora/agente.js')],
                   capture_output=True, text=True)
if r.returncode:
    problemas.append('agente.js: erro de sintaxe')

r = subprocess.run(['python3', '-m', 'py_compile',
                    os.path.join(RAIZ, 'ferramentas/gerar-qrcodes-mesas.py')],
                   capture_output=True, text=True)
if r.returncode:
    problemas.append('gerar-qrcodes-mesas.py: erro de sintaxe')

# ---------------------------------------------------------------- 2. ids e ações
for arq in ['index.html', 'painel.html', 'qrcodes.html']:
    s = ler(arq)
    ids = set(re.findall(r'id="([A-Za-z0-9_-]+)"', s))
    usados = set(re.findall(r"getElementById\('([A-Za-z0-9_-]+)'\)", s))
    faltando = sorted(u for u in usados if u not in ids)
    if faltando:
        problemas.append(f'{arq}: getElementById sem elemento → {faltando}')

    # botões com data-acao precisam de tratamento
    acoes_btn = set(re.findall(r'data-acao="(\w+)"', s))
    acoes_js = set(re.findall(r"dataset\.acao === '(\w+)'", s))
    orfas = acoes_btn - acoes_js
    mortas = acoes_js - acoes_btn
    if orfas:
        problemas.append(f'{arq}: botão sem ação ligada → {sorted(orfas)}')
    if mortas:
        avisos.append(f'{arq}: ação ligada sem botão → {sorted(mortas)}')

# ---------------------------------------------------------------- 3. funções órfãs
s = ler('index.html')
js = corpo_script(s)
definidas = set(re.findall(r'(?:async\s+)?function\s+([A-Za-z_][\w]*)\s*\(', js))
for nome in sorted(definidas):
    usos = len(re.findall(r'\b' + re.escape(nome) + r'\b', js + s))
    if usos <= 1:
        avisos.append(f'index.html: função definida e nunca usada → {nome}()')

# ---------------------------------------------------------------- 4. RPC × SQL
sql = ''
for f in sorted(os.listdir(os.path.join(RAIZ, 'supabase'))):
    sql += ler('supabase/' + f)
funcoes_sql = set(re.findall(r'create or replace function public\.(\w+)', sql))
tabelas_sql = set(re.findall(r'create table if not exists public\.(\w+)', sql))
tabelas_sql |= set(re.findall(r'create table public\.(\w+)', sql))
views_sql = set(re.findall(r'create or replace view public\.(\w+)', sql))

for arq in ['index.html', 'painel.html']:
    t = ler(arq)
    for rpc in set(re.findall(r"\.rpc\('(\w+)'", t)):
        if rpc not in funcoes_sql:
            problemas.append(f'{arq}: chama rpc {rpc}() que não existe no SQL')
    for tab in set(re.findall(r"\.from\('(\w+)'\)", t)):
        if tab not in tabelas_sql and tab not in views_sql:
            problemas.append(f'{arq}: usa tabela/view {tab} que não existe no SQL')

# ---------------------------------------------------------------- 5. colunas usadas nos updates
colunas_pedidos = set(re.findall(r'^\s+(\w+)\s+(?:uuid|text|integer|numeric|boolean|timestamptz|jsonb)',
                                 sql, re.M))
colunas_pedidos |= set(re.findall(r'add column if not exists (\w+)', sql))
for arq in ['index.html', 'painel.html']:
    t = ler(arq)
    for campo in set(re.findall(r"\.update\(\{(\w+)", t)):
        if campo not in colunas_pedidos:
            problemas.append(f'{arq}: update em coluna desconhecida → {campo}')

# ---------------------------------------------------------------- 6. status coerentes
status_sql = set()
for m in re.finditer(r"status in \(([^)]+)\)", sql):
    status_sql |= set(re.findall(r"'(\w+)'", m.group(1)))
status_js = set(re.findall(r"status\s*:\s*'(\w+)'", ler('index.html')))
for st in status_js:
    if status_sql and st not in status_sql:
        problemas.append(f'index.html: usa status "{st}" que o banco não aceita')

# ---------------------------------------------------------------- 7. pagamentos coerentes
pag_sql = set()
for m in re.finditer(r"pagamento in \(([^)]+)\)", sql):
    pag_sql |= set(re.findall(r"'(\w+)'", m.group(1)))
pag_js = set(re.findall(r"data-pag=\"(\w+)\"", ler('index.html'))) | {'na_mesa'}
faltam = pag_js - pag_sql
if pag_sql and faltam:
    problemas.append(f'formas de pagamento não aceitas pelo banco → {sorted(faltam)}')

# ---------------------------------------------------------------- 8. arquivos citados existem
for doc in ['README.md', 'INSTALACAO.md', 'ARQUITETURA.md']:
    t = ler(doc)
    for ref in set(re.findall(r'`(supabase/[\w.-]+\.sql)`', t)):
        if not os.path.exists(os.path.join(RAIZ, ref)):
            problemas.append(f'{doc}: cita {ref}, que não existe')
existentes = {'supabase/' + f for f in os.listdir(os.path.join(RAIZ, 'supabase')) if f.endswith('.sql')}
citados = set()
for doc in ['README.md', 'INSTALACAO.md']:
    citados |= set(re.findall(r'`(supabase/[\w.-]+\.sql)`', ler(doc)))
for falta in sorted(existentes - citados):
    avisos.append(f'{falta} existe mas não é citado na documentação')

# ---------------------------------------------------------------- 9. config sem vazamento
cfg = ler('config.js')
if re.search(r"'eyJ[\w.-]{40,}'", cfg) or re.search(r"'sb_[\w-]{20,}'", cfg):
    problemas.append('config.js: parece conter uma chave real — não suba isso')
if 'impressora/config.json' not in ler('.gitignore'):
    problemas.append('.gitignore: não está bloqueando impressora/config.json')

# ---------------------------------------------------------------- resultado
print('=' * 62)
print('ERROS' if problemas else 'ERROS: nenhum')
for p in problemas:
    print('  ✗', p)
print('-' * 62)
print('AVISOS' if avisos else 'AVISOS: nenhum')
for a in avisos:
    print('  ·', a)
print('=' * 62)
