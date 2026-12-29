class EndOfDaySession {
  final String id;
  final String deliveryPartnerId;
  final String vehicleNumber;
  final String vehicleType;
  final String status;

  /// `draft | pending | confirmed` from the server; empty on older backends.
  final String loadStatus;

  /// `pending | approved | rejected` for the closure request, else empty.
  final String approvalStatus;
  final String rejectionReason;
  final List<EndOfDayStockItem> items;

  const EndOfDaySession({
    required this.id,
    required this.deliveryPartnerId,
    required this.vehicleNumber,
    required this.vehicleType,
    required this.status,
    required this.items,
    this.loadStatus = '',
    this.approvalStatus = '',
    this.rejectionReason = '',
  });

  bool get isPendingApproval => approvalStatus == 'pending';
  bool get isRejected => approvalStatus == 'rejected';

  factory EndOfDaySession.fromJson(Map<String, dynamic> json) {
    final nested = _readMap(json, const [
      'session',
      'vehicle_stock',
      'vehicleStock',
    ]);
    final source = nested.isEmpty
        ? json
        : <String, dynamic>{...json, ...nested};
    final vehicle = _readMap(source, const ['vehicle']);
    final items = _readList(source, const [
      'items',
      'stock_items',
      'stockItems',
      'loaded_items',
      'loadedItems',
      'products',
    ]);

    return EndOfDaySession(
      id: _readString(source, const ['id', '_id', 'session_id', 'sessionId']),
      deliveryPartnerId: _readString(source, const [
        'delivery_partner_id',
        'deliveryPartnerId',
        'partner_id',
      ]),
      vehicleNumber: _firstNonEmpty([
        _readString(source, const ['vehicle_number', 'vehicleNumber']),
        _readString(vehicle, const [
          'number',
          'vehicle_number',
          'vehicleNumber',
        ]),
      ]),
      vehicleType: _firstNonEmpty([
        _readString(source, const ['vehicle_type', 'vehicleType']),
        _readString(vehicle, const ['type', 'model', 'vehicle_type']),
      ]),
      status: _readString(source, const [
        'status',
        'session_status',
        'sessionStatus',
      ]),
      loadStatus: _readString(source, const [
        'load_status',
        'loadStatus',
      ]).toLowerCase(),
      items: items.map(EndOfDayStockItem.fromJson).toList(),
      approvalStatus: closureApprovalStatus(source),
      rejectionReason: _readString(source, const [
        'rejection_reason',
        'rejectionReason',
      ]),
    );
  }

  EndOfDaySession copyWithItems(List<EndOfDayStockItem> nextItems) {
    return EndOfDaySession(
      id: id,
      deliveryPartnerId: deliveryPartnerId,
      vehicleNumber: vehicleNumber,
      vehicleType: vehicleType,
      status: status,
      loadStatus: loadStatus,
      approvalStatus: approvalStatus,
      rejectionReason: rejectionReason,
      items: nextItems,
    );
  }
}

/// Reads the closure approval state from a session. Empty on a backend that
/// does not send one.
String closureApprovalStatus(Map<String, dynamic> json) {
  final value = _readString(json, const [
    'approval_status',
    'approvalStatus',
    'closure_status',
  ]).toLowerCase();
  final status = _readString(json, const ['status']).toLowerCase();
  if (value == 'pending' ||
      value == 'pending_approval' ||
      status == 'pending_approval') {
    return 'pending';
  }
  return value == 'approved' || value == 'rejected' ? value : '';
}

/// One product line of a closure request, as the approver checks it.
class ClosureLine {
  final String productName;
  final double? returned;
  final double? remaining;

  /// Kept on the vehicle for deliveries still open. Null on older submissions.
  final double? held;
  final double? expected;

  /// Stays on the vehicle after approval.
  final double? leftOnVehicle;

  const ClosureLine({
    required this.productName,
    this.returned,
    this.remaining,
    this.held,
    this.expected,
    this.leftOnVehicle,
  });

  static List<ClosureLine> fromSession(Map<String, dynamic> session) {
    final closure = session['closure'];
    final rows = closure is Map ? closure['items'] : null;
    if (rows is! List) return const [];
    return [
      for (final row in rows.whereType<Map<String, dynamic>>())
        ClosureLine(
          productName: _readString(row, const ['product_name', 'name']),
          returned: _readNullableDouble(row, const ['returned_qty']),
          remaining: _readNullableDouble(row, const ['remaining_qty']),
          held: _readNullableDouble(row, const [
            'held_for_open_deliveries_qty',
          ]),
          expected: _readNullableDouble(row, const ['expected_return_qty']),
          leftOnVehicle: _readNullableDouble(row, const [
            'left_on_vehicle_qty',
          ]),
        ),
    ];
  }
}

class EndOfDayStockItem {
  final String id;
  final String productId;
  final String variantId;
  final String productName;
  final String imageUrl;
  final double loadedQuantity;
  final double extraQuantity;
  final double deliveredQuantity;
  final double returnedQuantity;
  final double expectedClosingQuantity;

  /// Stock kept on the vehicle for open deliveries. Zero when the server does
  /// not say, and then only the server can work it out.
  final double heldQuantity;

  const EndOfDayStockItem({
    required this.id,
    required this.productId,
    required this.variantId,
    required this.productName,
    required this.imageUrl,
    required this.loadedQuantity,
    required this.extraQuantity,
    required this.deliveredQuantity,
    required this.returnedQuantity,
    required this.expectedClosingQuantity,
    this.heldQuantity = 0,
  });

  factory EndOfDayStockItem.fromJson(Map<String, dynamic> json) {
    final product = _readMap(json, const ['product']);
    final productId = _firstNonEmpty([
      _readString(json, const ['product_id', 'productId']),
      _readString(product, const ['id', '_id', 'product_id', 'productId']),
    ]);
    final variantId = _firstNonEmpty([
      _readString(json, const ['variant_id', 'variantId', 'variant']),
      _readString(product, const ['variant_id', 'variantId']),
    ]);
    final productName = _firstNonEmpty([
      _readString(json, const ['product_name', 'productName', 'name']),
      _readString(product, const ['name', 'product_name', 'productName']),
    ]);
    final id = _firstNonEmpty([
      _readString(json, const [
        'id',
        '_id',
        'loading_item_id',
        'loadingItemId',
      ]),
      productId,
      variantId,
      productName,
    ]);
    final loaded = _readDouble(json, const [
      'loaded_quantity',
      'loadedQuantity',
      'loaded_qty',
      'loaded',
      'quantity',
    ]);
    final delivered = _readDouble(json, const [
      'delivered_quantity',
      'deliveredQuantity',
      'delivered_qty',
      'delivered',
      'sold_quantity',
      'soldQuantity',
    ]);
    final extra = _readDouble(json, const [
      'extra_quantity',
      'extraQuantity',
      'extra_qty',
      'extra',
    ]);
    final returned = _readDouble(json, const [
      'returned_quantity',
      'returnedQuantity',
      'returned_qty',
      'returned',
    ]);
    final expected =
        _readNullableDouble(json, const [
          'expected_closing_quantity',
          'expectedClosingQuantity',
          'expected_closing_qty',
          'remaining_quantity',
          'remainingQuantity',
          'remaining',
        ]) ??
        (loaded + extra - delivered - returned);

    return EndOfDayStockItem(
      id: id,
      productId: productId,
      variantId: variantId,
      productName: productName,
      imageUrl: _firstNonEmpty([
        _readString(json, const ['image', 'image_url', 'imageUrl', 'photo']),
        _readString(product, const ['image', 'image_url', 'imageUrl', 'photo']),
      ]),
      loadedQuantity: loaded,
      extraQuantity: extra,
      deliveredQuantity: delivered,
      returnedQuantity: returned,
      expectedClosingQuantity: expected < 0 ? 0 : expected,
      heldQuantity:
          _readNullableDouble(json, const ['held_for_open_deliveries_qty']) ??
          0,
    );
  }

  /// The pre-filled return: what is left, less what open deliveries need.
  double get suggestedReturn {
    final value = returnableQuantity - heldQuantity;
    return value < 0 ? 0 : value;
  }

  /// Loaded + extra - delivered: what should still come back.
  double get returnableQuantity => expectedClosingQuantity + returnedQuantity;

  EndOfDayStockItem copyWithReturn(double returned) {
    final expected =
        loadedQuantity + extraQuantity - deliveredQuantity - returned;
    return EndOfDayStockItem(
      id: id,
      productId: productId,
      variantId: variantId,
      productName: productName,
      imageUrl: imageUrl,
      loadedQuantity: loadedQuantity,
      extraQuantity: extraQuantity,
      deliveredQuantity: deliveredQuantity,
      returnedQuantity: returned,
      expectedClosingQuantity: expected < 0 ? 0 : expected,
      heldQuantity: heldQuantity,
    );
  }
}

class ReconciliationLine {
  final EndOfDayStockItem item;
  final double expected;
  final double physical;

  const ReconciliationLine({
    required this.item,
    required this.expected,
    required this.physical,
  });

  double get variance => physical - expected;
}

Map<String, dynamic> _readMap(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is Map<String, dynamic>) return value;
  }
  return const {};
}

List<Map<String, dynamic>> _readList(
  Map<String, dynamic> json,
  List<String> keys,
) {
  for (final key in keys) {
    final value = json[key];
    if (value is List) return value.whereType<Map<String, dynamic>>().toList();
  }
  return const [];
}

String _readString(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value == null) continue;
    final text = value.toString().trim();
    if (text.isNotEmpty) return text;
  }
  return '';
}

String _firstNonEmpty(List<String> values) {
  for (final value in values) {
    final text = value.trim();
    if (text.isNotEmpty) return text;
  }
  return '';
}

double _readDouble(Map<String, dynamic> json, List<String> keys) {
  return _readNullableDouble(json, keys) ?? 0;
}

double? _readNullableDouble(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is num) return value.toDouble();
    if (value is String) {
      final parsed = double.tryParse(value.replaceAll(',', '').trim());
      if (parsed != null) return parsed;
    }
  }
  return null;
}
