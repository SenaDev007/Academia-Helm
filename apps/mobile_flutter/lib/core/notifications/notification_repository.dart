import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_exception.dart';
import '../auth/auth_controller.dart';

/// Centre de notifications in-app — mêmes endpoints que la cloche web
/// (`NotificationDropdown` / `ParentNotificationCenter`) :
///   GET    /notifications              → liste (paginate limit/offset/unread)
///   GET    /notifications/unread-count → { count }
///   PATCH  /notifications/:id/read     → marquer lue
///   PATCH  /notifications/read-all     → tout marquer lu
///   DELETE /notifications/:id          → supprimer
class NotificationItem {
  NotificationItem({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.isRead,
    required this.createdAt,
    this.priority = 'MEDIUM',
    this.relatedEntityType,
    this.relatedEntityId,
  });

  factory NotificationItem.fromJson(Map<String, dynamic> json) {
    return NotificationItem(
      id: json['id']?.toString() ?? '',
      type: json['type']?.toString() ?? 'SYSTEM',
      title: json['title']?.toString() ?? '',
      body: json['body']?.toString() ?? '',
      priority: json['priority']?.toString() ?? 'MEDIUM',
      isRead: json['isRead'] == true,
      relatedEntityType: json['relatedEntityType']?.toString(),
      relatedEntityId: json['relatedEntityId']?.toString(),
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  final String id;
  final String type;
  final String title;
  final String body;
  final String priority;
  final bool isRead;
  final String? relatedEntityType;
  final String? relatedEntityId;
  final DateTime createdAt;
}

class NotificationRepository {
  NotificationRepository(this._dio);

  final Dio _dio;

  Future<List<NotificationItem>> list({
    bool onlyUnread = false,
    int limit = 30,
  }) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
        '/notifications',
        queryParameters: <String, dynamic>{
          'unread': onlyUnread ? 'true' : 'false',
          'limit': limit,
        },
      );
      final dynamic data = res.data;
      final List<dynamic> rows = data is List<dynamic>
          ? data
          : (data is Map<String, dynamic> && data['items'] is List<dynamic>)
              ? data['items'] as List<dynamic>
              : <dynamic>[];
      return rows
          .whereType<Map<String, dynamic>>()
          .map(NotificationItem.fromJson)
          .toList();
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<int> unreadCount() async {
    try {
      final Response<dynamic> res =
          await _dio.get<dynamic>('/notifications/unread-count');
      final dynamic data = res.data;
      if (data is Map<String, dynamic>) {
        return (data['count'] as num?)?.toInt() ?? 0;
      }
      return 0;
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<void> markRead(String id) async {
    await _dio.patch<dynamic>('/notifications/$id/read');
  }

  Future<void> markAllRead() async {
    await _dio.patch<dynamic>('/notifications/read-all');
  }

  Future<void> remove(String id) async {
    await _dio.delete<dynamic>('/notifications/$id');
  }
}

/// Provider du repository — dépend du client HTTP authentifié.
final Provider<NotificationRepository> notificationRepositoryProvider =
    Provider<NotificationRepository>((Ref ref) {
  return NotificationRepository(ref.watch(apiClientProvider).dio);
});

/// Compteur de notifications non lues (badge de la cloche).
final StateProvider<int> unreadCountProvider = StateProvider<int>((Ref ref) => 0);

/// Bump pour déclencher le rechargement du badge par les écrans à l'écoute.
final StateProvider<int> unreadRefreshProvider = StateProvider<int>((Ref ref) => 0);
