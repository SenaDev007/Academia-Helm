#!/usr/bin/env python3
"""Vérifie quelle case du bloc conseil est cochée (pixel sombre) dans le PDF."""
import subprocess, re, sys
from PIL import Image

PDF = '/home/z/Downloads/bulletin_AHOSSI_Daniel_Destin_Cripus_INT1_Trimestre_1.pdf'
DPI = 150

# 1. Bounding boxes des mots (HTML)
bbox = subprocess.run(['pdftotext', '-bbox', PDF, '-'], capture_output=True, text=True).stdout
# page width/height (points)
m = re.search(r'<page width="([\d.]+)" height="([\d.]+)"', bbox)
pw, ph = float(m.group(1)), float(m.group(2))

# 2. Rendu PNG
subprocess.run(['pdftoppm', '-r', str(DPI), '-png', '-singlefile', PDF, '/tmp/bulletin_check'], check=True)
img = Image.open('/tmp/bulletin_check.png').convert('L')
scale = DPI / 72.0

words = re.findall(r'<word xMin="([\d.]+)" yMin="([\d.]+)" xMax="([\d.]+)" yMax="([\d.]+)">([^<]+)</word>', bbox)

def find_label_rows(label_words):
    """Retourne [(ymin,ymax,xmin premier mot)] pour la séquence de mots."""
    out = []
    for i in range(len(words) - len(label_words) + 1):
        if all(words[i + j][4] == label_words[j] for j in range(len(label_words))):
            xs = [float(words[i + j][0]) for j in range(len(label_words))]
            out.append((min(xs), float(words[i][1]), float(words[i][3])))
    return out

mentions = {
    'Félicitations du jury': find_label_rows(['Félicitations', 'du', 'jury']),
    'Encouragements': find_label_rows(['Encouragements']),
    "Tableau d'honneur": find_label_rows(['Tableau', "d'honneur"]),
    'Avertissement': find_label_rows(['Avertissement']),
}

print(f"Page {pw:.0f}x{ph:.0f}pt — image {img.size[0]}x{img.size[1]}px")
for label, rows in mentions.items():
    for (xmin, ymin, ymax) in rows:
        # La case à cocher est juste à gauche du label (9px CSS ≈ 9*150/96 ≈ 14px à 150dpi)
        # On sonde une bande à gauche du début du texte, hauteur = ligne du texte.
        # Le bloc conseil est dans la moitié basse → filtrer ymin > ph/2 pour éviter
        # les autres occurrences (ex. « Encouragements » dans une appréciation).
        if ymin < ph * 0.55:
            continue
        x0 = int((xmin - 22) * scale); x1 = int((xmin - 2) * scale)
        y0 = int(ymin * scale); y1 = int(ymax * scale)
        if x0 < 0 or y0 < 0 or x1 >= img.size[0] or y1 >= img.size[1]:
            continue
        crop = img.crop((x0, y0, x1, y1))
        px = list(crop.getdata())
        dark = sum(1 for p in px if p < 120)
        ratio = dark / max(1, len(px))
        status = 'COCHÉ ✔' if ratio > 0.35 else ('ligne?' if ratio > 0.08 else 'vide')
        print(f"{label:25s} x={xmin:6.1f} y={ymin:6.1f} dark={ratio:.2f} → {status}")
