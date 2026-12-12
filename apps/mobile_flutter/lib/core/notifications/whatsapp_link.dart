import 'package:url_launcher/url_launcher.dart';

// ═══════════════════════════════════════════════════════════════════════════
// WHATSAPP LINK — miroir du pattern web « wa.me pré-rempli »
// (TransactionsContent « Envoi rapide (lien) », StudentFamiliesContent
// handleWhatsAppSend, bulletins page WhatsApp par élève) :
// ouvre WhatsApp avec le numéro du destinataire (format international
// Bénin 229…) et le message pré-rempli — l'utilisateur clique « Envoyer ».
// ═══════════════════════════════════════════════════════════════════════════

/// Normalise un numéro au format international Bénin pour wa.me
/// (miroir web : « 229 + numéro, le « + » est retiré pour wa.me »).
String normalizeBeninPhone(String rawPhone) {
  final String digits = rawPhone.replaceAll(RegExp(r'[^\d]'), '');
  if (digits.isEmpty) return '';
  if (digits.startsWith('229')) return digits;
  if (digits.length == 10 && digits.startsWith('01')) return '229$digits';
  return digits;
}

/// Construit l'URL wa.me pré-remplie (null si numéro vide).
String? buildWhatsAppLink(String rawPhone, String message) {
  final String intl = normalizeBeninPhone(rawPhone);
  if (intl.isEmpty) return null;
  return 'https://wa.me/$intl?text=${Uri.encodeComponent(message)}';
}

/// Ouvre WhatsApp (app native ou web) avec le message pré-rempli.
/// Retourne false si le numéro est vide ou WhatsApp indisponible.
///
/// ⭐ 2026-12-12 — PLUS de gate `canLaunchUrl` : sur Android 11+ (API 30),
/// `canLaunchUrl` échoue pour wa.me tant que le manifest ne déclare pas de
/// `<queries>` — l'app renvoyait alors false et affichait un second modal
/// (« Ouvrir le lien ») qui lui-même n'ouvrait rien. On lance DIRECTEMENT
/// via `launchUrl` (lancement implicite, non filtré par la visibilité des
/// paquets) et on attrape l'exception en repli.
Future<bool> openWhatsApp(String rawPhone, String message) async {
  final String? url = buildWhatsAppLink(rawPhone, message);
  if (url == null) return false;
  return openExternalLink(url);
}

/// Ouvre un lien externe quelconque (wa.me déjà construit par le backend,
/// mailto:, page publique) — false si impossible. Miroir du window.open web.
Future<bool> openExternalLink(String url) async {
  if (url.isEmpty) return false;
  try {
    final Uri uri = Uri.parse(url);
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    // Repli : mode plateforme (navigateur par défaut) avant d'abandonner.
    try {
      return await launchUrl(Uri.parse(url), mode: LaunchMode.platformDefault);
    } catch (_) {
      return false;
    }
  }
}
