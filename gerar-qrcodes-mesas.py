#!/usr/bin/env python3
"""
Gera um PDF A4 com um cartão por mesa, cada um com o QR Code que abre o
cardápio já na comanda daquela mesa.

Uso:
    python3 gerar-qrcodes-mesas.py "https://seu-usuario.github.io/mega-pizza/" 6
"""
import sys
from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.lib.colors import HexColor, white, black
from reportlab.pdfgen import canvas
from reportlab.graphics.barcode import qr
from reportlab.graphics.shapes import Drawing
from reportlab.graphics import renderPDF

VERMELHO = HexColor('#C81D25')
CINZA = HexColor('#777777')
CINZA_CLARO = HexColor('#AAAAAA')

LARGURA, ALTURA = A4
COLUNAS, LINHAS = 2, 3
MARGEM = 12 * mm
CARD_L = (LARGURA - 2 * MARGEM) / COLUNAS
CARD_A = (ALTURA - 2 * MARGEM) / LINHAS


def endereco_da_mesa(base, n):
    base = base.split('#')[0]
    juncao = '&' if '?' in base else '?'
    return f"{base}{juncao}mesa={n}"


def desenhar_cartao(c, x, y, numero, url, marca):
    """Cada cartão tem cerca de 91 mm de altura; as medidas abaixo são
    contadas a partir do topo para nada invadir o cartão de baixo."""
    c.setStrokeColor(CINZA_CLARO)
    c.setDash(2, 3)
    c.setLineWidth(0.5)
    c.rect(x, y, CARD_L, CARD_A)
    c.setDash()

    meio = x + CARD_L / 2
    topo = y + CARD_A
    lado = 40 * mm

    c.setFillColor(VERMELHO)
    c.setFont('Times-Bold', 13)
    c.drawCentredString(meio, topo - 12 * mm, marca)

    c.setFillColor(CINZA)
    c.setFont('Helvetica-Bold', 8)
    c.drawCentredString(meio, topo - 18 * mm, 'M E S A')

    c.setFillColor(black)
    c.setFont('Times-Bold', 34)
    c.drawCentredString(meio, topo - 29 * mm, f'{numero:02d}')

    widget = qr.QrCodeWidget(url, barLevel='M')
    bx = widget.getBounds()
    d = Drawing(lado, lado,
                transform=[lado / (bx[2] - bx[0]), 0, 0, lado / (bx[3] - bx[1]), 0, 0])
    d.add(widget)
    renderPDF.draw(d, c, meio - lado / 2, topo - 32 * mm - lado)

    c.setFillColor(black)
    c.setFont('Helvetica-Bold', 9)
    c.drawCentredString(meio, topo - 78 * mm, 'Aponte a câmera do celular')
    c.setFillColor(CINZA)
    c.setFont('Helvetica', 8.5)
    c.drawCentredString(meio, topo - 83 * mm, 'e peça direto da mesa')

    c.setFillColor(CINZA_CLARO)
    c.setFont('Helvetica', 5.5)
    c.drawCentredString(meio, topo - 88 * mm, url)


def gerar(base, total, saida, marca='MEGA PIZZA'):
    c = canvas.Canvas(saida, pagesize=A4)
    c.setTitle('QR Codes das mesas')
    por_pagina = COLUNAS * LINHAS

    for i in range(total):
        if i and i % por_pagina == 0:
            c.showPage()
        pos = i % por_pagina
        col = pos % COLUNAS
        lin = pos // COLUNAS
        x = MARGEM + col * CARD_L
        y = ALTURA - MARGEM - (lin + 1) * CARD_A
        desenhar_cartao(c, x, y, i + 1, endereco_da_mesa(base, i + 1), marca)

    c.showPage()
    c.save()
    return saida


if __name__ == '__main__':
    base = sys.argv[1] if len(sys.argv) > 1 else 'https://SEU-SITE/'
    total = int(sys.argv[2]) if len(sys.argv) > 2 else 6
    destino = sys.argv[3] if len(sys.argv) > 3 else 'mesas.pdf'
    print('gerado:', gerar(base, total, destino))
