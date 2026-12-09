import 'package:dio/dio.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository Academia Shop — réplique du cœur de `ShopDashboard.tsx`,
// `ShopCatalog.tsx` et `ShopOrders.tsx` (web).
// Endpoints identiques (client modules-complementaires) :
//   GET /modules-complementaires/shop/dashboard?academicYearId=  (fallback /stats)
//   GET /modules-complementaires/shop/products?academicYearId=
//   GET /modules-complementaires/shop/orders?academicYearId=
// ═══════════════════════════════════════════════════════════════════════════

/// Statistiques boutique — miroir ShopStats du web.
class ShopStats {
  final num totalRevenueMonth;
  final int totalSalesMonth;
  final int totalOrders;
  final int lowStockAlerts;
  final List<ShopRecentOrder> recentOrders;
  final List<ShopTopProduct> topProducts;
  final List<({String date, num revenue})> dailyRevenue;

  const ShopStats({
    required this.totalRevenueMonth,
    required this.totalSalesMonth,
    required this.totalOrders,
    required this.lowStockAlerts,
    required this.recentOrders,
    required this.topProducts,
    required this.dailyRevenue,
  });

  factory ShopStats.fromJson(Map<String, dynamic> json) {
    final List<Map<String, dynamic>> recents =
        _asMapList(json['recentOrders']);
    final List<Map<String, dynamic>> top =
        _asMapList(json['topProducts']);
    final List<Map<String, dynamic>> daily =
        _asMapList(json['dailyRevenue']);
    return ShopStats(
      totalRevenueMonth: _n(json['totalRevenueMonth']) ?? 0,
      totalSalesMonth: _i(json['totalSalesMonth']),
      totalOrders: _i(json['totalOrders']),
      lowStockAlerts: _i(json['lowStockAlerts']),
      recentOrders: recents.map(ShopRecentOrder.fromJson).toList(),
      topProducts: top.map(ShopTopProduct.fromJson).toList(),
      dailyRevenue: daily
          .map((Map<String, dynamic> m) => (
                date: _s(m['date']) ?? '',
                revenue: _n(m['revenue']) ?? 0,
              ))
          .toList(),
    );
  }
}

/// Commande récente du dashboard — miroir recentOrders[] du web.
class ShopRecentOrder {
  final String refNo;
  final String name;
  final String? student;
  final String? items;
  final num amount;
  final String mode;
  final String status;
  final String? time;

  const ShopRecentOrder({
    required this.refNo,
    required this.name,
    this.student,
    this.items,
    required this.amount,
    required this.mode,
    required this.status,
    this.time,
  });

  factory ShopRecentOrder.fromJson(Map<String, dynamic> json) =>
      ShopRecentOrder(
        refNo: _s(json['refNo'] ?? json['reference'] ?? json['number']) ?? '—',
        name: _s(json['name'] ?? json['customerName'] ?? json['clientName']) ?? 'Client',
        student: _s(json['student'] ?? json['studentName']),
        items: _s(json['items']),
        amount: _n(json['amount'] ?? json['total']) ?? 0,
        mode: _s(json['mode'] ?? json['paymentMode']) ?? '',
        status: _s(json['status']) ?? '',
        time: _s(json['time'] ?? json['createdAt']),
      );
}

/// Produit vedette — miroir topProducts[] du web.
class ShopTopProduct {
  final String name;
  final int sales;
  final num revenue;

  const ShopTopProduct({
    required this.name,
    required this.sales,
    required this.revenue,
  });

  factory ShopTopProduct.fromJson(Map<String, dynamic> json) =>
      ShopTopProduct(
        name: _s(json['name'] ?? json['productName']) ?? 'Produit',
        sales: _i(json['sales'] ?? json['quantity']),
        revenue: _n(json['revenue']) ?? 0,
      );
}

/// Produit du catalogue — miroir ProductItem du web (stock objet ou nombre).
class ShopProduct {
  final String id;
  final String name;
  final String? code;
  final num? price;
  final int? stockQty;

  const ShopProduct({
    required this.id,
    required this.name,
    this.code,
    this.price,
    this.stockQty,
  });

  factory ShopProduct.fromJson(Map<String, dynamic> json) {
    final dynamic stock = json['stock'];
    int? qty;
    if (stock is Map<String, dynamic>) {
      qty = _i(stock['quantity']);
    } else if (stock is num) {
      qty = stock.toInt();
    } else if (stock == null) {
      qty = null;
    } else {
      qty = _i(stock);
    }
    return ShopProduct(
      id: _s(json['id']) ?? '',
      name: _s(json['name'] ?? json['productName']) ?? 'Produit',
      code: _s(json['code'] ?? json['sku']),
      price: _n(json['price'] ?? json['unitPrice']),
      stockQty: qty,
    );
  }
}

/// Commande boutique — miroir OrderItem du web (champs défensifs).
class ShopOrder {
  final String id;
  final String refNo;
  final String customerName;
  final String? studentName;
  final num? amount;
  final String status;
  final String? createdAt;

  const ShopOrder({
    required this.id,
    required this.refNo,
    required this.customerName,
    this.studentName,
    this.amount,
    required this.status,
    this.createdAt,
  });

  factory ShopOrder.fromJson(Map<String, dynamic> json) => ShopOrder(
        id: _s(json['id']) ?? '',
        refNo: _s(json['refNo'] ?? json['reference'] ?? json['number']) ?? '—',
        customerName:
            _s(json['customerName'] ?? json['parentName'] ?? json['clientName']) ??
                _nestedName(json['customer']) ??
                'Client',
        studentName: _s(json['studentName'] ?? json['student']?['fullName']),
        amount: _n(json['amount'] ?? json['total'] ?? json['totalAmount']),
        status: _s(json['status']) ?? 'PENDING',
        createdAt: _s(json['createdAt'] ?? json['date']),
      );
}

// ─── Helpers ─────────────────────────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num? _n(dynamic v) => v is num ? v : (v is String ? num.tryParse(v) : null);

int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : 0);

/// « Nom Prénom » depuis un objet imbriqué {firstName, lastName} — sûr si null.
String? _nestedName(dynamic obj) {
  if (obj is Map<String, dynamic>) {
    final String? ln = _s(obj['lastName']);
    final String? fn = _s(obj['firstName']);
    final String full = '${ln ?? ''} ${fn ?? ''}'.trim();
    return full.isEmpty ? null : full;
  }
  return null;
}

List<Map<String, dynamic>> _asMapList(dynamic data) {
  final List<dynamic> list = data is List
      ? data
      : (data is Map
          ? (data['data'] as List<dynamic>? ?? data['items'] as List<dynamic>? ?? const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Repository ──────────────────────────────────────────────────────────────

class ShopRepository {
  ShopRepository(this._dio);

  final Dio _dio;

  /// Statistiques — essaie /dashboard puis retombe sur /stats (comme le web).
  Future<ShopStats?> stats(String academicYearId) async {
    dynamic data =
        await _get('/modules-complementaires/shop/dashboard', academicYearId);
    data ??= await _get('/modules-complementaires/shop/stats', academicYearId);
    if (data is Map<String, dynamic>) {
      final dynamic inner = data['data'] ?? data;
      if (inner is Map<String, dynamic>) return ShopStats.fromJson(inner);
    }
    return null;
  }

  /// Catalogue produits.
  Future<List<ShopProduct>> products(String academicYearId) async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('/modules-complementaires/shop/products', academicYearId));
    return rows.map(ShopProduct.fromJson).toList();
  }

  /// Commandes.
  Future<List<ShopOrder>> orders(String academicYearId) async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('/modules-complementaires/shop/orders', academicYearId));
    return rows.map(ShopOrder.fromJson).toList();
  }

  Future<dynamic> _get(String path, String academicYearId) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(path,
          queryParameters: <String, dynamic>{'academicYearId': academicYearId});
      return res.data;
    } catch (_) {
      return null;
    }
  }
}
