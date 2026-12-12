import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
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

  /// Télécharge un binaire via l'ApiClient (authentifié) et partage le
  /// fichier. Retourne true si le fichier a été partagé.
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
      return await shareBytes(
        bytes: bytes,
        fileName: fileName,
        text: shareText,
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
  /// Repli : si le canal natif échoue (canal indisponible, permission
  /// refusée…), la feuille de partage système est ouverte avec le fichier
  /// pré-enregistré (l'utilisateur peut alors « Enregistrer » manuellement).
  static Future<bool> saveToDownloads({
    required Uint8List bytes,
    required String fileName,
    String? shareText,
  }) async {
    if (bytes.isEmpty) return false;
    try {
      final String? result = await _storage.invokeMethod<String>(
        'saveToDownloads',
        <String, dynamic>{'bytes': bytes, 'fileName': fileName},
      );
      if (result != null && result.isNotEmpty) return true;
    } catch (_) {
      // canal indisponible / permission refusée → repli partage ci-dessous.
    }
    return shareBytes(bytes: bytes, fileName: fileName, text: shareText);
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
  static Future<void> viewPdfBytes({
    required BuildContext context,
    required Uint8List bytes,
    required String fileName,
  }) async {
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
  /// partage système.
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

  /// Variante texte (CSV construit côté client) — écrit un fichier puis partage.
  static Future<bool> shareTextFile({
    required String content,
    required String fileName,
    String? text,
  }) async {
    return shareBytes(
      bytes: Uint8List.fromList(content.codeUnits),
      fileName: fileName,
      text: text,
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
// ═══════════════════════════════════════════════════════════════════════════
class _PdfViewerDialog extends StatelessWidget {
  const _PdfViewerDialog({required this.bytes, required this.fileName});

  final Uint8List bytes;
  final String fileName;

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
                    fileName,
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
                      bytes: bytes,
                      fileName: fileName,
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text(ok
                            ? 'Enregistré dans Téléchargements.'
                            : 'Enregistrement impossible.'),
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
          // Rendu du PDF — pages défilables verticalement, zoom natif.
          Expanded(
            child: PdfPreview(
              build: (PdfPageFormat format) async => bytes,
              useActions: false,
              allowPrinting: false,
              allowSharing: false,
              canChangePageFormat: false,
              canChangeOrientation: false,
              canDebug: false,
              dpi: 1.5,
              pdfFileName: fileName,
              scrollViewDecoration:
                  const BoxDecoration(color: Color(0xFFF1F5F9)),
              pdfPreviewPageDecoration:
                  const BoxDecoration(color: Color(0xFFF1F5F9)),
              onError: (BuildContext _, Object __) => Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const Icon(Icons.picture_as_pdf_outlined,
                        size: 40, color: Colors.grey),
                    const SizedBox(height: 12),
                    const Text(
                      'Aperçu indisponible pour ce fichier.',
                      style: TextStyle(fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
