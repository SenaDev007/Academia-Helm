# Windows — signature Authenticode & SmartScreen : guide d'officialisation

> Objectif : que Windows n'affiche plus « Windows a protégé votre ordinateur /
> Microsoft Defender SmartScreen » ni « Éditeur inconnu », comme pour les
> grandes plateformes.

## 1. Pourquoi l'avertissement apparaît (l'état actuel)

| Élément | État | Effet visible |
|---|---|---|
| Métadonnées exe (ProductName `Academia Helm`, CompanyName `YEHI OR Tech`, FileDescription, icône officielle) | ✅ En place (installateur + binaire applicatif) | Explorateur / Propriétés corrects |
| Signatures minisign (updater Tauri, clé pubkey intégrée à la coquille) | ✅ Prête (`TAURI_SIGNING_PRIVATE_KEY` à la publication) | Mises à jour in-app vérifiées |
| **Signature Authenticode (certificat d'éditeur)** | ❌ Pas encore de certificat acheté | **UAC affiche « Éditeur inconnu » et SmartScreen bloque le premier lancement** |

**Aucun réglage logiciel ne peut supprimer SmartScreen sans certificat** : c'est
exactement le même mécanisme pour tous les éditeurs (Google, Mozilla, Notepad++
…). Les « grandes plateformes » ont acheté un certificat de signature de code.
C'est la seule étape manquante — toute la chaîne technique est déjà branchée.

## 2. Acheter le certificat (une fois par an)

- **OV (Organisation Validation)** — ≈ 150–300 $/an : Sectigo, SSL.com,
  Certum, DigiCert. Validation de l'entreprise (registre de commerce / IFU).
  SmartScreen : la réputation se construit avec les téléchargements
  (généralement quelques semaines d'installation réelles).
- **EV (Extended Validation)** — ≈ 300–700 $/an : réputation SmartScreen
  **immédiate** (recommandé pour une adoption rapide dans les écoles).
- Le certificat est délivré sous forme de fichier **.pfx** (PKCS#12) protégé
  par mot de passe. Depuis 2023, les autorités l'obligent à être stocké sur un
  matériel HSM/Cloud (Azure Trusted Signing, SSL.com eSigner, Certum Cloud
 Signing) ou token USB — dans ce cas, exporter au format .pfx depuis le portail
  de l'autorité quand c'est proposé, ou utiliser le pilote du token.

## 3. Brancher le certificat (déjà câblé — rien à coder)

### Canal « application Windows » (Flutter / Inno Setup)

```powershell
# Sur le poste Windows de build :
$env:HELM_PFX          = "C:\certs\yehi-or-tech.pfx"
$env:HELM_PFX_PASSWORD = "••••••••"
powershell -ExecutionPolicy Bypass -File windows\build_installer.ps1 -Sign
node scripts/publish_windows_installer.mjs --push
```

- `build_installer.ps1 -Sign` génère `windows/signing.iss` (jamais commité),
  signe **l'installateur** (Inno SignTool, horodatage RFC 3161 DigiCert) et
  signe désormais **l'exe applicatif** `academia_helm.exe` avant empaquetage.
- La page /downloads et `latest-metadata.json` passent le badge
  « Signé Authenticode — YEHI OR Tech » automatiquement (`signed: true`).

### Canal « coquille desktop » (Tauri NSIS)

```bash
HELM_PFX=/chemin/yehi-or-tech.pfx HELM_PFX_PASSWORD=… \
  ./scripts/build-tauri-windows.sh
```

- Le script signe via `osslsigncode` (Linux) si présent, publie
  `Academia Helm Setup <v>.exe` sur `public/desktop/nsis/x86_64/files/` et
  affiche l'empreinte SHA-256.

### Signature des mises à jour in-app (updater Tauri)

```bash
TAURI_SIGNING_PRIVATE_KEY=<academia-helm-updater.key> \
TAURI_SIGNING_PRIVATE_KEY_PASSWORD=… npm run tauri build
node apps/desktop/publish-desktop-release.mjs --notes "…"
```

## 4. Accélérer la réputation SmartScreen (complément gratuit)

1. Soumettre l'installateur signé à Microsoft :
   <https://www.microsoft.com/en-us/wdsi/filesubmission> (rubrique
   « Software developer » — fausse alerte / demande d'analyse). Microsoft
   liste le fichier comme connu en quelques jours.
2. Publier la même empreinte sur la page officielle /downloads (déjà fait) :
   les DSI des écoles peuvent vérifier le SHA-256.
3. Garder un **horodatage RFC 3161** sur chaque signature (déjà configuré) :
   la signature reste valide même après expiration du certificat.

## 5. Nom & éditeur (défaits en 2026-12-16)

- Fichier : `Academia Helm Setup <version>.exe` (espaces réels) —
  `installer.iss` (`OutputBaseFilename`), propagé automatiquement dans
  `latest-flutter.json` / `latest.json` / `latest-metadata.json`.
- Éditeur : `YEHI OR Tech` — `installer.iss` (AppPublisher,
  VersionInfoCompany), `Runner.rc` (CompanyName), page /downloads,
  `download.html`, coquille Tauri (`bundle.publisher`).
