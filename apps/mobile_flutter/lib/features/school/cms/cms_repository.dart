import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository « Site Institutionnel » (CMS) — réplique du cœur de
// `CmsWorkspace.tsx` + `tenant-website.service.ts` (web).
// Endpoints identiques : /tenant-website (config), news, events, gallery,
// testimonials, contact (+ statut). L'édition riche (contenu hiérarchisé,
// couleurs, thèmes, composants) reste sur le web.
// ═══════════════════════════════════════════════════════════════════════════

/// Actualité du site — champs usuels du backend CMS.
class CmsNews {
  final String id;
  final String title;
  final String? excerpt;
  final String? publishedAt;
  final bool published;

  const CmsNews({
    required this.id,
    required this.title,
    this.excerpt,
    this.publishedAt,
    required this.published,
  });

  factory CmsNews.fromJson(Map<String, dynamic> json) => CmsNews(
        id: _s(json['id']) ?? '',
        title: _s(json['title'] ?? json['name']) ?? 'Actualité',
        excerpt: _s(json['excerpt'] ?? json['summary'] ?? json['content']),
        publishedAt: _s(json['publishedAt'] ?? json['date'] ?? json['createdAt']),
        published: json['published'] != false && json['isPublished'] != false,
      );
}

/// Événement du site.
class CmsEvent {
  final String id;
  final String title;
  final String? location;
  final String? startDate;
  final String? endDate;
  final bool published;

  const CmsEvent({
    required this.id,
    required this.title,
    this.location,
    this.startDate,
    this.endDate,
    required this.published,
  });

  factory CmsEvent.fromJson(Map<String, dynamic> json) => CmsEvent(
        id: _s(json['id']) ?? '',
        title: _s(json['title'] ?? json['name']) ?? 'Événement',
        location: _s(json['location'] ?? json['place']),
        startDate: _s(json['startDate'] ?? json['date'] ?? json['createdAt']),
        endDate: _s(json['endDate']),
        published: json['published'] != false && json['isPublished'] != false,
      );
}

/// Photo de galerie.
class CmsGalleryItem {
  final String id;
  final String title;
  final String? imageUrl;

  const CmsGalleryItem({required this.id, required this.title, this.imageUrl});

  factory CmsGalleryItem.fromJson(Map<String, dynamic> json) => CmsGalleryItem(
        id: _s(json['id']) ?? '',
        title: _s(json['title'] ?? json['caption'] ?? json['name']) ?? 'Photo',
        imageUrl: _s(json['imageUrl'] ?? json['url'] ?? json['thumbnailUrl']),
      );
}

/// Témoignage (parent/élève).
class CmsTestimonial {
  final String id;
  final String author;
  final String? quote;

  const CmsTestimonial({required this.id, required this.author, this.quote});

  factory CmsTestimonial.fromJson(Map<String, dynamic> json) =>
      CmsTestimonial(
        id: _s(json['id']) ?? '',
        author: _s(json['author'] ?? json['name'] ?? json['authorName']) ??
            'Témoin',
        quote: _s(json['quote'] ?? json['message'] ?? json['content']),
      );
}

/// Message de contact reçu du site public.
class CmsContactMessage {
  final String id;
  final String name;
  final String? email;
  final String? phone;
  final String? subject;
  final String? message;
  final String status;
  final String? createdAt;

  const CmsContactMessage({
    required this.id,
    required this.name,
    this.email,
    this.phone,
    this.subject,
    this.message,
    required this.status,
    this.createdAt,
  });

  bool get isNew => status.toUpperCase() == 'NEW';

  factory CmsContactMessage.fromJson(Map<String, dynamic> json) =>
      CmsContactMessage(
        id: _s(json['id']) ?? '',
        name: _s(json['name'] ?? json['fullName'] ?? json['senderName']) ??
            'Visiteur',
        email: _s(json['email']),
        phone: _s(json['phone'] ?? json['phone']),
        subject: _s(json['subject']),
        message: _s(json['message'] ?? json['content']),
        status: _s(json['status']) ?? 'NEW',
        createdAt: _s(json['createdAt']),
      );
}

/// Configuration du site (aperçu).
class CmsConfig {
  final String? schoolName;
  final String? tagline;
  final String? email;
  final String? phone;
  final String? address;
  final String? publicUrl;

  const CmsConfig({
    this.schoolName,
    this.tagline,
    this.email,
    this.phone,
    this.address,
    this.publicUrl,
  });

  factory CmsConfig.fromJson(Map<String, dynamic> json) {
    final String? slug = _s(json['slug']);
    final String? url = _s(json['publicUrl'] ?? json['websiteUrl']) ??
        (slug != null ? '/ecole/$slug' : null);
    return CmsConfig(
      schoolName: _s(json['schoolName'] ?? json['name']),
      tagline: _s(json['tagline'] ?? json['slogan']),
      email: _s(json['email'] ?? json['contactEmail']),
      phone: _s(json['phone'] ?? json['contactPhone']),
      address: _s(json['address']),
      publicUrl: url,
    );
  }
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class CmsRepository {
  CmsRepository(this._dio);

  final Dio _dio;

  Future<CmsConfig?> config() async {
    final dynamic data = await _get('/tenant-website');
    return data is Map<String, dynamic> ? CmsConfig.fromJson(data) : null;
  }

  Future<List<CmsNews>> news() async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('/tenant-website/news'));
    return rows.map(CmsNews.fromJson).toList();
  }

  Future<List<CmsEvent>> events() async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('/tenant-website/events'));
    return rows.map(CmsEvent.fromJson).toList();
  }

  Future<List<CmsGalleryItem>> gallery() async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('/tenant-website/gallery'));
    return rows.map(CmsGalleryItem.fromJson).toList();
  }

  Future<List<CmsTestimonial>> testimonials() async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('/tenant-website/testimonials'));
    return rows.map(CmsTestimonial.fromJson).toList();
  }

  Future<List<CmsContactMessage>> contactMessages() async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('/tenant-website/contact'));
    return rows.map(CmsContactMessage.fromJson).toList();
  }

  /// Marquer un message de contact (READ / HANDLED / ARCHIVED…).
  Future<bool> updateContactStatus(String id, String status) async {
    try {
      await _dio.put<dynamic>('/tenant-website/contact/$id',
          data: <String, dynamic>{'status': status});
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<dynamic> _get(String path) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(path);
      return res.data;
    } catch (_) {
      return null;
    }
  }
}
