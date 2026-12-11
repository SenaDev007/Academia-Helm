import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Repository ACADEMIA SHOP — parité 100 % avec le module web routé
// `/app/shop` (ShopCanteenModulePage mode='shop' : 10 sous-modules visibles).
//
// Mêmes endpoints NestJS que le proxy BFF web (§9.6 BOUTIQUE du contrôleur
// modules-complementaires) → mêmes données, même rendu.
// Les 4 exports PDF RÉELS du web (catalogue, historique paiements, stocks,
// reçu de vente — Puppeteer côté backend) sont téléchargés en bytes et
// partagés/imprimables côté mobile (même contenu, même en-tête école).
//
// Référence backend : modules-complementaires.controller.ts (§9.6),
// services/shop.service.ts, services/shop-pdf.service.ts, shop-receipt.service.ts
// Signatures vérifiées le 2026-12-11.
// ═══════════════════════════════════════════════════════════════════════════

// ─── Helpers de parsing tolérants ────────────────────────────────────────────

String? _s(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

num? _n(dynamic v) => v is num ? v : (v is String ? num.tryParse(v) : null);

int _i(dynamic v) => v is int ? v : (v is num ? v.toInt() : 0);

bool _b(dynamic v) => v == true || v == 'true' || v == 1 || v == '1';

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
          ? (data['data'] as List<dynamic>? ??
              data['items'] as List<dynamic>? ??
              const [])
          : const []);
  return list.whereType<Map<String, dynamic>>().toList();
}

// ─── Modèles ─────────────────────────────────────────────────────────────────

/// Statistiques — miroir getShopStats du backend (le web tente /shop/dashboard
/// inexistant puis retombe sur /shop/stats — même logique ici).
class ShopStats {
  final num totalRevenueMonth;
  final int totalSalesMonth;
  final int pendingOrders;
  final int lowStockAlerts;
  final int totalProducts;
  final num grossMargin;
  final num stockValue;
  final num averageBasket;
  final List<({String day, num revenue})> dailyRevenue;
  final List<({String name, int sales, num revenue})> topProducts;
  final List<({String ref, String client, num amount, String status, String time})>
      recentOrders;

  const ShopStats({
    required this.totalRevenueMonth,
    required this.totalSalesMonth,
    required this.pendingOrders,
    required this.lowStockAlerts,
    required this.totalProducts,
    required this.grossMargin,
    required this.stockValue,
    required this.averageBasket,
    required this.dailyRevenue,
    required this.topProducts,
    required this.recentOrders,
  });

  factory ShopStats.fromJson(Map<String, dynamic> json) {
    final List<Map<String, dynamic>> daily = _asMapList(json['dailyRevenue']);
    final List<Map<String, dynamic>> top = _asMapList(
        json['topProducts'] ?? json['bestSellers']);
    final List<Map<String, dynamic>> recent = _asMapList(json['recentOrders']);
    return ShopStats(
      totalRevenueMonth: _n(json['totalRevenueMonth'] ?? json['revenueMonth']) ?? 0,
      totalSalesMonth: _i(json['totalSalesMonth'] ?? json['salesMonth']),
      pendingOrders: _i(json['pendingOrders']),
      lowStockAlerts: _i(json['lowStockAlerts']),
      totalProducts: _i(json['totalProducts']),
      grossMargin: _n(json['grossMargin'] ?? json['marginTotal']) ?? 0,
      stockValue: _n(json['stockValue'] ?? json['stockTotalValue']) ?? 0,
      averageBasket: _n(json['averageBasket'] ?? json['basketAverage']) ?? 0,
      dailyRevenue: daily
          .map((Map<String, dynamic> d) => (
                day: _s(d['day'] ?? d['date']) ?? '',
                revenue: _n(d['revenue'] ?? d['total']) ?? 0,
              ))
          .toList(),
      topProducts: top
          .map((Map<String, dynamic> p) => (
                name: _s(p['name'] ?? p['productName']) ?? 'Produit',
                sales: _i(p['sales'] ?? p['quantity'] ?? p['salesCount']),
                revenue: _n(p['revenue'] ?? p['totalRevenue']) ?? 0,
              ))
          .toList(),
      recentOrders: recent
          .map((Map<String, dynamic> o) => (
                ref: _s(o['ref'] ?? o['orderNumber'] ?? o['saleNumber']) ?? '',
                client: _s(o['client'] ?? o['customerName']) ??
                    _nestedName(o['student']) ??
                    'Client de passage',
                amount: _n(o['amount'] ?? o['totalAmount']) ?? 0,
                status: _s(o['status']) ?? '',
                time: _s(o['time'] ?? o['createdAt']) ?? '',
              ))
          .toList(),
    );
  }
}

/// Produit — miroir ShopProduct du web (catalogue).
class ShopProduct {
  final String id;
  final String? code;
  final String name;
  final num unitPrice;
  final int stockQty;
  final int minStock;
  final String? categoryName;
  final String? categoryId;
  final String? imageUrl; // base64 dataURL ou URL
  final String? description;
  final bool active;

  const ShopProduct({
    required this.id,
    this.code,
    required this.name,
    required this.unitPrice,
    required this.stockQty,
    required this.minStock,
    this.categoryName,
    this.categoryId,
    this.imageUrl,
    this.description,
    required this.active,
  });

  String get stockLabel {
    if (stockQty <= 0) return 'Rupture';
    if (stockQty <= minStock) return 'Faible : $stockQty';
    return 'En Stock: $stockQty';
  }

  factory ShopProduct.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? cat =
        json['category'] is Map<String, dynamic>
            ? json['category'] as Map<String, dynamic>
            : null;
    final Map<String, dynamic>? stock = json['stock'] is Map<String, dynamic>
        ? json['stock'] as Map<String, dynamic>
        : null;
    return ShopProduct(
      id: _s(json['id']) ?? '',
      code: _s(json['code'] ?? json['sku']),
      name: _s(json['name']) ?? 'Produit',
      unitPrice: _n(json['unitPrice'] ?? json['price']) ?? 0,
      stockQty: _i(stock?['quantity'] ?? json['stock'] ?? json['stockQty']),
      minStock: _i(json['minStock'] ?? 5),
      categoryName: _s(cat?['name'] ?? json['categoryName']),
      categoryId: _s(cat?['id'] ?? json['categoryId']),
      imageUrl: _s(json['imageUrl']),
      description: _s(json['description']),
      active: json['isActive'] == null || _b(json['isActive']),
    );
  }
}

/// Catégorie — miroir ShopCategory du web.
class ShopCategory {
  final String id;
  final String name;
  final int productCount;
  const ShopCategory({required this.id, required this.name, required this.productCount});

  factory ShopCategory.fromJson(Map<String, dynamic> json) => ShopCategory(
        id: _s(json['id']) ?? '',
        name: _s(json['name']) ?? 'Catégorie',
        productCount: _i(json['productCount'] ?? json['_count']?['products']),
      );
}

/// Article d'une vente/commande.
class ShopItem {
  final String productId;
  final String productName;
  final int quantity;
  final num unitPrice;
  final num totalPrice;
  const ShopItem({
    required this.productId,
    this.productName = '',
    required this.quantity,
    required this.unitPrice,
    required this.totalPrice,
  });

  factory ShopItem.fromJson(Map<String, dynamic> json) {
    final dynamic prod = json['product'];
    return ShopItem(
      productId: _s(json['productId'] ?? prod is Map ? prod['id'] : null) ?? '',
      productName: _s(prod is Map ? prod['name'] : null) ?? '',
      quantity: _i(json['quantity']),
      unitPrice: _n(json['unitPrice']) ?? 0,
      totalPrice: _n(json['totalPrice']) ?? 0,
    );
  }
}

/// Vente — miroir ShopSale (Paiements + POS).
class ShopSale {
  final String id;
  final String saleNumber;
  final String customerName;
  final bool isStudent;
  final String paymentMode; // CASH | FEDAPAY | WALLET | CARD | MOBILE_MONEY
  final num totalAmount;
  final String status; // PAID | PENDING
  final String? createdAt;
  final List<ShopItem> items;

  const ShopSale({
    required this.id,
    required this.saleNumber,
    required this.customerName,
    required this.isStudent,
    required this.paymentMode,
    required this.totalAmount,
    required this.status,
    this.createdAt,
    required this.items,
  });

  String get statusLabel => status.toUpperCase() == 'PAID' ? 'Payé' : 'En attente';

  String get paymentLabel {
    switch (paymentMode.toUpperCase()) {
      case 'CASH':
        return 'Espèces';
      case 'FEDAPAY':
        return 'FedaPay';
      case 'WALLET':
        return 'Portefeuille';
      case 'CARD':
        return 'Carte bancaire';
      case 'MOBILE_MONEY':
        return 'Mobile Money';
      default:
        return paymentMode;
    }
  }

  factory ShopSale.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? student =
        json['student'] is Map<String, dynamic>
            ? json['student'] as Map<String, dynamic>
            : null;
    return ShopSale(
      id: _s(json['id']) ?? '',
      saleNumber: _s(json['saleNumber'] ?? json['reference']) ?? '',
      customerName: _s(json['customerName']) ??
          _nestedName(json['student']) ??
          (json['customerType'] == 'STUDENT' ? 'Élève' : 'Client de passage'),
      isStudent: json['customerType'] == 'STUDENT' || student != null,
      paymentMode: (_s(json['paymentMode'] ?? json['method']) ?? 'CASH').toUpperCase(),
      totalAmount: _n(json['totalAmount'] ?? json['amount']) ?? 0,
      status: (_s(json['status']) ?? 'PAID').toUpperCase(),
      createdAt: _s(json['createdAt'] ?? json['saleDate']),
      items: _asMapList(json['items'] ?? json['saleItems'])
          .map(ShopItem.fromJson)
          .toList(),
    );
  }
}

/// Commande — miroir ShopOrder (statuts Prisma ShopOrderStatus).
class ShopOrder {
  final String id;
  final String orderNumber;
  final String customerName;
  final num totalAmount;
  final String status; // PENDING|CONFIRMED|PREPARING|READY|DELIVERED|CANCELLED
  final String? createdAt;
  final List<ShopItem> items;

  const ShopOrder({
    required this.id,
    required this.orderNumber,
    required this.customerName,
    required this.totalAmount,
    required this.status,
    this.createdAt,
    required this.items,
  });

  static const Map<String, String> statusLabels = <String, String>{
    'PENDING': 'En attente',
    'CONFIRMED': 'Confirmée',
    'PREPARING': 'En préparation',
    'READY': 'Prête',
    'DELIVERED': 'Livrée',
    'CANCELLED': 'Annulée',
  };

  String get statusLabel => statusLabels[status] ?? status;

  factory ShopOrder.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? student =
        json['student'] is Map<String, dynamic>
            ? json['student'] as Map<String, dynamic>
            : null;
    return ShopOrder(
      id: _s(json['id']) ?? '',
      orderNumber: _s(json['orderNumber'] ?? json['reference']) ?? '',
      customerName: _s(json['customerName']) ??
          _nestedName(json['student']) ??
          (student != null ? 'Élève' : 'Client de passage'),
      totalAmount: _n(json['totalAmount'] ?? json['amount']) ?? 0,
      status: (_s(json['status']) ?? 'PENDING').toUpperCase(),
      createdAt: _s(json['createdAt']),
      items: _asMapList(json['items'] ?? json['orderItems'])
          .map(ShopItem.fromJson)
          .toList(),
    );
  }
}

/// Stock — miroir ShopStock (quantité par produit).
class ShopStock {
  final String id;
  final String productId;
  final String productName;
  final String? productCode;
  final int quantity;
  final int minStock;
  final num unitPrice;
  final String? updatedAt;

  const ShopStock({
    required this.id,
    required this.productId,
    required this.productName,
    this.productCode,
    required this.quantity,
    required this.minStock,
    required this.unitPrice,
    this.updatedAt,
  });

  String get statusLabel {
    if (quantity <= 0) return 'Rupture';
    if (quantity <= minStock) return 'Alerte';
    return 'OK';
  }

  factory ShopStock.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? prod =
        json['product'] is Map<String, dynamic>
            ? json['product'] as Map<String, dynamic>
            : null;
    return ShopStock(
      id: _s(json['id']) ?? '',
      productId: _s(prod?['id'] ?? json['productId']) ?? '',
      productName: _s(prod?['name'] ?? json['productName']) ?? 'Produit',
      productCode: _s(prod?['code'] ?? json['code']),
      quantity: _i(json['quantity']),
      minStock: _i(prod?['minStock'] ?? json['minStock'] ?? 5),
      unitPrice: _n(prod?['unitPrice']) ?? 0,
      updatedAt: _s(json['updatedAt']),
    );
  }
}

/// Fournisseur — miroir ShopSupplier.
class ShopSupplier {
  final String id;
  final String name;
  final String? category;
  final String? phone;
  final String? email;
  final int orders;
  const ShopSupplier({
    required this.id,
    required this.name,
    this.category,
    this.phone,
    this.email,
    required this.orders,
  });

  factory ShopSupplier.fromJson(Map<String, dynamic> json) => ShopSupplier(
        id: _s(json['id']) ?? '',
        name: _s(json['name']) ?? 'Fournisseur',
        category: _s(json['category'] ?? json['type']),
        phone: _s(json['phone'] ?? json['telephone']),
        email: _s(json['email']),
        orders: _i(json['orders'] ?? json['_count']?['purchaseOrders']),
      );
}

/// Bon de commande — miroir ShopPurchaseOrder.
class ShopPurchaseOrder {
  final String id;
  final String poNumber;
  final String supplierName;
  final num totalAmount;
  final String status; // RECEIVED | IN_TRANSIT | PENDING
  final String? expectedAt;

  const ShopPurchaseOrder({
    required this.id,
    required this.poNumber,
    required this.supplierName,
    required this.totalAmount,
    required this.status,
    this.expectedAt,
  });

  String get statusLabel {
    switch (status.toUpperCase()) {
      case 'RECEIVED':
        return 'Reçu';
      case 'IN_TRANSIT':
        return 'En Transit';
      default:
        return 'En Attente';
    }
  }

  factory ShopPurchaseOrder.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? sup = json['supplier'] is Map<String, dynamic>
        ? json['supplier'] as Map<String, dynamic>
        : null;
    return ShopPurchaseOrder(
      id: _s(json['id']) ?? '',
      poNumber: _s(json['poNumber'] ?? json['reference']) ?? '',
      supplierName: _s(json['supplierName']) ?? _s(sup?['name']) ?? '—',
      totalAmount: _n(json['totalAmount']) ?? 0,
      status: (_s(json['status']) ?? 'PENDING').toUpperCase(),
      expectedAt: _s(json['expectedAt'] ?? json['deliveryDate']),
    );
  }
}

/// Kit scolaire — miroir ShopKit.
class ShopKit {
  final String id;
  final String name;
  final String? description;
  final String? level;
  final num price;
  final List<ShopItem> items;
  final bool promoted;

  const ShopKit({
    required this.id,
    required this.name,
    this.description,
    this.level,
    required this.price,
    required this.items,
    required this.promoted,
  });

  factory ShopKit.fromJson(Map<String, dynamic> json) => ShopKit(
        id: _s(json['id']) ?? '',
        name: _s(json['name']) ?? 'Kit',
        description: _s(json['description']),
        level: _s(json['level'] ?? json['schoolLevel']),
        price: _n(json['price'] ?? json['totalPrice']) ?? 0,
        items: _asMapList(json['items'] ?? json['kitItems'])
            .map(ShopItem.fromJson)
            .toList(),
        promoted: _b(json['promoted'] ?? json['isPromoted']),
      );
}

/// Paramètres boutique — miroir ShopSettings (web : 4 onglets).
class ShopSettings {
  final bool allowPreOrders;
  final bool loyaltyProgram;
  final int loyaltyPointsPer1000;
  final bool allowClientCredit;
  final bool autoPrintReceipt;
  final bool barcodeScannerEnabled;
  final String? receiptHeader;
  final String? receiptFooter;
  final bool lowStockNotifications;
  final bool weeklyInventoryReport;
  final int defaultLowStockThreshold;

  const ShopSettings({
    required this.allowPreOrders,
    required this.loyaltyProgram,
    required this.loyaltyPointsPer1000,
    required this.allowClientCredit,
    required this.autoPrintReceipt,
    required this.barcodeScannerEnabled,
    this.receiptHeader,
    this.receiptFooter,
    required this.lowStockNotifications,
    required this.weeklyInventoryReport,
    required this.defaultLowStockThreshold,
  });

  factory ShopSettings.fromJson(Map<String, dynamic> json) => ShopSettings(
        allowPreOrders: _b(json['allowPreOrders'] ?? true),
        loyaltyProgram: _b(json['loyaltyProgram'] ?? false),
        loyaltyPointsPer1000: _i(json['loyaltyPointsPer1000'] ?? 1),
        allowClientCredit: _b(json['allowClientCredit'] ?? false),
        autoPrintReceipt: _b(json['autoPrintReceipt'] ?? false),
        barcodeScannerEnabled: _b(json['barcodeScannerEnabled'] ?? false),
        receiptHeader: _s(json['receiptHeader']),
        receiptFooter: _s(json['receiptFooter']),
        lowStockNotifications: _b(json['lowStockNotifications'] ?? true),
        weeklyInventoryReport: _b(json['weeklyInventoryReport'] ?? false),
        defaultLowStockThreshold: _i(json['defaultLowStockThreshold'] ?? 10),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'allowPreOrders': allowPreOrders,
        'loyaltyProgram': loyaltyProgram,
        'loyaltyPointsPer1000': loyaltyPointsPer1000,
        'allowClientCredit': allowClientCredit,
        'autoPrintReceipt': autoPrintReceipt,
        'barcodeScannerEnabled': barcodeScannerEnabled,
        'receiptHeader': receiptHeader,
        'receiptFooter': receiptFooter,
        'lowStockNotifications': lowStockNotifications,
        'weeklyInventoryReport': weeklyInventoryReport,
        'defaultLowStockThreshold': defaultLowStockThreshold,
      };
}

// ─── Repository ──────────────────────────────────────────────────────────────

class ShopRepository {
  ShopRepository(this._dio);

  final Dio _dio;

  static const String _base = '/modules-complementaires/shop';

  // ── Stats (fallback /stats — /shop/dashboard n'existe pas, comme le web) ──

  Future<ShopStats?> stats(String academicYearId) async {
    dynamic data = await _get('$_base/stats', academicYearId);
    if (data is Map<String, dynamic>) {
      final dynamic inner = data['data'] ?? data;
      if (inner is Map<String, dynamic>) return ShopStats.fromJson(inner);
    }
    return null;
  }

  // ── Catalogue (produits + catégories) ──

  Future<List<ShopProduct>> products(String academicYearId) async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('$_base/products', academicYearId));
    return rows.map(ShopProduct.fromJson).toList();
  }

  Future<void> createProduct(String academicYearId, Map<String, dynamic> body) async {
    try {
      await _dio.post<dynamic>('$_base/products',
          queryParameters: <String, dynamic>{'academicYearId': academicYearId},
          data: body);
    } catch (_) {}
  }

  Future<void> updateProduct(String id, Map<String, dynamic> body) async {
    try {
      await _dio.put<dynamic>('$_base/products/$id', data: body);
    } catch (_) {}
  }

  Future<void> deleteProduct(String id) async {
    try {
      await _dio.delete<dynamic>('$_base/products/$id');
    } catch (_) {}
  }

  Future<List<ShopCategory>> categories() async {
    // ⚠️ `_get` exige 2 arguments positionnels ; '' → pas d'academicYearId.
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('$_base/categories', ''));
    return rows.map(ShopCategory.fromJson).toList();
  }

  Future<void> createCategory(String name) async {
    try {
      await _dio.post<dynamic>('$_base/categories',
          data: <String, dynamic>{'name': name});
    } catch (_) {}
  }

  Future<void> updateCategory(String id, String name) async {
    try {
      await _dio.put<dynamic>('$_base/categories/$id',
          data: <String, dynamic>{'name': name});
    } catch (_) {}
  }

  Future<void> deleteCategory(String id) async {
    try {
      await _dio.delete<dynamic>('$_base/categories/$id');
    } catch (_) {}
  }

  // ── Ventes (POS) ──

  Future<List<ShopSale>> sales(String academicYearId) async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('$_base/sales', academicYearId));
    return rows.map(ShopSale.fromJson).toList();
  }

  /// POST shop/sales — le backend recalcule subTotal/totalAmount et génère
  /// saleNumber (validation du stock incluse).
  Future<ShopSale?> createSale(
      String academicYearId, Map<String, dynamic> body) async {
    try {
      final Response<dynamic> res = await _dio.post<dynamic>('$_base/sales',
          queryParameters: <String, dynamic>{'academicYearId': academicYearId},
          data: body);
      final dynamic d = res.data;
      final dynamic sale =
          d is Map<String, dynamic> ? (d['sale'] ?? d['data'] ?? d) : null;
      if (sale is Map<String, dynamic>) return ShopSale.fromJson(sale);
      return null;
    } catch (_) {
      return null;
    }
  }

  // ── Commandes ──

  Future<List<ShopOrder>> orders(String academicYearId) async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('$_base/orders', academicYearId));
    return rows.map(ShopOrder.fromJson).toList();
  }

  Future<void> createOrder(String academicYearId, Map<String, dynamic> body) async {
    try {
      await _dio.post<dynamic>('$_base/orders',
          queryParameters: <String, dynamic>{'academicYearId': academicYearId},
          data: body);
    } catch (_) {}
  }

  Future<void> updateOrderStatus(String id, String status) async {
    try {
      await _dio.put<dynamic>('$_base/orders/$id/status',
          data: <String, dynamic>{'status': status});
    } catch (_) {}
  }

  // ── Stocks ──

  Future<List<ShopStock>> stocks(String academicYearId) async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('$_base/stocks', academicYearId));
    return rows.map(ShopStock.fromJson).toList();
  }

  /// PUT shop/stocks {productId, quantity} — même appel que le web.
  Future<void> updateStock(String productId, int quantity) async {
    try {
      await _dio.put<dynamic>('$_base/stocks',
          data: <String, dynamic>{'productId': productId, 'quantity': quantity});
    } catch (_) {}
  }

  // ── Fournisseurs & bons de commande ──

  Future<List<ShopSupplier>> suppliers() async {
    // ⚠️ `_get` exige 2 arguments positionnels ; '' → pas d'academicYearId.
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('$_base/suppliers', ''));
    return rows.map(ShopSupplier.fromJson).toList();
  }

  Future<void> createSupplier(Map<String, dynamic> body) async {
    try {
      await _dio.post<dynamic>('$_base/suppliers', data: body);
    } catch (_) {}
  }

  Future<List<ShopPurchaseOrder>> purchaseOrders(String academicYearId) async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('$_base/purchase-orders', academicYearId));
    return rows.map(ShopPurchaseOrder.fromJson).toList();
  }

  Future<void> createPurchaseOrder(String academicYearId, Map<String, dynamic> body) async {
    try {
      await _dio.post<dynamic>('$_base/purchase-orders',
          queryParameters: <String, dynamic>{'academicYearId': academicYearId},
          data: body);
    } catch (_) {}
  }

  // ── Kits ──

  Future<List<ShopKit>> kits(String academicYearId) async {
    final List<Map<String, dynamic>> rows =
        _asMapList(await _get('$_base/kits', academicYearId));
    return rows.map(ShopKit.fromJson).toList();
  }

  Future<void> createKit(String academicYearId, Map<String, dynamic> body) async {
    try {
      await _dio.post<dynamic>('$_base/kits',
          queryParameters: <String, dynamic>{'academicYearId': academicYearId},
          data: body);
    } catch (_) {}
  }

  // ── Paramètres ──

  Future<ShopSettings?> settings() async {
    // ⚠️ `_get` exige 2 arguments positionnels ; '' → pas d'academicYearId
    // (les réglages shop sont globaux par établissement, comme le web).
    final dynamic data = await _get('$_base/settings', '');
    if (data is Map<String, dynamic>) {
      final dynamic inner = data['data'] ?? data;
      if (inner is Map<String, dynamic>) return ShopSettings.fromJson(inner);
    }
    return null;
  }

  Future<void> updateSettings(ShopSettings settings) async {
    try {
      await _dio.put<dynamic>('$_base/settings', data: settings.toJson());
    } catch (_) {}
  }

  // ── Élèves (association POS — même chaîne que la modale web) ──

  /// GET /finance/student-accounts?exportAll=true — extraction `acc.student`
  /// (identique au web ShopPOS : ~25× plus rapide que /students).
  Future<List<({String id, String name, String? matricule, String? className})>>
      students(String academicYearId) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(
          '/finance/student-accounts',
          queryParameters: <String, dynamic>{
            'academicYearId': academicYearId,
            'exportAll': 'true',
          });
      final dynamic d = res.data;
      final List<dynamic> list = d is List
          ? d
          : d is Map<String, dynamic>
              ? ((d['data'] ?? d['accounts'] ?? const <dynamic>[]) as List<dynamic>)
              : const <dynamic>[];
      return list
          .map((dynamic a) {
            if (a is! Map<String, dynamic>) return null;
            final dynamic st = a['student'];
            if (st is! Map<String, dynamic>) return null;
            final String name =
                '${st['lastName'] ?? ''} ${st['firstName'] ?? ''}'.trim();
            if (name.isEmpty) return null;
            return (
              id: _s(st['id']) ?? '',
              name: name,
              matricule: _s(st['matricule']),
              className: st['class'] is Map
                  ? _s((st['class'] as Map)['name'])
                  : _s(st['className']),
            );
          })
          .whereType<({String id, String name, String? matricule, String? className})>()
          .toList();
    } catch (_) {
      return const <({String id, String name, String? matricule, String? className})>[];
    }
  }

  // ── Renvoi de reçu (Email / Helm Connect) — même endpoint que le web ──

  /// POST shop/sales/:id/resend {channels:['email'|'helm_connect']}.
  /// ⚠️ Parité : le backend répond {success, receiptUrl, channels:…queued} —
  /// envoi effectif non implémenté côté API (identique au web).
  Future<bool> resendReceipt(String saleId, String channel) async {
    try {
      await _dio.post<dynamic>('$_base/sales/$saleId/resend',
          data: <String, dynamic>{'channels': <String>[channel]});
      return true;
    } catch (_) {
      return false;
    }
  }

  // ── Exports PDF RÉELS (mêmes routes Puppeteer que le web) ──

  /// Télécharge un PDF du module et le partage (miroir du téléchargement web
  /// — même fichier, même en-tête école).
  Future<bool> downloadPdf(
    String path,
    String academicYearId,
    String filename,
    String shareText, {
    Map<String, dynamic>? extraQuery,
  }) async {
    try {
      final Response<dynamic> res = await _dio.get<List<int>>(path,
          options: Options(responseType: ResponseType.bytes),
          queryParameters: <String, dynamic>{
            'academicYearId': academicYearId,
            ...?extraQuery,
          });
      final Uint8List bytes = Uint8List.fromList(
          (res.data ?? <int>[]).cast<int>());
      if (bytes.isEmpty) return false;
      final Directory dir = await getTemporaryDirectory();
      final File file = File('${dir.path}/$filename');
      await file.writeAsBytes(bytes);
      await Share.shareXFiles(<XFile>[XFile(file.path)], text: shareText);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Journal des ventes (Dashboard + Paiements) — filtre période optionnel.
  Future<bool> downloadPaymentsHistoryPdf(String academicYearId, String filename,
      {DateTime? start, DateTime? end}) async {
    Map<String, dynamic>? extra;
    if (start != null) {
      extra = <String, dynamic>{
        'startDate': '${start.year}-${start.month.toString().padLeft(2, '0')}-'
            '${start.day.toString().padLeft(2, '0')}',
        if (end != null)
          'endDate': '${end.year}-${end.month.toString().padLeft(2, '0')}-'
              '${end.day.toString().padLeft(2, '0')}',
      };
    }
    return downloadPdf('$_base/payments/history/pdf', academicYearId, filename,
        'Historique des paiements boutique', extraQuery: extra);
  }

  Future<bool> downloadCataloguePdf(String academicYearId, String filename) =>
      downloadPdf('$_base/catalogue/pdf', academicYearId, filename,
          'Catalogue boutique');

  Future<bool> downloadStocksPdf(String academicYearId, String filename) =>
      downloadPdf('$_base/stocks/pdf', academicYearId, filename,
          'Liste des stocks boutique');

  /// Reçu individuel d'une vente (QR de vérification inclus — même PDF que le
  /// bandeau succès du POS web).
  Future<bool> downloadReceiptPdf(String saleId, String filename) async {
    try {
      final Response<dynamic> res = await _dio.get<List<int>>(
          '$_base/sales/$saleId/receipt.pdf',
          options: Options(responseType: ResponseType.bytes));
      final Uint8List bytes = Uint8List.fromList((res.data ?? <int>[]).cast<int>());
      if (bytes.isEmpty) return false;
      final Directory dir = await getTemporaryDirectory();
      final File file = File('${dir.path}/$filename');
      await file.writeAsBytes(bytes);
      await Share.shareXFiles(<XFile>[XFile(file.path)],
          text: 'Reçu de vente Academia Shop');
      return true;
    } catch (_) {
      return false;
    }
  }

  // ── Bas niveau ──

  Future<dynamic> _get(String path, String academicYearId) async {
    try {
      final Response<dynamic> res = await _dio.get<dynamic>(path,
          queryParameters: <String, dynamic>{
            if (academicYearId.isNotEmpty) 'academicYearId': academicYearId,
          });
      return res.data;
    } catch (_) {
      return null;
    }
  }
}

// ─── Format FCFA (miroir formatCurrency du web : toLocaleString fr-FR + FCFA) ─

String shopFcfa(num? v) {
  if (v == null) return '— FCFA';
  final String raw = v.round().toString();
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < raw.length; i++) {
    out.write(raw[i]);
    final int remaining = raw.length - i - 1;
    if (remaining > 0 && remaining % 3 == 0) out.write(' ');
  }
  return '${out} FCFA';
}
