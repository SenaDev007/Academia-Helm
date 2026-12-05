#!/usr/bin/env python3
"""Heuristique : détecte les décorateurs @Xxx utilisés mais ni importés ni
définis localement dans le même fichier (cause du crash prod 1.0.79 :
« IsEmail is not defined » — swc typeCheck:false ne détecte pas ce cas)."""
import re, sys, pathlib

ROOT = pathlib.Path("apps/api-server/src")
BUILTIN_OK = {"Override", "Catch", "Injectable", "Module", "Controller", "Get", "Post", "Put", "Patch", "Delete"}
problems = []
for f in ROOT.rglob("*.ts"):
    src = f.read_text(errors="ignore")
    # noms de décorateurs utilisés : @Nom( ou @Nom seul en fin de ligne
    used = set(re.findall(r"@([A-Za-z_][A-Za-z0-9_]*)\s*\(", src))
    used |= set(re.findall(r"@([A-Za-z_][A-Za-z0-9_]*)\s*$", src, re.M))
    # identifiants disponibles : imports + déclarations locales + globals connus
    avail = set(re.findall(r"import\s*\{([^}]+)\}", src))
    avail_ids = set()
    for grp in avail:
        avail_ids |= {x.strip().split(" as ")[-1].strip() for x in grp.split(",") if x.strip()}
    avail_ids |= set(re.findall(r"(?:class|function|const|let|var|enum|interface|type)\s+([A-Za-z_][A-Za-z0-9_]*)", src))
    missing = used - avail_ids - BUILTIN_OK
    if missing:
        problems.append((f, sorted(missing)))

if problems:
    for f, m in problems:
        print(f"RISQUE {f}: {', '.join(m)}")
    sys.exit(1)
print("OK — aucun décorateur manquant détecté")
