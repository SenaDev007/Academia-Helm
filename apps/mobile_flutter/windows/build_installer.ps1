# ═══════════════════════════════════════════════════════════════════════════
# Academia Helm — Chaîne de build/installation Windows COMPLÈTE
# ⭐ 2026-12-13 — Version 100 % dynamique : la version de l'installateur est
#    lue depuis pubspec.yaml et propagée automatiquement (installer_version.iss
#    + msix_version + latest.json) — plus aucune synchronisation manuelle.
#
# Usage (depuis apps\mobile_flutter) :
#   powershell -ExecutionPolicy Bypass -File windows\build_installer.ps1
#   powershell ... -NoBuild            # réutilise le build Release existant
#   powershell ... -Sign               # signature Authenticode si les
#                                      # variables HELM_PFX / HELM_PFX_PASSWORD
#                                      # sont définies (certificat OV/IV offert)
# Sorties :
#   windows\installer\academia-helm_<v>_x64-setup.exe   ← installateur signé
#   windows\installer\latest.json                       ← manifest Tauri (canal
#         releases.academiahelm.com/desktop/nsis/x86_64)
#   windows\installer\latest-metadata.json              ← taille + SHA-256 pour
#         la page de téléchargement et la vérification clients
# ═══════════════════════════════════════════════════════════════════════════
#Requires -Version 5.1
param(
    [switch]$NoBuild,
    [switch]$Sign
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot     # apps\mobile_flutter

# ── 1. Version unique : pubspec.yaml est la source de vérité ───────────────
$pubspecPath = Join-Path $root 'pubspec.yaml'
$pubspec = Get-Content $pubspecPath -Raw
if ($pubspec -notmatch '(?m)^version:\s*([0-9]+)\.([0-9]+)\.([0-9]+)\+([0-9]+)') {
    throw "Impossible de lire la version dans pubspec.yaml (ligne `version:` absente)."
}
$version = "$($Matches[1]).$($Matches[2]).$($Matches[3])"
$build = $Matches[4]
Write-Host "▸ Version détectée : $version+$build (pubspec.yaml)"

# ── 2. Propagation automatique de la version ───────────────────────────────
# 2a. msix_version aligné (major.minor.patch.0) — le champ msix du pubspec
$pubspec = $pubspec -replace '(?m)^msix_version:.*$', "msix_version: $version.0"
Set-Content -Path $pubspecPath -Value $pubspec -NoNewline -Encoding UTF8
Write-Host "▸ msix_version aligné sur $version.0"

# 2b. installer_version.iss régénéré (lu par installer.iss via #include)
$issVersion = @(
    '; GENERE AUTOMATIQUEMENT par windows\build_installer.ps1 depuis',
    '; pubspec.yaml — NE JAMAIS EDITER A LA MAIN.',
    "#define MyAppVersion `"$version`""
) -join "`r`n"
Set-Content -Path (Join-Path $root 'windows\installer_version.iss') `
    -Value ($issVersion + "`r`n") -Encoding ASCII
Write-Host "▸ windows\installer_version.iss → MyAppVersion `"$version`""

# ── 2c. Bootstrap du runner Windows si les sources natives manquent ────────
# Le dépôt ne contient pas windows\runner\ (sources C++ du runner Flutter) :
# flutter create régénère la plateforme complète (idempotent — ne touche ni
# lib\ ni pubspec.yaml) ; indispensable sur le runner CI comme en local.
$runnerMain = Join-Path $root 'windows\runner\main.cpp'
if (-not (Test-Path $runnerMain)) {
    Push-Location $root
    try {
        Write-Host '▸ windows\runner absent → flutter create --platforms=windows .'
        & flutter create --platforms=windows .
        if ($LASTEXITCODE -ne 0) { throw 'flutter create --platforms=windows a échoué.' }
    } finally { Pop-Location }
}

# ── 2d. Habillage officiel du runner (idempotent, rejoué à chaque build) ───
#    • Icône exe        : logo officiel → resources\app_icon.ico (référence
#                         Runner.rc du template — l'explorateur, la barre des
#                         tâches et les raccourcis affichent le logo real).
#    • Titre de fenêtre : « Academia Helm » (barre de titre Windows).
#    • Métadonnées exe  : Produit / Éditeur / Description (Propriétés → Détails).
$brandIcon = Join-Path $root 'assets\brand\app_icon.ico'
$runnerIcon = Join-Path $root 'windows\runner\resources\app_icon.ico'
if ((Test-Path $brandIcon) -and (Test-Path (Split-Path -Parent $runnerIcon))) {
    Copy-Item $brandIcon $runnerIcon -Force
    Write-Host '▸ Icône exe = logo officiel (assets\brand\app_icon.ico)'
}

$mainCpp = Join-Path $root 'windows\runner\main.cpp'
if (Test-Path $mainCpp) {
    $mainContent = Get-Content $mainCpp -Raw
    $mainContent = $mainContent -replace 'window\.CreateAndShow\(\s*L"[^"]*"', 'window.CreateAndShow(L"Academia Helm"'
    $mainContent = $mainContent -replace 'window\.Create\(\s*L"[^"]*"', 'window.Create(L"Academia Helm"'
    Set-Content -Path $mainCpp -Value $mainContent -Encoding UTF8
    Write-Host '▸ Titre de fenêtre runner = « Academia Helm »'
}

$runnerRc = Join-Path $root 'windows\runner\Runner.rc'
if (Test-Path $runnerRc) {
    $rcContent = Get-Content $runnerRc -Raw
    $rcContent = $rcContent -replace 'VALUE "CompanyName", "[^"]*"', 'VALUE "CompanyName", "YEHI OR Tech"'
    $rcContent = $rcContent -replace 'VALUE "ProductName", "[^"]*"', 'VALUE "ProductName", "Academia Helm"'
    $rcContent = $rcContent -replace 'VALUE "FileDescription", "[^"]*"', 'VALUE "FileDescription", "Academia Helm - Plateforme de pilotage educatif"'
    Set-Content -Path $runnerRc -Value $rcContent -Encoding UTF8
    Write-Host '▸ Métadonnées exe (ProductName/CompanyName/FileDescription) = Academia Helm / YEHI OR Tech'
}

# ── 2e. Lisez-moi de l'installateur : version affichée toujours à jour ─────
#    LISEZMOI.rtf est un asset committé ; seul le numéro de version (entre
#    accolades RTF {\b\cf2 X.Y.Z}) doit suivre pubspec.yaml — sinon la page
#    « Lisez-moi » affiche une version périmée. Idempotent.
$lisezmoi = Join-Path $root 'windows\installer\assets\LISEZMOI.rtf'
if (Test-Path $lisezmoi) {
    $lm = Get-Content $lisezmoi -Raw
    $lm = $lm -replace '\{\\b\\cf2 [0-9]+\.[0-9]+\.[0-9]+\}', "{\b\cf2 $version}"
    Set-Content -Path $lisezmoi -Value $lm -NoNewline -Encoding ASCII
    Write-Host "▸ LISEZMOI.rtf : version affichée = $version"
}

# ── 3. Build Flutter Windows Release ───────────────────────────────────────
if (-not $NoBuild) {
    Push-Location $root
    try {
        Write-Host '▸ flutter build windows --release …'
        & flutter build windows --release
        if ($LASTEXITCODE -ne 0) { throw 'flutter build windows --release a échoué.' }
    } finally { Pop-Location }
} else {
    Write-Host '▸ -NoBuild : réutilisation du build Release existant'
}
$release = Join-Path $root 'build\windows\x64\runner\Release'
if (-not (Test-Path (Join-Path $release 'academia_helm.exe'))) {
    throw "Build introuvable : lancez d'abord flutter build windows --release (ou retirez -NoBuild)."
}

# ── 3b. Signature Authenticode des binaires applicatifs (AVANT empaquetage)
#    L'installateur EST signé par Inno Setup (SignTools, section 4) ; mais les
#    binaires EXTRAITES (academia_helm.exe) doivent aussi être signés, sinon
#    SmartScreen/UAC retrouvent un binaire nu au premier lancement de l'app.
#    Condition identique à la section 4 : -Sign + HELM_PFX + HELM_PFX_PASSWORD.
if ($Sign -and $env:HELM_PFX -and $env:HELM_PFX_PASSWORD) {
    $signtool = Get-Command signtool.exe -ErrorAction SilentlyContinue
    if ($signtool) {
        foreach ($bin in @((Join-Path $release 'academia_helm.exe'))) {
            if (Test-Path $bin) {
                & $signtool.Source sign /fd SHA256 /td SHA256 `
                    /tr http://timestamp.digicert.com `
                    /f $env:HELM_PFX /p $env:HELM_PFX_PASSWORD $bin
                if ($LASTEXITCODE -eq 0) {
                    Write-Host "▸ Signé Authenticode : $(Split-Path -Leaf $bin)"
                } else {
                    Write-Warning "Signature de $(Split-Path -Leaf $bin) échouée (exit $LASTEXITCODE)"
                }
            }
        }
    } else {
        Write-Warning 'signtool.exe introuvable dans le PATH — binaire applicatif non signé (l''installateur reste signé par Inno).'
    }
}

# ── 4. Compilation de l'installateur (Inno Setup 6.3+) ─────────────────────
$isccCandidates = @(
    'C:\Program Files (x86)\Inno Setup 6\ISCC.exe',
    'C:\Program Files\Inno Setup 6\ISCC.exe'
) | Where-Object { Test-Path $_ }
$iscc = $isccCandidates | Select-Object -First 1
if (-not $iscc) { throw "Inno Setup 6 introuvable — installez-le : https://jrsoftware.org/isdl.php" }

$isccArgs = @((Join-Path $root 'windows\installer.iss'))
$signActive = $false
if ($Sign -and $env:HELM_PFX -and $env:HELM_PFX_PASSWORD) {
    if (-not (Test-Path $env:HELM_PFX)) {
        throw "HELM_PFX pointe vers un fichier inexistant : $env:HELM_PFX"
    }
    # ── 4a. windows\signing.iss généré (JAMAIS committé : contient le mot de
    # passe du certificat). Fichier plutôt que /S en ligne de commande : la
    # citation PowerShell des guillemets imbriqués est trop fragile.
    # Horodatage RFC 3161 (DigiCert) : la signature reste valide après
    # l'expiration du certificat.
    $signingIss = @(
        '; GENERE AUTOMATIQUEMENT par build_installer.ps1 — contient le',
        '; mot de passe du certificat : NE JAMAIS COMMITTER ce fichier',
        '; (il est ignore par .gitignore).',
        '[Setup]',
        'SignTool=helmsign',
        '',
        '[SignTools]',
        ('helmsign=signtool.exe sign /fd SHA256 /td SHA256 ' +
         '/tr http://timestamp.digicert.com ' +
         '/f "' + $env:HELM_PFX + '" ' +
         '/p "' + $env:HELM_PFX_PASSWORD + '" $f')
    ) -join "`r`n"
    Set-Content -Path (Join-Path $root 'windows\signing.iss') `
        -Value ($signingIss + "`r`n") -Encoding ASCII
    $isccArgs += '/DHELM_SIGN'
    $signActive = $true
    Write-Host '▸ Signature Authenticode activée (certificat HELM_PFX, signing.iss généré)'
} elseif ($Sign) {
    Write-Warning 'Variables HELM_PFX / HELM_PFX_PASSWORD absentes → compilation SANS signature.'
}
Write-Host "▸ ISCC : $iscc"
& $iscc @isccArgs
if ($LASTEXITCODE -ne 0) { throw 'Compilation Inno Setup échouée.' }

# ── 5. Artefacts : empreinte + manifests ───────────────────────────────────
# ⭐ 2026-12-16 — Nom « grand éditeur » : « Academia Helm Setup <version>.exe »
$setupName = "Academia Helm Setup ${version}.exe"
$exe = Join-Path $root "windows\installer\$setupName"
if (-not (Test-Path $exe)) { throw "Installateur introuvable : $exe" }
$sizeBytes = (Get-Item $exe).Length
$sizeMo = [math]::Round($sizeBytes / 1MB, 1)
$sha256 = (Get-FileHash $exe -Algorithm SHA256).Hash.ToLower()
$pubDate = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
# ⭐ Le setup Flutter vit sur le canal FLUTTER (desktop/flutter/x86_64) —
#    JAMAIS sur le canal NSIS de la coquille Tauri (confusion d'updater).
$url = "https://releases.academiahelm.com/desktop/flutter/x86_64/files/$setupName"

# 5b. Métadonnées pour la page de téléchargement / le support
$meta = [ordered]@{
    version     = $version
    build       = $build
    file        = (Split-Path -Leaf $exe)
    size_bytes  = $sizeBytes
    size_mo     = $sizeMo
    sha256      = $sha256
    pub_date    = $pubDate
    url         = $url
    signed      = $signActive
    min_windows = 'Windows 10 (1809), 64 bits'
}
$meta | ConvertTo-Json |
    Set-Content (Join-Path $root 'windows\installer\latest-metadata.json') -Encoding UTF8

# 5c. ⭐ 2026-12-14 — Manifeste du canal « flutter » (l'app Windows Flutter
#     fait son check in-app sur CE fichier — lib/core/updates/
#     windows_update_service.dart). Format dédié (distinct du manifeste
#     Tauri) : version, build, url, sha256, sizeBytes, pubDate, notes.
$flutterUrl = $url
$flutterNotes = ("Academia Helm $version — mise à jour de l'application " +
                 "Windows (Flutter). Nouveautés, correctifs et performances. " +
                 "Installation silencieuse depuis l'application.")
$flutterManifest = [ordered]@{
    version   = $version
    build     = $build
    url       = $flutterUrl
    sha256    = $sha256
    sizeBytes = $sizeBytes
    pubDate   = $pubDate
    notes     = $flutterNotes
}
$flutterManifest | ConvertTo-Json |
    Set-Content (Join-Path $root 'windows\installer\latest-flutter.json') -Encoding UTF8

Write-Host ''
Write-Host '═══════════════════════════════════════════════════════════════════'
Write-Host ("  Installateur : " + $exe)
Write-Host ("  Taille       : $sizeMo Mo · SHA-256 : " + $sha256.Substring(0, 16) + '…')
Write-Host ("  Signature    : " + $(if ($signActive) { 'Authenticode ✓' } else { 'non signé (SmartScreen : Avertissement au premier lancement)' }))
Write-Host '  Diffusion    : node scripts/publish_windows_installer.mjs --push'
Write-Host '    → copie « Academia Helm Setup » vers public/desktop/flutter/x86_64/files/'
Write-Host '    → publie latest.json (maj in-app) + latest-metadata.json (page site)'
Write-Host '═══════════════════════════════════════════════════════════════════'
