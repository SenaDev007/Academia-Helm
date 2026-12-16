; ═══════════════════════════════════════════════════════════════════════════
; Academia Helm — Installateur Windows « grand éditeur » (Inno Setup 6.3+)
; ⭐ 2026-12-13 — V2 : assistant brandé de bout en bout
;
;   • Page « Bienvenue » pleine page aux couleurs d'Academia Helm
;     (dégradé navy + logo + filet or — même identité que la vitrine mobile)
;   • Licence = CGU officielles (RTF brandé, alignées sur le contrat et le
;     site : academiahelm.com/legal) + mémorisation de l'acceptation
;   • Page « Lisez-moi » professionnelle avant la configuration
;   • Page personnalisée « L'essentiel en un coup d'œil » (les 4 portails)
;   • Logo officiel en coin supérieur droit sur toutes les pages
;   • Version 100 % dynamique : fichier installer_version.iss régénéré par
;     windows\build_installer.ps1 depuis pubspec.yaml — ne jamais l'éditer
;     à la main.
;
; Compilation : windows\build_installer.ps1 (recommandé) ou :
;   iscc windows\installer.iss
; Signature (optionnelle) : iscc /DHELM_SIGN /S"helmsign=<ligne signtool>"
; ═══════════════════════════════════════════════════════════════════════════

#include "installer_version.iss"

#define MyAppName "Academia Helm"
#define MyAppPublisher "YEHI OR Tech"
#define MyAppURL "https://academiahelm.com"
#define MyAppExeName "academia_helm.exe"

[Setup]
; GUID stable — NE PAS régénérer : il garantit les mises à jour en place
; (l'installateur remplace l'ancienne version sans dupliquer l'entrée
; « Applications installées » de Windows).
AppId={{C041380F-70C5-4AF2-968F-3A0A3DD78719}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}/downloads
; Métadonnées exe de l'installateur (Explorateur Windows → Propriétés)
VersionInfoVersion={#MyAppVersion}
VersionInfoProductVersion={#MyAppVersion}
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription=Installateur officiel d'Academia Helm — plateforme de pilotage éducatif
DefaultDirName={autopf}\AcademiaHelm
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
; Identité visuelle de l'assistant (toutes les pages)
WizardSmallImageFile=assets\wizard_logo.png
WizardStyle=modern
WizardResizable=yes
; Documents contractuels / informationnels brandés
LicenseFile=assets\CGU.rtf
InfoBeforeFile=assets\LISEZMOI.rtf
LicenseRemembered=yes
; Icône Windows (résolutions 16→256 générées depuis le logo officiel)
SetupIconFile=..\assets\brand\app_icon.ico
UninstallDisplayName={#MyAppName}
UninstallDisplayIcon={app}\{#MyAppExeName}
OutputDir=installer
; ⭐ 2026-12-16 — Nom de fichier « grand éditeur » avec espaces réels :
;    « Academia Helm Setup <version>.exe » (exigence promoteur — plus de
;    academia-helm_<version>_x64-setup.exe). Le nom est propagé dans
;    latest.json / latest-metadata.json par windows\build_installer.ps1.
OutputBaseFilename=Academia Helm Setup {#MyAppVersion}
Compression=lzma2/max
SolidCompression=yes
; Application 64 bits (Flutter Windows x64)
ArchitecturesInstallIn64BitMode=x64compatible
ArchitecturesAllowed=x64compatible
; Windows 10+ requis (WebView2 / DLL système du runner Flutter)
MinVersion=10.0
PrivilegesRequiredOverridesAllowed=dialog

#ifdef HELM_SIGN
; Fichier généré par build_installer.ps1 depuis les variables d'environnement
; HELM_PFX / HELM_PFX_PASSWORD (jamais committé — voir .gitignore) :
;   [Setup] SignTool=helmsign
;   [SignTools]
;   helmsign=signtool.exe sign /fd SHA256 /td SHA256 /tr http://timestamp.digicert.com /f "<pfx>" /p "<pwd>" $f
#include "signing.iss"
#endif

[Languages]
Name: "french"; MessagesFile: "compiler:Languages\French.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
; ── Copywriting français « grand éditeur » ──
french.LicenseLabel=Veuillez lire attentivement les conditions générales d'utilisation. L'acceptation de ces conditions est requise pour installer Academia Helm.
french.LicenseAccepted=J'accepte les conditions générales d'utilisation
french.LicenseNotAccepted=Je n'accepte pas les conditions générales d'utilisation
french.InfoBeforeLabel=Quelques informations essentielles avant de configurer votre installation.
french.SelectDirLabel3=Academia Helm sera installé dans le dossier ci-dessous.%n%nCliquez sur Suivant pour continuer, ou sur Parcourir pour choisir un autre emplacement.
french.ReadyLabel1b=L'assistant est prêt à installer Academia Helm sur votre ordinateur.
french.ReadyLabel2a=Cliquez sur Installer pour commencer. Pour revoir ou modifier un réglage, cliquez sur Précédent.
french.FinishedHeadingLabel=Installation d'Academia Helm terminée
french.FinishedLabelNoIcons=Academia Helm a été installé sur votre ordinateur.%n%nCliquez sur Terminer pour lancer l'application.
french.FinishedLabel=Academia Helm a été installé sur votre ordinateur.%n%nCliquez sur Terminer pour lancer l'application.
english.LicenseLabel=Please read the following terms of use carefully. Accepting them is required to install Academia Helm.
english.LicenseAccepted=I accept the terms of use
english.LicenseNotAccepted=I do not accept the terms of use
english.FinishedHeadingLabel=Academia Helm installation complete

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; \
    GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; Le build Flutter Release complet (exe + DLL + data\ + sqlite3.dll)
Source: "..\build\windows\x64\runner\Release\*"; \
    DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; ── Visuels de l'assistant (extraits vers {tmp}, jamais installés) ──
Source: "assets\wizard_welcome.png"; Flags: dontcopy
Source: "..\assets\illustrations\avatar_portail_ecole.png"; Flags: dontcopy
Source: "..\assets\illustrations\avatar_portail_enseignant.png"; Flags: dontcopy
Source: "..\assets\illustrations\avatar_portail_parent.png"; Flags: dontcopy
Source: "..\assets\illustrations\avatar_portail_public.png"; Flags: dontcopy
; ── Documents légaux conservés dans le dossier d'installation ──
Source: "assets\CGU.rtf"; DestDir: "{app}\docs"; Flags: ignoreversion
Source: "assets\LISEZMOI.rtf"; DestDir: "{app}\docs"; Flags: ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; \
    Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; \
    Flags: nowait postinstall skipifsilent

[UninstallDelete]
; Cache Google Fonts / logs éventuels laissés dans le dossier d'installation
Type: filesandordirs; Name: "{app}\data"

; ═══════════════════════════════════════════════════════════════════════════
; CODE — pages personnalisées et habillage de l'assistant
; ═══════════════════════════════════════════════════════════════════════════
[Code]
var
  WelcomeBitmap: TBitmapImage;
  EssentielPage: TWizardPage;
  PortalRows: array[0..3] of TBitmapImage;
  PortalTitles: array[0..3] of TNewStaticText;
  PortalDescs: array[0..3] of TNewStaticText;

procedure InitializeSetup();
begin
  ExtractTemporaryFile('wizard_welcome.png');
  ExtractTemporaryFile('avatar_portail_ecole.png');
  ExtractTemporaryFile('avatar_portail_enseignant.png');
  ExtractTemporaryFile('avatar_portail_parent.png');
  ExtractTemporaryFile('avatar_portail_public.png');
end;

{ ── Page Bienvenue : visuel de marque pleine page ──
  Le bitmap couvre toute la surface de la page (dégradé navy + logo +
  filet or générés depuis la palette officielle). Les libellés standards
  sont masqués : tout le texte de marque est intégré au visuel. En cas
  d'imprévu (version Inno atypique), l'habillage est simplement ignoré —
  l'assistant reste pleinement fonctionnel. }
procedure BrandWelcomePage();
begin
  try
    WelcomeBitmap := TBitmapImage.Create(WizardForm);
    WelcomeBitmap.Parent := WizardForm.WelcomePage;
    WelcomeBitmap.Bitmap.LoadFromFile(
      ExpandConstant('{tmp}\wizard_welcome.png'));
    WelcomeBitmap.Stretch := True;
    WelcomeBitmap.SetBounds(0, 0,
      WizardForm.WelcomePage.ClientWidth,
      WizardForm.WelcomePage.ClientHeight);
    WelcomeBitmap.Anchors := [akLeft, akTop, akRight, akBottom];
    WelcomeBitmap.Visible := True;
    WizardForm.WelcomeLabel1.Visible := False;
    WizardForm.WelcomeLabel2.Visible := False;
  except
    { assistant standard si la page n'est pas accessible }
  end;
end;

{ ── Page « L'essentiel en un coup d'œil » : les 4 portails ── }
procedure CreateEssentielPage();
var
  Titles: array[0..3] of String;
  Descs: array[0..3] of String;
  Files: array[0..3] of String;
  i: Integer;
  Y: Integer;
begin
  Titles[0] := 'Portail École';
  Descs[0] := 'Pilotage complet de l''établissement : finance, élèves et scolarité, examens, RH — tableaux de bord et exports PDF/Excel.';
  Files[0] := 'avatar_portail_ecole.png';
  Titles[1] := 'Portail Enseignant';
  Descs[1] := 'Cahier de textes, saisie des notes, absences et communication avec la direction et les parents.';
  Files[1] := 'avatar_portail_enseignant.png';
  Titles[2] := 'Portail Parent';
  Descs[2] := 'Suivi en temps réel : notes, bulletins, paiements et messages de l''établissement.';
  Files[2] := 'avatar_portail_parent.png';
  Titles[3] := 'Portail Public';
  Descs[3] := 'Vitrine institutionnelle de votre école sur l''annuaire officiel Academia Helm.';
  Files[3] := 'avatar_portail_public.png';

  EssentielPage := CreateCustomPage(wpInfoBefore,
    'L''essentiel en un coup d''œil',
    'Quatre portails, une seule plateforme — pensée pour le bureau Windows.');

  Y := 8;
  for i := 0 to 3 do
  begin
    PortalRows[i] := TBitmapImage.Create(EssentielPage);
    PortalRows[i].Parent := EssentielPage.Surface;
    try
      PortalRows[i].Bitmap.LoadFromFile(
        ExpandConstant('{tmp}\') + Files[i]);
    except
      { avatar indisponible → la rangée reste lisible sans illustration }
    end;
    PortalRows[i].Stretch := True;
    PortalRows[i].SetBounds(ScaleX(18), ScaleY(Y), ScaleX(34), ScaleY(34));

    PortalTitles[i] := TNewStaticText.Create(EssentielPage);
    PortalTitles[i].Parent := EssentielPage.Surface;
    PortalTitles[i].Caption := Titles[i];
    PortalTitles[i].Font.Style := [fsBold];
    PortalTitles[i].Font.Color := $005E2A0A; { navy 0A2A5E (BGR) }
    PortalTitles[i].AutoSize := True;
    PortalTitles[i].Left := ScaleX(64);
    PortalTitles[i].Top := ScaleY(Y);
    PortalTitles[i].WordWrap := False;

    PortalDescs[i] := TNewStaticText.Create(EssentielPage);
    PortalDescs[i].Parent := EssentielPage.Surface;
    PortalDescs[i].Caption := Descs[i];
    PortalDescs[i].Font.Size := 8;
    PortalDescs[i].Font.Color := $00846B5B; { graphite (BGR) }
    PortalDescs[i].Left := ScaleX(64);
    PortalDescs[i].Top := ScaleY(Y + 16);
    PortalDescs[i].Width := ScaleX(500);
    PortalDescs[i].WordWrap := True;
    PortalDescs[i].Anchors := [akLeft, akTop, akRight];

    Y := Y + 54;
  end;
end;

procedure InitializeWizard();
begin
  BrandWelcomePage();
  CreateEssentielPage();
end;
