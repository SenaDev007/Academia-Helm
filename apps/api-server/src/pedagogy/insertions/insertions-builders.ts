/**
 * ============================================================================
 * INSERTIONS-BUILDERS — Générateurs HTML des insertions enrichies (miroir web)
 * ============================================================================
 * ⭐ 2026-12-18 — parité RIGOUREUSE web↔mobile des insertions enrichies :
 *    ces générateurs sont le portage EXACT des builders du RichTextEditor web
 *    (ShapesDialog, CalligraphyDialog, MathPanel, TableDialog) — le HTML
 *    produit est identique caractère près (styles inline) → rendu écran web,
 *    rendu mobile (flutter_svg / table Flutter) et export PDF identiques.
 * ============================================================================
 */

/* ── Formes Word (ShapesDialog) ─────────────────────────────────────────── */

function starPoints(cx: number, cy: number, n: number, outer: number, inner: number, rot = -90): string {
  const pts: string[] = [];
  for (let i = 0; i < n * 2; i++) {
    const r = i % 2 === 0 ? outer : inner;
    const a = ((rot + (180 / n) * i) * Math.PI) / 180;
    pts.push(`${(cx + r * Math.cos(a)).toFixed(1)},${(cy + r * Math.sin(a)).toFixed(1)}`);
  }
  return pts.join(' ');
}

function polyPoints(cx: number, cy: number, n: number, r: number, rot = -90): string {
  const pts: string[] = [];
  for (let i = 0; i < n; i++) {
    const a = ((rot + (360 / n) * i) * Math.PI) / 180;
    pts.push(`${(cx + r * Math.cos(a)).toFixed(1)},${(cy + r * Math.sin(a)).toFixed(1)}`);
  }
  return pts.join(' ');
}

type ShapeDef = { id: string; label: string; vb: [number, number]; body: string };

const SHAPES: ShapeDef[] = [
  { id: 'rect', label: 'Rectangle', vb: [120, 80], body: '<rect x="5" y="5" width="110" height="70" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'rect-arrondi', label: 'Rectangle arrondi', vb: [120, 80], body: '<rect x="5" y="5" width="110" height="70" rx="16" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}"/>' },
  { id: 'ellipse', label: 'Ellipse', vb: [120, 80], body: '<ellipse cx="60" cy="40" rx="55" ry="35" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}"/>' },
  { id: 'cercle', label: 'Cercle', vb: [90, 90], body: '<circle cx="45" cy="45" r="40" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}"/>' },
  { id: 'triangle', label: 'Triangle', vb: [120, 90], body: '<polygon points="60,7 113,83 7,83" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'triangle-rectangle', label: 'Triangle rectangle', vb: [120, 90], body: '<polygon points="9,81 9,9 111,81" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'losange', label: 'Losange', vb: [120, 90], body: '<polygon points="60,5 115,45 60,85 5,45" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'parallelogramme', label: 'Parallélogramme', vb: [120, 80], body: '<polygon points="32,7 115,7 88,73 5,73" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'trapeze', label: 'Trapèze', vb: [120, 80], body: '<polygon points="36,7 84,7 114,73 6,73" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'pentagone', label: 'Pentagone', vb: [90, 90], body: '<polygon points="' + polyPoints(45, 47, 5, 40) + '" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'hexagone', label: 'Hexagone', vb: [90, 90], body: '<polygon points="' + polyPoints(45, 45, 6, 41) + '" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'octogone', label: 'Octogone', vb: [90, 90], body: '<polygon points="' + polyPoints(45, 45, 8, 41, -112.5) + '" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'croix', label: 'Croix', vb: [120, 90], body: '<polygon points="46,5 74,5 74,31 115,31 115,59 74,59 74,85 46,85 46,59 5,59 5,31 46,31" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'fleche-droite', label: 'Flèche droite', vb: [120, 90], body: '<polygon points="5,28 70,28 70,6 115,45 70,84 70,62 5,62" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'fleche-gauche', label: 'Flèche gauche', vb: [120, 90], body: '<polygon points="115,28 50,28 50,6 5,45 50,84 50,62 115,62" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'fleche-haut', label: 'Flèche haut', vb: [90, 120], body: '<polygon points="28,115 28,50 6,50 45,5 84,50 62,50 62,115" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'fleche-bas', label: 'Flèche bas', vb: [90, 120], body: '<polygon points="28,5 28,70 6,70 45,115 84,70 62,70 62,5" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'fleche-double', label: 'Double flèche', vb: [130, 90], body: '<polygon points="6,45 42,8 42,28 88,28 88,8 124,45 88,82 88,62 42,62 42,82" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'chevron', label: 'Chevron', vb: [90, 90], body: '<polygon points="20,6 74,45 20,84 46,45" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'etoile5', label: 'Étoile 5 branches', vb: [100, 100], body: '<polygon points="' + starPoints(50, 52, 5, 46, 18) + '" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'etoile6', label: 'Étoile 6 branches', vb: [100, 100], body: '<polygon points="' + starPoints(50, 50, 6, 46, 21) + '" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'eclat12', label: 'Éclat (12 branches)', vb: [100, 100], body: '<polygon points="' + starPoints(50, 50, 12, 47, 32) + '" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'sceau8', label: 'Sceau (8 branches)', vb: [100, 100], body: '<polygon points="' + starPoints(50, 50, 8, 47, 27) + '" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'legende-rect', label: 'Légende rectangle', vb: [120, 95], body: '<path d="M6,6 h108 v58 h-62 l-16,22 -2,-22 h-28 z" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'legende-ellipse', label: 'Légende ellipse', vb: [120, 95], body: '<path d="M60,5 c31,0 56,15 56,33 0,18 -25,33 -56,33 -7,0 -14,-1 -20,-3 l-14,20 -2,-19 c-12,-6 -20,-17 -20,-31 0,-18 25,-33 56,-33 z" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'legende-nuee', label: 'Bulle de pensée', vb: [120, 95], body: '<path d="M32,70 c-12,2 -22,-6 -22,-16 0,-9 7,-17 16,-18 -1,-3 -1,-5 -1,-8 0,-14 14,-25 33,-25 16,0 30,9 33,21 3,-1 6,-1 8,-1 13,0 23,9 23,20 0,10 -8,19 -19,21 1,2 1,3 1,5 0,9 -10,16 -22,16 -5,0 -9,-1 -13,-3 -5,3 -11,4 -17,4 -7,0 -14,-2 -20,-5 z M38,80 a5,5 0 1,0 0.1,0 z M26,91 a4,4 0 1,0 0.1,0 z" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'bandeau', label: 'Bandeau', vb: [130, 80], body: '<polygon points="0,16 22,16 22,5 128,5 128,75 22,75 22,64 0,64 11,40" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'coeur', label: 'Cœur', vb: [120, 90], body: '<path d="M60,82 C24,56 8,34 21,18 32,6 50,11 60,26 70,11 88,6 99,18 112,34 96,56 60,82 z" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'eclair', label: 'Éclair', vb: [100, 100], body: '<polygon points="62,4 18,54 45,54 36,96 84,40 54,40 70,4" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'soleil', label: 'Soleil', vb: [100, 100], body: '<g stroke="${STROKE}" stroke-width="${SW}" stroke-linecap="round"><line x1="50" y1="4" x2="50" y2="16"/><line x1="50" y1="84" x2="50" y2="96"/><line x1="4" y1="50" x2="16" y2="50"/><line x1="84" y1="50" x2="96" y2="50"/><line x1="17" y1="17" x2="26" y2="26"/><line x1="74" y1="74" x2="83" y2="83"/><line x1="83" y1="17" x2="74" y2="26"/><line x1="26" y1="74" x2="17" y2="83"/></g><circle cx="50" cy="50" r="24" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}"/>' },
  { id: 'lune', label: 'Lune', vb: [100, 100], body: '<path d="M62,6 a42,44 0 1,0 0,88 36,38 0 1,1 0,-88 z" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'nuage', label: 'Nuage', vb: [120, 90], body: '<path d="M30,72 a18,18 0 0,1 -3,-36 a23,23 0 0,1 42,-8 a19,19 0 0,1 25,27 a15,15 0 0,1 -9,17 z" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'sourire', label: 'Sourire', vb: [100, 100], body: '<circle cx="50" cy="50" r="44" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}"/><circle cx="35" cy="41" r="5" fill="${STROKE}" stroke="none"/><circle cx="65" cy="41" r="5" fill="${STROKE}" stroke="none"/><path d="M32,60 a22,20 0 0,0 36,0" fill="none" stroke="${STROKE}" stroke-width="${SW}" stroke-linecap="round"/>' },
  { id: 'ecusson', label: 'Écusson', vb: [100, 110], body: '<path d="M50,4 94,17 v36 c0,26 -20,39 -44,49 C26,92 6,79 6,53 V17 z" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'cube', label: 'Cube', vb: [110, 100], body: '<polygon points="8,32 55,8 102,32 102,76 55,98 8,76" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/><path d="M8,32 55,56 102,32 M55,56 v42" fill="none" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/>' },
  { id: 'cylindre', label: 'Cylindre', vb: [100, 110], body: '<path d="M10,20 a40,13 0 1,0 80,0 v70 a40,13 0 1,1 -80,0 z" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}" stroke-linejoin="round"/><ellipse cx="50" cy="20" rx="40" ry="13" fill="${FILL}" stroke="${STROKE}" stroke-width="${SW}"/>' },
];

const esc = (s: string) =>
  String(s ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

function shapeSvg(def: ShapeDef, fill: string, stroke: string, sw: number): string {
  const FILL = fill === 'none' ? 'none' : fill;
  const STROKE = stroke === 'none' ? (fill === 'none' ? '#64748b' : fill) : stroke;
  const SW = stroke === 'none' ? 0 : sw;
  const body = def.body
    .replace(/\$\{FILL\}/g, FILL)
    .replace(/\$\{STROKE\}/g, STROKE)
    .replace(/\$\{SW\}/g, String(SW));
  return (
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${def.vb[0]} ${def.vb[1]}" ` +
    `style="width:100%;height:auto;display:block;" preserveAspectRatio="xMidYMid meet">${body}</svg>`
  );
}

export function buildShapeHtml(opts: {
  shapeId: string; fill?: string; stroke?: string; borderWidth?: number; size?: number;
}): string | null {
  const def = SHAPES.find((s) => s.id === opts.shapeId) || SHAPES[0];
  const fill = opts.fill || '#2563eb';
  const stroke = opts.stroke || '#1e3a8a';
  const sw = opts.borderWidth ?? 2;
  const size = Math.max(40, Math.min(640, opts.size ?? 160));
  const svg = shapeSvg(def, fill, stroke, sw);
  return (
    `<span class="ah-fig" data-shape="${def.id}" title="${esc(def.label)}" ` +
    `style="display:inline-block;max-width:100%;width:${size}px;">${svg}</span>&nbsp;`
  );
}

/* ── Calligraphie (CalligraphyDialog) ───────────────────────────────────── */

type LineStyle = 'simples' | 'cahier' | 'seyes';
type WritingStyle = 'aucun' | 'script' | 'cursive' | 'cursiveTrad';
type ModelPlacement = 'chaque' | 'premiere' | 'continu';
type ModelRender = 'copier' | 'tracer';
type Interligne = 'petit' | 'moyen' | 'grand';
type StyleKey = 'script' | 'cursive' | 'cursiveTrad';

const PAGE_W = 720;
const LINE_I: Record<Interligne, number> = { petit: 8, moyen: 10, grand: 13 };
const PAD_TOP = 8;
const PAD_BOTTOM = 6;

const FONT_CSS: Record<StyleKey, string> = {
  script: "'Comic Neue','Comic Sans MS','Trebuchet MS',sans-serif",
  cursive: "'Playwrite FR Moderne','Segoe Script','Brush Script MT',cursive",
  cursiveTrad: "'Playwrite FR Trad','Segoe Script','Lucida Handwriting',cursive",
};

const FONT_SCALE: Record<StyleKey, number> = {
  script: 2 / 0.493,
  cursive: 4 / 1.115,
  cursiveTrad: 4.4 / 1.423,
};

const LETTER_SPACING: Record<StyleKey, number> = { script: 0.18, cursive: 0, cursiveTrad: 0 };

const W_SCRIPT_RAW =
  "!:0.24,':0.2,(:0.35,):0.35,,:0.16,-:0.4,.:0.15,0:0.61,1:0.4,2:0.52,3:0.51,4:0.48,5:0.54,6:0.54,7:0.47,8:0.52,9:0.53,::0.18,;:0.2,?:0.5,A:0.58,B:0.62,C:0.61,D:0.63,E:0.6,F:0.58,G:0.72,H:0.72,I:0.39,J:0.46,K:0.56,L:0.5,M:0.84,N:0.66,O:0.64,P:0.56,Q:0.71,R:0.6,S:0.55,T:0.52,U:0.69,V:0.54,W:0.87,X:0.69,Y:0.59,Z:0.58,a:0.52,b:0.54,c:0.48,d:0.53,e:0.5,f:0.28,g:0.53,h:0.54,i:0.23,j:0.24,k:0.48,l:0.22,m:0.83,n:0.55,o:0.53,p:0.53,q:0.52,r:0.4,s:0.42,t:0.29,u:0.51,v:0.42,w:0.6,x:0.47,y:0.45,z:0.43,À:0.58,Â:0.58,Ä:0.58,Ç:0.61,È:0.6,É:0.6,Ê:0.6,Ë:0.6,Î:0.39,Ï:0.39,Ô:0.64,Ö:0.64,Ù:0.69,Û:0.69,Ü:0.69,à:0.52,â:0.52,ä:0.52,æ:0.82,ç:0.48,è:0.5,é:0.5,ê:0.5,ë:0.5,î:0.23,ï:0.23,ô:0.53,ö:0.53,ù:0.51,û:0.51,ü:0.51,œ:0.86,’:0.18";
const W_CURSIVE_RAW =
  "!:0.43,':0.17,(:0.36,):0.36,,:0.31,-:0.58,.:0.31,0:0.91,1:0.54,2:0.79,3:0.83,4:0.84,5:0.83,6:0.89,7:0.67,8:0.83,9:0.89,::0.31,;:0.31,?:0.62,A:0.9,B:0.87,C:0.93,D:1.04,E:0.79,F:0.75,G:1.05,H:1.06,I:0.41,J:0.78,K:0.82,L:0.75,M:1.26,N:1.06,O:1.11,P:0.84,Q:1.11,R:0.83,S:0.82,T:0.83,U:1.03,V:0.87,W:1.42,X:0.82,Y:0.75,Z:0.73,a:0.62,b:0.61,c:0.52,d:0.64,e:0.53,f:0.37,g:0.61,h:0.65,i:0.3,j:0.28,k:0.55,l:0.3,m:0.96,n:0.65,o:0.59,p:0.6,q:0.61,r:0.45,s:0.53,t:0.39,u:0.65,v:0.51,w:0.8,x:0.53,y:0.63,z:0.49,À:0.9,Â:0.9,Ä:0.9,Ç:0.93,È:0.79,É:0.79,Ê:0.79,Ë:0.79,Î:0.41,Ï:0.41,Ô:1.11,Ö:1.11,Ù:1.03,Û:1.03,Ü:1.03,à:0.62,â:0.62,ä:0.62,æ:0.89,ç:0.52,è:0.53,é:0.53,ê:0.53,ë:0.53,î:0.31,ï:0.31,ô:0.59,ö:0.59,ù:0.65,û:0.65,ü:0.65,œ:0.91,’:0.22";
const W_TRAD_RAW =
  "!:0.54,':0.17,(:0.46,):0.46,,:0.31,-:0.58,.:0.31,0:1.12,1:0.66,2:0.97,3:1.06,4:1.08,5:1.06,6:1.14,7:0.86,8:1.06,9:1.14,::0.31,;:0.31,?:0.8,A:1.52,B:1.31,C:1.14,D:1.49,E:1.02,F:1.09,G:1.41,H:1.52,I:0.79,J:0.86,K:1.52,L:1.18,M:2.12,N:1.65,O:1.36,P:1.22,Q:1.4,R:1.37,S:1.26,T:1.35,U:1.41,V:1.34,W:1.88,X:1.48,Y:1.36,Z:1.28,a:0.62,b:0.61,c:0.52,d:0.63,e:0.44,f:0.44,g:0.62,h:0.68,i:0.3,j:0.32,k:0.56,l:0.39,m:0.99,n:0.67,o:0.59,p:0.64,q:0.65,r:0.57,s:0.55,t:0.39,u:0.65,v:0.6,w:0.89,x:0.64,y:0.64,z:0.47,À:1.1,Â:1.1,Ä:1.1,Ç:1.14,È:0.97,É:0.97,Ê:0.97,Ë:0.97,Î:0.5,Ï:0.5,Ô:1.36,Ö:1.36,Ù:1.27,Û:1.27,Ü:1.27,à:0.62,â:0.62,ä:0.62,æ:0.78,ç:0.51,è:0.53,é:0.53,ê:0.53,ë:0.53,î:0.3,ï:0.3,ô:0.59,ö:0.59,ù:0.65,û:0.65,ü:0.65,œ:0.84,’:0.22";

function parseWidths(raw: string): Record<string, number> {
  const chars: Record<string, number> = {};
  for (const pair of raw.split(',')) {
    const m = /^(.):(\d+(?:\.\d+)?)$/.exec(pair);
    if (m) chars[m[1]] = parseFloat(m[2]);
  }
  return chars;
}

const WIDTHS: Record<StyleKey, { space: number; chars: Record<string, number> }> = {
  script: { space: 0.334, chars: parseWidths(W_SCRIPT_RAW) },
  cursive: { space: 0.3, chars: parseWidths(W_CURSIVE_RAW) },
  cursiveTrad: { space: 0.3, chars: parseWidths(W_TRAD_RAW) },
};

function measureText(text: string, styleKey: StyleKey, fontSize: number, letterSpacing: number): number {
  const tbl = WIDTHS[styleKey];
  let w = 0;
  for (const ch of text) {
    w += (ch === ' ' ? tbl.space : (tbl.chars[ch] ?? 0.55)) * fontSize;
    w += letterSpacing;
  }
  return w;
}

function wrapWords(words: string[], styleKey: StyleKey, fontSize: number, ls: number, maxW: number): string[] {
  const out: string[] = [];
  let cur = '';
  for (const w of words) {
    const test = cur ? `${cur} ${w}` : w;
    if (measureText(test, styleKey, fontSize, ls) <= maxW) { cur = test; continue; }
    if (cur) { out.push(cur); cur = ''; }
    if (measureText(w, styleKey, fontSize, ls) > maxW) {
      let piece = '';
      for (const ch of w) {
        if (piece && measureText(piece + ch, styleKey, fontSize, ls) > maxW) { out.push(piece); piece = ch; }
        else piece += ch;
      }
      cur = piece;
    } else cur = w;
  }
  if (cur) out.push(cur);
  return out;
}

const escapeXml = (s: string) =>
  s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

export function buildCalligraphyHtml(o: {
  lineStyle?: LineStyle; linesCount?: number; interligne?: Interligne;
  writingStyle?: WritingStyle; modelText?: string;
  placement?: ModelPlacement; renderMode?: ModelRender;
}): string {
  const lineStyle = o.lineStyle || 'seyes';
  const linesCount = o.linesCount ?? 4;
  const interligne = o.interligne || 'moyen';
  const writingStyle = o.writingStyle || 'aucun';
  const modelText = o.modelText || '';
  const placement = o.placement || 'chaque';
  const renderMode = o.renderMode || 'copier';

  const i = LINE_I[interligne];
  const unit = 4 * i;
  const seyes = lineStyle === 'seyes';
  const padLeft = seyes ? 66 : 10;
  const padRight = 12;
  const availW = PAGE_W - padLeft - padRight;
  const lines = Math.max(1, Math.min(30, linesCount));
  const H = PAD_TOP + lines * unit + PAD_BOTTOM;

  const hasModel = writingStyle !== 'aucun' && modelText.trim().length > 0;
  const styleKey: StyleKey =
    writingStyle === 'script' ? 'script' : writingStyle === 'cursiveTrad' ? 'cursiveTrad' : 'cursive';
  const fontSize = FONT_SCALE[styleKey] * i;
  const ls = LETTER_SPACING[styleKey] * fontSize;

  let perLine: string[] = [];
  const words = hasModel ? modelText.trim().split(/\s+/).filter(Boolean) : [];
  if (hasModel && words.length > 0) {
    const wrapped = wrapWords(words, styleKey, fontSize, ls, availW);
    if (placement === 'chaque' && wrapped.length === 1) {
      perLine = Array.from({ length: lines }, () => wrapped[0]);
    } else if (placement === 'continu') {
      const per = Math.max(1, Math.ceil(words.length / lines));
      const even = Array.from({ length: lines }, (_, n) =>
        words.slice(n * per, (n + 1) * per).join(' '));
      if (even.every((l) => !l || measureText(l, styleKey, fontSize, ls) <= availW)) {
        perLine = even;
      } else {
        perLine = Array.from({ length: lines }, (_, n) => wrapped[n] || '');
      }
    } else {
      perLine = Array.from({ length: lines }, (_, n) => wrapped[n] || '');
    }
  }

  const parts: string[] = [];
  parts.push(`<rect x="0" y="0" width="${PAGE_W}" height="${H}" fill="#ffffff"/>`);

  if (seyes) {
    for (let x = 24; x < PAGE_W; x += 24) {
      parts.push(`<line x1="${x}" y1="0" x2="${x}" y2="${H}" stroke="#d7e2f0" stroke-width="1"/>`);
    }
    parts.push(`<line x1="56" y1="0" x2="56" y2="${H}" stroke="#e2a9a9" stroke-width="1.6"/>`);
  }

  const modelAttrs =
    renderMode === 'copier'
      ? `fill="#b7c3d4"`
      : `fill="none" stroke="#8fa3bd" stroke-width="1"`;

  for (let n = 0; n < lines; n++) {
    const y0 = PAD_TOP + n * unit;
    const base = y0 + 3 * i;
    if (lineStyle !== 'simples') {
      for (let k = 1; k <= 3; k++) {
        const y = base - k * i;
        parts.push(`<line x1="0" y1="${y}" x2="${PAGE_W}" y2="${y}" stroke="#c3cede" stroke-width="1" stroke-dasharray="5 4"/>`);
      }
    }
    parts.push(`<line x1="0" y1="${base}" x2="${PAGE_W}" y2="${base}" stroke="#64748b" stroke-width="1.6"/>`);
    const text = perLine[n];
    if (text) {
      parts.push(
        `<text x="${padLeft}" y="${base}" ${modelAttrs} font-family="${FONT_CSS[styleKey]}" font-size="${fontSize.toFixed(1)}"${ls ? ` letter-spacing="${ls.toFixed(1)}"` : ''}>${escapeXml(text)}</text>`,
      );
    }
  }

  return (
    `<div class="calli-lines" contenteditable="false" style="margin:10px 0;">` +
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${PAGE_W} ${H}" width="100%" role="img" ` +
    `style="height:auto;display:block;background:#ffffff;border:1px solid #e2e8f0;border-radius:6px;">` +
    parts.join('') +
    `</svg></div>`
  );
}

/* ── Maths (MathPanel) : fraction empilée + opération posée ─────────────── */

const escHtml = (s: string) =>
  s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

export function buildFraction(num: string, den: string): string {
  const n = escHtml(num || '1');
  const d = escHtml(den || '1');
  return `<span class="ah-frac" contenteditable="false" style="display:inline-flex;flex-direction:column;align-items:center;vertical-align:middle;line-height:1.1;margin:0 3px;font-family:'Cambria Math','Times New Roman',serif;font-size:0.95em;">
<span style="padding:0 4px;border-bottom:2px solid #0f172a;">${n}</span>
<span style="padding:0 4px;">${d}</span>
</span>`;
}

export type OpKind = 'addition' | 'soustraction' | 'multiplication' | 'division';

export function buildPosedOperation(
  kind: OpKind,
  aStr: string,
  bStr: string,
  opts: { withResult?: boolean; retenues?: boolean },
): string {
  const withResult = opts.withResult ?? true;
  const retenues = opts.retenues ?? false;
  const a = (aStr || '0').replace(/\D/g, '');
  const b = (bStr || '0').replace(/\D/g, '');
  const A = parseInt(a || '0', 10);
  const B = parseInt(b || '0', 10);

  if (kind === 'division') {
    const q = B === 0 ? 0 : Math.floor(A / B);
    const r = A - q * B;
    const res = withResult ? String(q) : '?';
    const rest = withResult ? String(r) : '?';
    return `<span class="ah-op" style="display:inline-block;font-family:'Courier New',monospace;font-size:15px;line-height:1.5;color:#0f172a;border:1px solid #cbd5e1;border-radius:6px;padding:8px 12px;background:#fff;">
<table style="border-collapse:collapse;text-align:right;"><tbody>
<tr><td style="padding:0 10px 0 18px;border-bottom:2px solid #0f172a;font-weight:bold;">${escHtml(a)}</td><td style="padding:0 12px;border-left:2px solid #0f172a;border-bottom:2px solid #0f172a;font-weight:bold;">${escHtml(b)}</td></tr>
<tr><td style="padding:6px 10px 0 18px;">${escHtml(rest)}</td><td style="padding:6px 12px;border-left:2px solid #0f172a;font-weight:bold;color:#1d4ed8;">${escHtml(res)}</td></tr>
</tbody></table>
<div style="font-size:9px;color:#64748b;margin-top:2px;">reste | quotient</div>
</span>&nbsp;`;
  }

  const sign = kind === 'addition' ? '+' : kind === 'soustraction' ? '−' : '×';
  const result = kind === 'addition' ? A + B : kind === 'soustraction' ? A - B : A * B;
  const width = Math.max(a.length, b.length + 1, String(Math.abs(result)).length) + 1;

  const row = (numStr: string, padSign = '') => {
    const pad = ' '.repeat(Math.max(0, width - numStr.length - (padSign ? 1 : 0)));
    return `<tr><td style="padding:1px 10px;text-align:right;white-space:pre;font-family:'Courier New',monospace;">${padSign}${pad}${escHtml(numStr)}</td></tr>`;
  };

  let carryRow = '';
  if (retenues && kind !== 'multiplication') {
    let carry = '';
    if (kind === 'addition') {
      let c = 0;
      for (let i = 0; i < Math.max(a.length, b.length); i++) {
        const da = parseInt(a[a.length - 1 - i] || '0', 10);
        const db = parseInt(b[b.length - 1 - i] || '0', 10);
        const s = da + db + c;
        c = s >= 10 ? 1 : 0;
        carry = (c ? '1' : ' ') + carry;
      }
    } else {
      let borrow = 0;
      for (let i = 0; i < a.length; i++) {
        const da = parseInt(a[a.length - 1 - i] || '0', 10);
        const db = i < b.length ? parseInt(b[b.length - 1 - i] || '0', 10) : 0;
        if (da - borrow < db) { carry = '1' + carry; borrow = 1; } else { carry = ' ' + carry; borrow = 0; }
      }
    }
    carry = carry.replace(/\s+$/, '');
    if (carry.trim()) {
      const pad = ' '.repeat(Math.max(0, width - carry.length));
      carryRow = `<tr><td style="padding:0 10px;text-align:right;white-space:pre;font-family:'Courier New',monospace;font-size:11px;color:#dc2626;">${pad}${escHtml(carry.trim())}</td></tr>`;
    }
  }

  const resRow = withResult
    ? row(String(result))
    : `<tr><td style="padding:1px 10px;text-align:right;white-space:pre;font-family:'Courier New',monospace;color:#94a3b8;">${'·'.repeat(width - 1)}</td></tr>`;

  return `<span class="ah-op" style="display:inline-block;border:1px solid #cbd5e1;border-radius:6px;padding:6px 4px;background:#fff;vertical-align:middle;">
<table style="border-collapse:collapse;"><tbody>
${carryRow}
${row(a)}
${row(b, sign)}
<tr><td colspan="1" style="border-top:2px solid #0f172a;"></td></tr>
${resRow}
</tbody></table>
</span>&nbsp;`;
}

/* ── Tableaux (TableDialog) : simple / proportionnalité / Pythagore ─────── */

const TD = 'border:1px solid #cbd5e1;padding:4px 8px;text-align:center;min-width:34px;';
const TD_HEAD = 'border:1px solid #93c5fd;background:#eff6ff;padding:4px 8px;text-align:center;font-weight:700;color:#1e40af;';
const TD_FIRSTCOL = 'border:1px solid #cbd5e1;background:#f8fafc;padding:4px 8px;text-align:center;font-weight:600;color:#334155;';
const TABLE_STYLE =
  'border-collapse:collapse;margin:8px auto;font-family:Arial,Helvetica,sans-serif;font-size:12.5px;max-width:100%;';

export function buildSimpleTableHtml(opts: {
  rows?: number; cols?: number; headerRow?: boolean; headerCol?: boolean; cells?: string[][];
}): string {
  const rows = Math.max(1, Math.min(30, opts.rows ?? 3));
  const cols = Math.max(1, Math.min(12, opts.cols ?? 3));
  const headerRow = opts.headerRow ?? true;
  const headerCol = opts.headerCol ?? false;
  const cells = opts.cells || [];
  const trs: string[] = [];
  for (let i = 0; i < rows; i++) {
    const tds: string[] = [];
    for (let j = 0; j < cols; j++) {
      const isHead = (headerRow && i === 0) || (headerCol && j === 0);
      const style = (headerRow && i === 0) ? TD_HEAD : (headerCol && j === 0) ? TD_FIRSTCOL : TD;
      tds.push(`<t${isHead ? 'h' : 'd'} style="${style}">${esc(cells[i]?.[j] || '')}</t${isHead ? 'h' : 'd'}>`);
    }
    trs.push(`<tr>${tds.join('')}</tr>`);
  }
  const colgroup = `<colgroup>${Array.from({ length: cols }, () => `<col style="width:${(100 / cols).toFixed(2)}%">`).join('')}</colgroup>`;
  return `<table class="ah-table" data-table="1" style="${TABLE_STYLE}table-layout:fixed;width:100%;">${colgroup}${trs.join('')}</table><p>&nbsp;</p>`;
}

export function buildPropTableHtml(opts: {
  labelA?: string; labelB?: string; values?: string[]; coef?: number; autoFill?: boolean;
}): string {
  const labelA = opts.labelA || 'Masse de farine (kg)';
  const labelB = opts.labelB || 'Prix (Francs CFA)';
  const propA = (opts.values && opts.values.length ? opts.values : ['2', '3', '5', '7']).slice(0, 12);
  const coef = opts.coef ?? 3;
  const autoFill = opts.autoFill ?? true;
  const n = propA.length;
  const propB = propA.map((v) =>
    autoFill ? String(Math.round((Number(v) || 0) * coef * 100) / 100).replace('.', ',') : '');
  const rowA = `<tr><td style="${TD_FIRSTCOL}text-align:left;">${esc(labelA)}</td>` +
    propA.map((v) => `<td style="${TD}">${esc(v)}</td>`).join('') + `</tr>`;
  const coefRow = `<tr><td style="border:none;padding:0 2px;text-align:right;color:#dc2626;font-weight:700;font-size:11px;">× ${coef}</td>` +
    Array.from({ length: n }, () => `<td style="border:none;padding:0;text-align:center;color:#dc2626;font-weight:700;font-size:11px;">↓</td>`).join('') + `</tr>`;
  const rowB = `<tr><td style="${TD_FIRSTCOL}text-align:left;">${esc(labelB)}</td>` +
    propB.map((v) => `<td style="${TD}">${esc(v)}</td>`).join('') + `</tr>`;
  return `<table class="ah-table" data-table="prop" style="${TABLE_STYLE}">${rowA}${coefRow}${rowB}</table><p>&nbsp;</p>`;
}

export function buildPythagoreHtml(opts: { size?: number; filled?: boolean }): string {
  const n = Math.max(3, Math.min(12, opts.size ?? 10));
  const filled = opts.filled ?? true;
  const head = `<tr><td style="${TD_HEAD}">×</td>` +
    Array.from({ length: n }, (_, j) => `<td style="${TD_HEAD}">${j + 1}</td>`).join('') + `</tr>`;
  const body: string[] = [];
  for (let i = 1; i <= n; i++) {
    body.push(
      `<tr><td style="${TD_HEAD}">${i}</td>` +
      Array.from({ length: n }, (_, j) => `<td style="${TD}">${filled ? i * (j + 1) : ''}</td>`).join('') +
      `</tr>`,
    );
  }
  return `<table class="ah-table" data-table="pythagore" style="${TABLE_STYLE}${n > 8 ? 'font-size:11px;' : ''}${n > 8 ? 'min-width:480px;' : ''}">${head}${body.join('')}</table><p>&nbsp;</p>`;
}
