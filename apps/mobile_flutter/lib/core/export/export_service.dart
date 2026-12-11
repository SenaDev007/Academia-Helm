import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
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
class ExportService {
  ExportService._();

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
