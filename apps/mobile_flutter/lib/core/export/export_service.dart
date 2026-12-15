import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../api/api_client.dart';
import '../theme/helm_palette.dart';

/// Service d'export partagé — UN seul pipeline pour tous les fichiers
/// générés par le backend (PDF Puppeteer, Excel exceljs, CSV, ZIP…) :
///   requête authentifiée (Bearer + X-Tenant-ID via ApiClient)
///   → octets [ResponseType.bytes]
///   → fichier temporaire (nom respectant le `Content-Disposition` si présent)
///   → feuille de partage système (WhatsApp, e-mail, Enregistrer, Imprimer).
///
/// Remplace définitivement les anciens patterns « lien copiable » et les
/// binaires téléchargés puis jetés.
///
/// ⭐ 2026-12-12 — deux NOUVELLES variantes pour la parité web stricte :
///   • [saveToDownloads]  → « Télécharger » : écrit le fichier dans le
///     dossier Téléchargements PUBLIC du téléphone (MediaStore, explorateur
///     de fichiers) — le partage système était interprété comme « le
///     téléchargement ne se fait pas » par le promoteur ;
///   • [viewBytes] → « Visualiser » : ouvre le PDF DANS l'app (rendu natif
///     via le package printing), comme le visualiseur web.
class ExportService {
  ExportService._();

  /// Canal natif `app/storage` (MainActivity.kt) — MediaStore Downloads.
  static const MethodChannel _storage = MethodChannel('app/storage');

  /// Télécharge un binaire via l'ApiClient (authentifié) puis l'ENREGISTRE
  /// dans Téléchargements publics.
  /// ⭐ 2026-12-13 (retour promoteur : « après génération ça s'affiche comme
  /// fichier partagé au lieu d'être téléchargé ») — plus de feuille de
  /// partage sur les exports : le fichier est SAUVEGARDÉ dans le stockage du
  /// téléphone, comme un navigateur. Retourne true si le fichier a été écrit.
  static Future<bool> downloadAndShare(
    BuildContext context,
    WidgetRef? ref, {
    required ApiClient client,
    required String method,
    required String path,
    Object? body,
    Map<String, dynamic>? query,
    required String fallbackFileName,
    required String shareText,
  }) async {
    final String fileName = fallbackFileName;
    try {
      final Response<dynamic> res = await client.dio.request<dynamic>(
        path,
        data: body,
        queryParameters: query,
        options: Options(
          method: method,
          responseType: ResponseType.bytes,
          sendTimeout: const Duration(seconds: 60),
          receiveTimeout: const Duration(seconds: 180),
        ),
      );
      final dynamic d = res.data;
      final Uint8List? bytes = d is Uint8List
          ? d
          : d is List<int>
              ? Uint8List.fromList(d)
              : null;
      if (bytes == null || bytes.isEmpty) return _fail(context, fileName);
      return await saveToDownloads(
        bytes: bytes,
        fileName: fileName,
        shareText: shareText,
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Échec de la génération de « $fileName ». '
              'Vérifiez votre connexion puis réessayez.'),
          backgroundColor: HelmPalette.crimson600,
        ));
      }
      return false;
    }
  }

  /// Extrait le nom de fichier d'un en-tête `Content-Disposition`
  /// (attachment; filename="x.pdf" — RFC 6266, y compris filename*=UTF-8).
  static String fileNameFromHeaders(Headers? headers, String fallback) {
    if (headers == null) return fallback;
    final String? values =
        headers.value('content-disposition') ?? headers.value('Content-Disposition');
    if (values == null || values.isEmpty) return fallback;
    final String cd = values;
    final RegExp utf8 = RegExp(r"filename\*=UTF-8''([^;]+)", caseSensitive: false);
    final RegExpMatch? m8 = utf8.firstMatch(cd);
    if (m8 != null) {
      final String decoded = Uri.decodeFull(m8.group(1) ?? '');
      if (decoded.isNotEmpty) return decoded;
    }
    final RegExp simple = RegExp(r'filename="?([^";]+)"?', caseSensitive: false);
    final RegExpMatch? m = simple.firstMatch(cd);
    if (m != null && (m.group(1) ?? '').isNotEmpty) return m.group(1)!.trim();
    return fallback;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ⭐ 2026-12-12 — « Télécharger » = fichier réel dans Téléchargements.
  // ─────────────────────────────────────────────────────────────────────────

  /// Type MIME minimal déduit de l'extension (MediaStore l'exige).
  static String mimeFromName(String fileName) {
    final String ext =
        fileName.contains('.') ? fileName.split('.').last.toLowerCase() : '';
    return const <String, String>{
      'pdf': 'application/pdf',
      'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'xls': 'application/vnd.ms-excel',
      'csv': 'text/csv',
      'zip': 'application/zip',
      'png': 'image/png',
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
    }[ext] ??
        'application/octet-stream';
  }

  /// ⭐ « Télécharger » — écrit [bytes] dans le dossier Téléchargements
  /// PUBLIC du téléphone via le canal natif `app/storage` (MediaStore sur
  /// Android 10+, direct sur ≤ 9 après permission). Le fichier est ensuite
  /// visible dans l'explorateur de fichiers — comme un navigateur web.
  ///
  /// ⭐ 2026-12-13 (retour promoteur : « ça dit enregistré mais rien dans
  /// Téléchargements ») — le résultat est DÉSORMAIS HONNÊTE :
  ///   • le canal natif est la voie principale ;
  ///   • si le canal échoue, repli sur une écriture directe dans les dossiers
  ///     accessibles (Download legacy → stockage externe propre à l'app) ;
  ///   • plus AUCUN repli silencieux vers la feuille de partage qui
  ///     renvoyait `true` sans rien écrire — la fonction ne retourne `true`
  ///     que si le fichier a réellement été écrit sur la mémoire du
  ///     téléphone. Un échec est visible côté utilisateur (toast d'erreur
  ///     des appelants) au lieu d'un faux succès.
  ///
  /// [allowShareFallback] : les RARES flux où partager est l'intention
  /// explicite peuvent réactiver l'ancien repli (feuille de partage).
  static Future<bool> saveToDownloads({
    required Uint8List bytes,
    required String fileName,
    String? shareText,
    bool allowShareFallback = false,
  }) async {
    if (bytes.isEmpty) return false;
    // 1) Voie principale — canal natif MediaStore « Téléchargements ».
    try {
      final String? result = await _storage.invokeMethod<String>(
        'saveToDownloads',
        <String, dynamic>{'bytes': bytes, 'fileName': fileName},
      );
      if (result != null && result.isNotEmpty) return true;
    } catch (_) {
      // canal indisponible (vieille APK) / permission refusée / OEM capricieux
      // → replis Dart ci-dessous.
    }
    // 2) Repli 1 — écriture directe dans « /Download » public (Android ≤ 9
    //    avec permission déjà accordée, certains émulateurs…).
    try {
      final Directory? pub = Directory('/storage/emulated/0/Download');
      if (pub != null && pub.existsSync()) {
        final File f = File(
            '${pub.path}/${_safeFileName(fileName)}');
        await f.writeAsBytes(bytes, flush: true);
        return true;
      }
    } catch (_) {
      // pas accessible (scoped storage) → repli 2.
    }
    // 3) Repli 2 — stockage externe PROPRE à l'app (toujours accessible sans
    //    permission, visible dans l'explorateur : Android/data/<paquet>/files).
    try {
      final List<Directory>? dirs =
          await getExternalStorageDirectories(type: StorageDirectory.downloads);
      Directory? target = dirs?.firstOrNull;
      target ??= await getExternalStorageDirectory();
      if (target != null) {
        final File f = File(
            '${target.path}/${_safeFileName(fileName)}');
        await f.writeAsBytes(bytes, flush: true);
        return true;
      }
    } catch (_) {
      // rien n'a marché.
    }
    // 4) Dernier recours explicite — feuille de partage (uniquement pour les
    //    flux qui la demandent) ; sinon échec honnête.
    if (allowShareFallback) {
      return shareBytes(bytes: bytes, fileName: fileName, text: shareText);
    }
    return false;
  }

  /// Nettoie un nom de fichier pour l'écriture disque (séparateurs, caractères
  /// illégaux — évite les échecs MediaStore silencieux).
  static String _safeFileName(String fileName) {
    final String cleaned = fileName
        .replaceAll(RegExp(r'[/\\]'), '_')
        .replaceAll(RegExp(r'[<>:"|?*\x00-\x1f]'), '')
        .trim();
    return cleaned.isEmpty ? 'fichier_export' : cleaned;
  }

  /// ⭐ 2026-12-13 — Sauvegarde de fichiers GÉNÉRÉS côté client : chaque
  /// fichier déjà écrit dans le répertoire temporaire ([saveBytesOnly]) est
  /// copié dans Téléchargements PUBLIC. Retourne le nombre de fichiers
  /// réellement enregistrés. (Remplace [shareGeneratedFiles] pour les
  /// exports « télécharger » — plus aucune feuille de partage.)
  static Future<int> saveGeneratedFiles(List<String> fileNames) async {
    if (fileNames.isEmpty) return 0;
    final Directory dir = await getTemporaryDirectory();
    int saved = 0;
    for (final String name in fileNames) {
      final File f = File('${dir.path}/$name');
      if (!f.existsSync()) continue;
      final bool ok = await saveToDownloads(
        bytes: await f.readAsBytes(),
        fileName: name,
      );
      if (ok) saved++;
    }
    return saved;
  }

  /// Enchaîne requête authentifiée → [saveToDownloads] (pattern commun des
  /// boutons « Télécharger » des reçus / exports finance).
  static Future<bool> downloadToFile(
    BuildContext context, {
    required ApiClient client,
    required String method,
    required String path,
    Object? body,
    Map<String, dynamic>? query,
    required String fallbackFileName,
    required String loaderLabel,
    required String successLabel,
  }) async {
    showExportLoader(context, loaderLabel);
    bool ok = false;
    try {
      final Response<dynamic> res = await client.dio.request<dynamic>(
        path,
        data: body,
        queryParameters: query,
        options: Options(
          method: method,
          responseType: ResponseType.bytes,
          sendTimeout: const Duration(seconds: 60),
          receiveTimeout: const Duration(seconds: 180),
        ),
      );
      final dynamic d = res.data;
      final Uint8List? bytes = d is Uint8List
          ? d
          : d is List<int>
              ? Uint8List.fromList(d)
              : null;
      if (bytes != null && bytes.isNotEmpty) {
        final String name = fileNameFromHeaders(res.headers, fallbackFileName);
        ok = await saveToDownloads(
          bytes: bytes,
          fileName: name,
          shareText: successLabel,
        );
      }
    } catch (_) {
      ok = false;
    }
    if (context.mounted) hideExportLoader(context);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok ? successLabel : "La génération n'a pas abouti."),
        backgroundColor: ok ? null : HelmPalette.crimson600,
      ));
    }
    return ok;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ⭐ 2026-12-12 — « Visualiser » = aperçu PDF DANS l'app (package printing).
  // ─────────────────────────────────────────────────────────────────────────

  /// Ouvre un PDF en plein écran, rendu natif (pdfium) — même effet que le
  /// visualiseur web. Boutons « Visualiser le reçu » du module Finance.
  /// ⭐ 2026-12-13 — validation du contenu : un corps non-PDF (erreur JSON/HTML
  /// renvoyée avec un statut 200) est refusé avec un message clair au lieu de
  /// produire « une image bizarre » dans le visualiseur.
  static Future<void> viewPdfBytes({
    required BuildContext context,
    required Uint8List bytes,
    required String fileName,
  }) async {
    final bool looksLikePdf = bytes.length > 4 &&
        bytes[0] == 0x25 && // %
        bytes[1] == 0x50 && // P
        bytes[2] == 0x44 && // D
        bytes[3] == 0x46; // F
    if (!looksLikePdf) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Ce document n\u2019est pas un PDF valide — il est peut-être '
            'encore en cours de génération. Réessayez dans quelques '
            'secondes.'),
        backgroundColor: HelmPalette.crimson600,
      ));
      return;
    }
    await showDialog<void>(
      context: context,
      useSafeArea: false,
      barrierColor: const Color(0xE60F172A),
      builder: (BuildContext ctx) => _PdfViewerDialog(
        bytes: bytes,
        fileName: fileName,
      ),
    );
  }

  /// Récupère des octets puis affiche le visualiseur PDF (helper prêt à
  /// l'emploi pour les boutons « Visualiser » alimentés par une requête).
  /// Retourne false si le fichier est vide/indisponible (toast d'erreur).
  static Future<bool> viewRemotePdf(
    BuildContext context, {
    required ApiClient client,
    required String method,
    required String path,
    Object? body,
    Map<String, dynamic>? query,
    required String fallbackFileName,
    String loaderLabel = 'Préparation de l\u2019aperçu…',
  }) async {
    showExportLoader(context, loaderLabel);
    Uint8List? bytes;
    String fileName = fallbackFileName;
    try {
      final Response<dynamic> res = await client.dio.request<dynamic>(
        path,
        data: body,
        queryParameters: query,
        options: Options(
          method: method,
          responseType: ResponseType.bytes,
          sendTimeout: const Duration(seconds: 60),
          receiveTimeout: const Duration(seconds: 180),
        ),
      );
      final dynamic d = res.data;
      bytes = d is Uint8List
          ? d
          : d is List<int>
              ? Uint8List.fromList(d)
              : null;
      fileName = fileNameFromHeaders(res.headers, fallbackFileName);
    } catch (_) {
      bytes = null;
    }
    if (context.mounted) hideExportLoader(context);
    if (bytes == null || bytes.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text('Le fichier « $fileName » est vide ou indisponible.'),
          backgroundColor: HelmPalette.crimson600,
        ));
      }
      return false;
    }
    if (context.mounted) {
      await viewPdfBytes(context: context, bytes: bytes, fileName: fileName);
    }
    return true;
  }

  /// Écrit des octets dans le répertoire temporaire puis ouvre la feuille de
  /// partage système — RÉSERVÉ aux flux où l'utilisateur veut explicitement
  /// ENVOYER le fichier (WhatsApp, e-mail…). Pour un export/téléchargement
  /// utiliser [saveToDownloads] : le fichier doit être SAUVEGARDÉ, pas
  /// partagé.
  static Future<bool> shareBytes({
    required Uint8List bytes,
    required String fileName,
    String? text,
  }) async {
    try {
      if (bytes.isEmpty) return false;
      final Directory dir = await getTemporaryDirectory();
      final File file = File('${dir.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);
      await Share.shareXFiles(<XFile>[XFile(file.path)], text: text);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// ⭐ Variante « écriture seule » — enregistre le fichier dans le répertoire
  /// temporaire SANS ouvrir la feuille de partage (utile pour accumuler
  /// plusieurs fichiers avant un partage groupé via [shareGeneratedFiles]).
  static Future<bool> saveBytesOnly({
    required Uint8List bytes,
    required String fileName,
  }) async {
    try {
      if (bytes.isEmpty) return false;
      final Directory dir = await getTemporaryDirectory();
      final File file = File('${dir.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// ⭐ Partage groupé — ouvre UNE feuille de partage système avec plusieurs
  /// fichiers déjà enregistrés via [saveBytesOnly] (ex. « Toute la classe »
  /// des bulletins : un PDF par élève).
  static Future<bool> shareGeneratedFiles(
    List<String> fileNames, {
    String? text,
  }) async {
    try {
      if (fileNames.isEmpty) return false;
      final Directory dir = await getTemporaryDirectory();
      final List<XFile> files = <XFile>[
        for (final String name in fileNames)
          if (File('${dir.path}/$name').existsSync())
            XFile('${dir.path}/$name'),
      ];
      if (files.isEmpty) return false;
      await Share.shareXFiles(files, text: text);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Variante texte (CSV construit côté client) — ⭐ 2026-12-13 : le fichier
  /// est enregistré dans Téléchargements publics (plus de feuille de partage).
  static Future<bool> shareTextFile({
    required String content,
    required String fileName,
    String? text,
  }) async {
    return saveToDownloads(
      bytes: Uint8List.fromList(content.codeUnits),
      fileName: fileName,
      shareText: text,
    );
  }

  /// Feuille de progression élégante pendant la génération d'un export
  /// (À ouvrir avant l'appel, fermer après — see [runWithLoader]).
  static void showExportLoader(BuildContext context, String label) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext ctx) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HelmRadius.dialog),
        ),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const SizedBox(
                width: 30,
                height: 30,
                child: CircularProgressIndicator(strokeWidth: 2.6),
              ),
              const SizedBox(height: 16),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.navy900,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static void hideExportLoader(BuildContext context) {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }

  /// Exécute [job] avec le loader de génération affiché, puis un toast de
  /// résultat. Le job retourne true si le partage a eu lieu.
  static Future<void> runWithLoader(
    BuildContext context,
    String loaderLabel,
    String successLabel,
    Future<bool> Function() job,
  ) async {
    showExportLoader(context, loaderLabel);
    bool ok = false;
    try {
      ok = await job();
    } catch (_) {
      ok = false;
    }
    if (context.mounted) hideExportLoader(context);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok ? successLabel : "La génération n'a pas abouti."),
        backgroundColor: ok ? null : HelmPalette.crimson600,
      ));
    }
  }

  static bool _fail(BuildContext context, String fileName) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Le fichier « $fileName » est vide ou indisponible.'),
        backgroundColor: HelmPalette.crimson600,
      ));
    }
    return false;
  }
}

/// Petit widget de transition partagé pour les bascules d'onglets.
class ExportLoadingOverlay extends StatelessWidget {
  const ExportLoadingOverlay({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: HelmPalette.navy900.withValues(alpha: 0.06),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2.6),
          ),
          const SizedBox(height: 12),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: HelmPalette.graphite700,
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-12 — Visualiseur PDF plein écran (boutons « Visualiser » du
// module Finance — parité avec le visualiseur web). Rendu natif pdfium via
// le package `printing` : aucune app externe requise, fonctionne toujours.
// Barre supérieure : nom du fichier + « Enregistrer » (Téléchargements
// publics) + fermeture.
// ⭐ 2026-12-13 (retour promoteur : « c'est une image bizarre qui s'affiche,
// pas la vraie aperçu du reçu ») — le widget PdfPreview est remplacé par un
// rendu RASTER maîtrisé : chaque page est convertie en image nette via
// `Printing.raster` (96 dpi) puis affichée dans un défilement vertical. Les
// dégradés/figurations du reçu Puppeteer sont restitués fidèlement, avec
// spinner de préparation et message d'erreur propre en cas d'échec.
// ═══════════════════════════════════════════════════════════════════════════
class _PdfViewerDialog extends StatefulWidget {
  const _PdfViewerDialog({required this.bytes, required this.fileName});

  final Uint8List bytes;
  final String fileName;

  @override
  State<_PdfViewerDialog> createState() => _PdfViewerDialogState();
}

class _PdfViewerDialogState extends State<_PdfViewerDialog> {
  /// Pages rastérisées (PNG) — vide tant que le rendu est en cours.
  List<Uint8List> _pages = <Uint8List>[];
  String? _error;
  int _renderToken = 0;
  // ⭐ FIX « rendu flou, couleurs pâles » (retour promoteur 2026-12-15) :
  //    contrôleur de transformation du zoom pincement.
  final TransformationController _zoomCtrl = TransformationController();

  @override
  void initState() {
    super.initState();
    _render();
  }

  @override
  void dispose() {
    _zoomCtrl.dispose();
    super.dispose();
  }

  /// ⭐ FIX 2026-12-15 (retour promoteur : « le rendu est flou, ce n'est pas
  ///    net comme sur l'ordinateur, les couleurs sont pâles ») — l'ANCIEN
  ///    raster à 96 dpi était étiré ×3 par les écrans modernes (devicePixel-
  ///    Ratio) → texte baveux et couleurs diluées par l'interpolation. Le
  ///    rendu suit désormais la DENSITÉ RÉELLE de l'écran (96 dpi × DPR ×
  ///    1,35, borné 160-260) : la page rendue est TOUJOURS plus grande que
  ///    la zone affichée → rendu natif net, couleurs identiques au web.
  double get _renderDpi {
    double dpr = 3.0;
    try {
      dpr = MediaQuery.of(context).devicePixelRatio;
    } catch (_) {
      // contexte pas encore monté — repli écran haute densité
    }
    return (96.0 * dpr * 1.35).clamp(160.0, 260.0);
  }

  Future<void> _render() async {
    final int token = ++_renderToken;
    try {
      final List<Uint8List> pages = <Uint8List>[];
      // ⭐ Haute densité (voir _renderDpi) — le PDF est vectoriel : texte net,
      //    aplats fidèles, dégradés OK.
      await for (final PdfRaster page
          in Printing.raster(widget.bytes, dpi: _renderDpi)) {
        if (!mounted || token != _renderToken) return;
        final Uint8List png = await page.toPng();
        pages.add(png);
        // Affichage progressif : la 1re page apparaît pendant que la suite
        // est rastérisée.
        if (mounted && pages.length == 1) setState(() => _pages = pages);
      }
      if (!mounted || token != _renderToken) return;
      setState(() {
        _pages = pages;
        _error = pages.isEmpty ? 'Aucune page à afficher.' : null;
      });
    } catch (_) {
      if (!mounted || token != _renderToken) return;
      setState(() {
        _error = 'Aperçu indisponible pour ce fichier.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog.fullscreen(
      backgroundColor: const Color(0xFFF1F5F9),
      child: Column(
        children: <Widget>[
          // Barre de titre (SafeArea pour les encoches).
          Container(
            color: Colors.white,
            padding: EdgeInsets.only(
              top: MediaQuery.of(context).padding.top + 6,
              left: 12,
              right: 12,
              bottom: 8,
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    widget.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: () async {
                    final bool ok = await ExportService.saveToDownloads(
                      bytes: widget.bytes,
                      fileName: widget.fileName,
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(ok
                            ? 'Enregistré dans Téléchargements.'
                            : 'Enregistrement impossible — vérifiez la '
                                'mémoire du téléphone puis réessayez.'),
                        backgroundColor:
                            ok ? null : HelmPalette.crimson600,
                      ));
                    }
                  },
                  icon: const Icon(Icons.download_outlined, size: 17),
                  label: const Text('Enregistrer',
                      style: TextStyle(fontSize: 12.5)),
                ),
                IconButton(
                  tooltip: 'Fermer',
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          // Rendu du PDF — pages rastérisées, défilement vertical fluide.
          Expanded(
            child: _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const Icon(Icons.picture_as_pdf_outlined,
                            size: 40, color: Colors.grey),
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 13),
                        ),
                        const SizedBox(height: 16),
                        OutlinedButton.icon(
                          onPressed: () {
                            setState(() {
                              _error = null;
                              _pages = <Uint8List>[];
                            });
                            _render();
                          },
                          icon: const Icon(Icons.refresh, size: 16),
                          label: const Text('Réessayer'),
                        ),
                      ],
                    ),
                  )
                : _pages.isEmpty
                    ? const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            SizedBox(
                              width: 30,
                              height: 30,
                              child: CircularProgressIndicator(strokeWidth: 2.6),
                            ),
                            SizedBox(height: 14),
                            Text('Préparation de l\u2019aperçu…',
                                style: TextStyle(fontSize: 12.5)),
                          ],
                        ),
                      )
                    : InteractiveViewer(
                        // ⭐ FIX 2026-12-15 — ZOOM ÉCRAN dans les documents :
                        //    pincement pour agrandir une zone du bulletin
                        //    (demande promoteur « le zoom d'écran doit
                        //    fonctionner à tous les niveaux »), double-tap
                        //    pour revenir à la taille normale.
                        transformationController: _zoomCtrl,
                        minScale: 1.0,
                        maxScale: 5.0,
                        panEnabled: true,
                        scaleEnabled: true,
                        child: GestureDetector(
                          onDoubleTapDown: (TapDragDownDetails d) {
                            final Matrix4 m = _zoomCtrl.value.clone();
                            if (m.getMaxScaleOnAxis() > 1.05) {
                              _zoomCtrl.value = Matrix4.identity();
                            } else {
                              m.translate(
                                -d.localPosition.dx * 1.6,
                                -d.localPosition.dy * 1.6,
                              );
                              m.scale(1.6);
                              _zoomCtrl.value = m;
                            }
                          },
                          child: ListView.builder(
                            padding: const EdgeInsets.all(12),
                            itemCount: _pages.length,
                            itemBuilder: (BuildContext _, int i) => Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(6),
                                  boxShadow: const <BoxShadow>[
                                    BoxShadow(
                                      color: Color(0x1A0F172A),
                                      blurRadius: 8,
                                      offset: Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.memory(
                                    _pages[i],
                                    fit: BoxFit.fitWidth,
                                    filterQuality: FilterQuality.high,
                                    gaplessPlayback: true,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}
