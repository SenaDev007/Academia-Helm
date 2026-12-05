# -*- coding: utf-8 -*-
"""
Audit statique du blocage lecture seule (batch 211, point 1) — v2.
Parsing ligne par ligne des contrôleurs NestJS :
  - préfixe @Controller('...')
  - décorateurs au-dessus de chaque méthode (@Public, @RequireTenant, @Post('...')…)
Vérifie la couverture TenantSuspensionGuard de TOUTES les routes d'écriture.
"""
import os, re, json
from collections import defaultdict

ROOT = '/home/z/my-project/academia-helm/apps/api-server/src'
OUT = '/home/z/my-project/scripts/tmp/audit_readonly_routes.json'

EXEMPT_SUBSTRINGS = [
    '/billing/renew', '/billing/reactivate', '/billing/renewal-otp',
    '/billing/renew-cash', '/billing/unblock-enrollment',
    '/billing/bilingual', '/billing/subscription-status', '/billing/cron',
    '/auth/',
]

route_dec_re = re.compile(r"@(Post|Put|Patch|Delete)\(\s*(['\"`])(.*?)\2", re.S)
controller_dec_re = re.compile(r"@Controller\(\s*(['\"`])(.*?)\1", re.S)
class_re = re.compile(r"export\s+class\s+(\w+)")

def parse_controller(path):
    src = open(path, encoding='utf-8').read()
    # retire les blocs de commentaires pour éviter les faux positifs
    src = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
    src = re.sub(r"^\s*//.*$", "", src, flags=re.M)
    lines = src.split('\n')

    controller_prefix = ''
    controller_public = False
    # préfixe du contrôleur : décorateur @Controller avant export class
    text = '\n'.join(lines)
    cm = controller_dec_re.search(text)
    if cm:
        controller_prefix = cm.group(2)
    # @Public au niveau du contrôleur ?
    cclass = class_re.search(text)
    if cclass:
        before_class = text[:cclass.start()]
        # dernier bloc décorateurs avant la classe
        controller_public = bool(re.search(r"@Public\(", before_class.split('@Controller')[0] if '@Controller' in before_class else before_class))

    routes = []
    pending = []          # décorateurs accumulés au-dessus de la méthode courante
    pending_route = None  # décorateur de route en attente (avec méthode+chemin)
    for line in lines:
        stripped = line.strip()
        if stripped.startswith('@'):
            m = route_dec_re.search(stripped)
            if m:
                pending_route = {'http': m.group(1).upper(), 'sub': m.group(3)}
            pending.append(stripped)
            continue
        if re.match(r"^\s*(async\s+)?\w+\s*\(", line) or re.match(r"^\s*(public|private|protected|static)\s", line):
            # signature de méthode → on consomme les décorateurs accumulés
            if pending_route:
                decs = '\n'.join(pending)
                is_public = controller_public or '@Public(' in decs
                require_tenant = '@RequireTenant(' in decs
                routes.append({
                    'http': pending_route['http'], 'sub': pending_route['sub'],
                    'public': is_public, 'requireTenant': require_tenant,
                })
            pending, pending_route = [], None
            continue
        if stripped == '' or stripped.startswith('*') or stripped.startswith('/*'):
            continue
        # autre chose (champ, fin de classe…) → reset partiel
        if not stripped.startswith('}') and '{' not in stripped:
            pending, pending_route = [], None
        elif stripped.startswith('}'):
            pending, pending_route = [], None
    return controller_prefix, controller_public, routes

results = []
for dirpath, _, files in os.walk(ROOT):
    for f in sorted(files):
        if not f.endswith('.controller.ts'):
            continue
        path = os.path.join(dirpath, f)
        try:
            prefix, cp, routes = parse_controller(path)
        except Exception as e:
            print(f'!! {path}: {e}')
            continue
        rel = os.path.relpath(path, ROOT)
        for r in routes:
            full = ('/' + prefix.strip('/') if prefix.strip('/') else '') + ('/' + r['sub'].strip('/') if r['sub'].strip('/') else '')
            exempt = any(s in full for s in EXEMPT_SUBSTRINGS)
            if r['public']:
                verdict = 'SKIP_PUBLIC'
            elif exempt:
                verdict = 'EXEMPT'
            else:
                verdict = 'COVERED_IF_TENANT_RESOLVED'
            results.append({
                'file': rel, 'http': r['http'], 'path': full,
                'public': r['public'], 'requireTenant': r['requireTenant'],
                'exempt': exempt, 'verdict': verdict,
            })

total = len(results)
public_writes = [r for r in results if r['public']]
exempt_writes = [r for r in results if not r['public'] and r['exempt']]
covered = [r for r in results if not r['public'] and not r['exempt']]

print(f"TOTAL routes d'écriture : {total}")
print(f"  @Public (garde saute)        : {len(public_writes)}")
print(f"  Exemptées (règlement/auth)   : {len(exempt_writes)}")
print(f"  Couvertes (si tenant résolu) : {len(covered)}")

print('\n=== ÉCRITURES @Public — potentiellement non bloquées ===')
byp = defaultdict(list)
for r in public_writes:
    byp[r['file']].append(f"{r['http']} {r['path']}")
for f in sorted(byp):
    print(f'-- {f} ({len(byp[f])})')
    for p in sorted(byp[f]):
        print(f'     {p}')

print('\n=== Exemptées (par design) ===')
for r in exempt_writes:
    print(f"  {r['http']:7s} {r['path']}  ({r['file']})")

os.makedirs(os.path.dirname(OUT), exist_ok=True)
json.dump(results, open(OUT, 'w', encoding='utf-8'), indent=1, ensure_ascii=False)
print(f'\nDétail ({total} routes) → {OUT}')
