import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository « Site Institutionnel » (CMS) — réplique du cœur de
// `CmsWorkspace.tsx` + `tenant-website.service.ts` + `tenant-theme.service.ts`
// (web). Endpoints identiques :
//   • Config        → GET/PUT /tenant-website (édition complète du contenu)
//   • Pôles         → GET/PUT /tenant-website/level-sections/:schoolLevelId
//   • Collections   → news, events, gallery, testimonials, faq (CRUD complet)
//   • Messages      → contact (statut + suppression)
//   • Thème         → GET/PUT /tenant-theme (themeId + mode light/dark/auto)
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

  /// Configuration BRUTE complète (édition des sections) — même JSON que le
  /// web (`tenantWebsiteService.getConfig()`).
  Future<Map<String, dynamic>?> configRaw() async {
    final dynamic data = await _get('/tenant-website');
    return data is Map<String, dynamic> ? data : null;
  }

  /// PUT /tenant-website — enregistre les champs de la configuration.
  /// [body] : Map du même shape que le web (merge des champs modifiés).
  Future<Map<String, dynamic>?> saveConfig(Map<String, dynamic> body) async {
    try {
      final Response<dynamic> res = await _dio.put<dynamic>('/tenant-website',
          data: body).timeout(const Duration(seconds: 40));
      return res.data is Map<String, dynamic>
          ? res.data as Map<String, dynamic>
          : null;
    } catch (_) {
      return null;
    }
  }

  /// GET /tenant-website/level-sections — pôles du complexe scolaire.
  Future<Map<String, dynamic>?> levelSections() async {
    final dynamic data = await _get('/tenant-website/level-sections');
    return data is Map<String, dynamic> ? data : null;
  }

  /// PUT /tenant-website/level-sections/:schoolLevelId — champs d'un pôle.
  Future<bool> saveLevelSection(String schoolLevelId, Map<String, dynamic> body) async {
    try {
      await _dio.put<dynamic>('/tenant-website/level-sections/$schoolLevelId',
          data: body).timeout(const Duration(seconds: 40));
      return true;
    } catch (_) {
      return false;
    }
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

  /// Supprimer un message de contact.
  Future<bool> deleteContactMessage(String id) async {
    try {
      await _dio.delete<dynamic>('/tenant-website/contact/$id');
      return true;
    } catch (_) {
      return false;
    }
  }

  // ── FAQ (site public) ──
  Future<List<Map<String, dynamic>>> faq() async =>
      _asMapList(await _get('/tenant-website/faq'));

  Future<bool> createFaqItem(Map<String, dynamic> body) =>
      _action(() => _dio.post<dynamic>('/tenant-website/faq', data: body));

  Future<bool> updateFaqItem(String id, Map<String, dynamic> body) =>
      _action(() =>
          _dio.put<dynamic>('/tenant-website/faq/$id', data: body));

  Future<bool> deleteFaqItem(String id) =>
      _action(() => _dio.delete<dynamic>('/tenant-website/faq/$id'));

  // ── CRUD collections (actualités / événements / galerie / témoignages) ──
  Future<bool> createNews(Map<String, dynamic> body) =>
      _action(() => _dio.post<dynamic>('/tenant-website/news', data: body));
  Future<bool> updateNews(String id, Map<String, dynamic> body) =>
      _action(() =>
          _dio.put<dynamic>('/tenant-website/news/$id', data: body));
  Future<bool> deleteNews(String id) =>
      _action(() => _dio.delete<dynamic>('/tenant-website/news/$id'));

  Future<bool> createEvent(Map<String, dynamic> body) =>
      _action(() => _dio.post<dynamic>('/tenant-website/events', data: body));
  Future<bool> updateEvent(String id, Map<String, dynamic> body) =>
      _action(() =>
          _dio.put<dynamic>('/tenant-website/events/$id', data: body));
  Future<bool> deleteEvent(String id) =>
      _action(() => _dio.delete<dynamic>('/tenant-website/events/$id'));

  Future<bool> createGalleryItem(Map<String, dynamic> body) =>
      _action(() => _dio.post<dynamic>('/tenant-website/gallery', data: body));
  Future<bool> updateGalleryItem(String id, Map<String, dynamic> body) =>
      _action(() =>
          _dio.put<dynamic>('/tenant-website/gallery/$id', data: body));
  Future<bool> deleteGalleryItem(String id) =>
      _action(() => _dio.delete<dynamic>('/tenant-website/gallery/$id'));

  Future<bool> createTestimonial(Map<String, dynamic> body) => _action(
      () => _dio.post<dynamic>('/tenant-website/testimonials', data: body));
  Future<bool> updateTestimonial(String id, Map<String, dynamic> body) =>
      _action(() =>
          _dio.put<dynamic>('/tenant-website/testimonials/$id', data: body));
  Future<bool> deleteTestimonial(String id) =>
      _action(() => _dio.delete<dynamic>('/tenant-website/testimonials/$id'));

  // ── Thème du site (40 designs) ──
  Future<Map<String, dynamic>?> themeSettings() async {
    final dynamic data = await _get('/tenant-theme');
    return data is Map<String, dynamic> ? data : null;
  }

  Future<bool> saveTheme(String themeId, String mode) async {
    try {
      await _dio.put<dynamic>('/tenant-theme',
          data: <String, dynamic>{'themeId': themeId, 'mode': mode});
      return true;
    } catch (_) {
      return false;
    }
  }

  // ── Helpers privés ──
  Future<bool> _action(Future<dynamic> Function() call,
      {Duration timeout = const Duration(seconds: 30)}) async {
    try {
      await call().timeout(timeout);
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
