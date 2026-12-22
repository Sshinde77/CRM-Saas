import 'delivery_schedule.dart';
import '../utils/product_image_url.dart';

class DeliveryDetail {
  final String id;
  final String deliveryNumber;
  final String orderNumber;
  final String customerName;
  final String customerContactName;
  final String customerPhone;
  final String customerEmail;
  final String customerProfileImageUrl;
  final String partnerName;
  final String partnerPhone;
  final String partnerEmail;
  final String status;
  final String internalStatus;
  final bool partialDelivery;
  final String vehicleNumber;
  final String vehicleType;
  final String capacity;
  final String warehouseName;
  final String deliveryAddress;
  final DateTime? scheduledDate;
  final DateTime? dispatchedAt;
  final DateTime? confirmedAt;
  final double previousPendingBalance;
  final bool hasAmountDue;
  final double amountDue;
  final String failureReason;
  final List<DeliveryDetailItem> items;
  final String notes;
  final List<String> podPhotos;
  final String deliveryProofUrl;
  final String paymentProofUrl;
  final String signatureUrl;
  final String paymentMethod;
  final double paidAmount;

  const DeliveryDetail({
    required this.id,
    required this.deliveryNumber,
    required this.orderNumber,
    required this.customerName,
    this.customerContactName = '',
    required this.customerPhone,
    required this.customerEmail,
    required this.customerProfileImageUrl,
    required this.partnerName,
    required this.partnerPhone,
    required this.partnerEmail,
    required this.status,
    this.internalStatus = '',
    required this.partialDelivery,
    required this.vehicleNumber,
    required this.vehicleType,
    required this.capacity,
    required this.warehouseName,
    required this.deliveryAddress,
    required this.scheduledDate,
    required this.dispatchedAt,
    required this.confirmedAt,
    required this.previousPendingBalance,
    this.hasAmountDue = true,
    required this.amountDue,
    required this.failureReason,
    required this.items,
    required this.notes,
    required this.podPhotos,
    required this.deliveryProofUrl,
    required this.paymentProofUrl,
    required this.signatureUrl,
    this.paymentMethod = '',
    this.paidAmount = 0,
  });

  factory DeliveryDetail.fromJson(Map<String, dynamic> json) {
    final data =
        _map(json['delivery']) ??
        _map(json['data']) ??
        _map(json['item']) ??
        _map(json['result']) ??
        json;
    final order =
        _firstMap(data, const ['order', 'order_details', 'orderDetails']) ??
        const {};
    final customer =
        _firstMap(data, const [
          'customer',
          'customer_details',
          'customerDetails',
          'customer_info',
          'customerInfo',
          'customer_data',
          'customerData',
        ]) ??
        _firstMap(order, const [
          'customer',
          'customer_details',
          'customerDetails',
          'customer_info',
          'customerInfo',
          'customer_data',
          'customerData',
        ]) ??
        const {};
    final partner =
        _map(data['delivery_partner']) ??
        _map(data['deliveryPartner']) ??
        _map(data['partner']) ??
        const {};
    final vehicle = _map(data['vehicle']) ?? const {};
    final warehouse = _map(data['warehouse']) ?? const {};
    final items =
        _list(data['delivery_items'] ?? data['items'] ?? data['order_items'])
            .map(_map)
            .whereType<Map<String, dynamic>>()
            .map(DeliveryDetailItem.fromJson)
            .toList();

    return DeliveryDetail(
      id: _text(data, const ['id', 'delivery_id', '_id']),
      deliveryNumber: _text(data, const [
        'delivery_number',
        'deliveryNumber',
        'deliveryNo',
        'number',
      ], fallback: 'DLV-NEW'),
      orderNumber: _text(
        data,
        const ['order_number', 'orderNumber'],
        fallback: _text(order, const [
          'order_number',
          'orderNumber',
          'number',
        ], fallback: 'ORD-NEW'),
      ),
      customerName: _firstText([
        _text(data, const [
          'customer_name',
          'customerName',
          'customer_business_name',
          'customerBusinessName',
        ]),
        _text(customer, const [
          'business_name',
          'businessName',
          'company_name',
          'companyName',
          'display_name',
          'displayName',
          'customer_name',
          'customerName',
          'name',
          'full_name',
          'fullName',
          'contact_person',
          'contactPerson',
        ]),
        _text(order, const [
          'customer_name',
          'customerName',
          'customer_business_name',
          'customerBusinessName',
        ]),
        _text(data, const ['customer_id', 'customerId']),
        _text(order, const ['customer_id', 'customerId']),
        'Customer',
      ]),
      customerContactName: _firstText([
        _text(customer, const [
          'contact_person',
          'contactPerson',
          'full_name',
          'fullName',
          'name',
        ]),
        _text(order, const ['contact_person', 'contactPerson']),
      ]),
      customerPhone: _text(
        data,
        const [
          'customer_phone',
          'customerPhone',
          'phone',
          'phone_number',
          'mobile',
          'mobile_number',
          'contact_number',
          'contactNumber',
        ],
        fallback: _firstText([
          _text(customer, const [
            'phone',
            'phone_number',
            'mobile',
            'mobile_number',
            'contact_number',
            'contactNumber',
          ]),
          _text(order, const [
            'customer_phone',
            'customerPhone',
            'phone',
            'mobile',
            'contact_number',
            'contactNumber',
          ]),
        ]),
      ),
      customerEmail: _text(
        data,
        const ['customer_email', 'customerEmail', 'email'],
        fallback: _firstText([
          _text(customer, const ['email', 'email_address', 'emailAddress']),
          _text(order, const ['customer_email', 'customerEmail', 'email']),
        ]),
      ),
      customerProfileImageUrl:
          normalizeProductImageUrl(
            _text(
              data,
              const [
                'customer_profile_image_url',
                'customerProfileImageUrl',
                'customer_profile_photo',
                'customerProfilePhoto',
                'profile_photo',
                'profilePhoto',
                'profile_image_url',
                'profileImageUrl',
                'profile_image_id',
                'profileImageId',
              ],
              fallback: _text(customer, const [
                'profile_photo',
                'profilePhoto',
                'profile_image_url',
                'profileImageUrl',
                'profile_image_id',
                'profileImageId',
                'avatar',
                'image',
              ]),
            ),
          ) ??
          '',
      partnerName: _text(
        data,
        const ['delivery_partner_name', 'deliveryPartnerName'],
        fallback: _text(partner, const [
          'name',
          'full_name',
        ], fallback: 'Delivery Partner'),
      ),
      partnerPhone: _text(data, const [
        'delivery_partner_phone',
        'deliveryPartnerPhone',
      ], fallback: _text(partner, const ['phone', 'mobile', 'contact_number'])),
      partnerEmail: _text(data, const [
        'delivery_partner_email',
        'deliveryPartnerEmail',
      ], fallback: _text(partner, const ['email'])),
      status: _normalize(
        _text(data, const ['status', 'delivery_status'], fallback: 'planned'),
      ),
      internalStatus: _normalize(
        _text(
          data,
          const ['internal_status', 'internalStatus'],
          fallback: _text(data, const [
            'status',
            'delivery_status',
          ], fallback: 'planned'),
        ),
      ),
      partialDelivery:
          _bool(data['partial_delivery'] ?? data['partialDelivery']) ||
          _normalize(_text(data, const ['status'])) == 'partially_delivered',
      vehicleNumber: _text(
        data,
        const ['vehicle_number', 'vehicleNumber'],
        fallback: _text(vehicle, const [
          'vehicle_number',
          'number',
          'registration_number',
        ]),
      ),
      vehicleType: _text(data, const [
        'vehicle_type',
        'vehicleType',
      ], fallback: _text(vehicle, const ['type', 'vehicle_type', 'name'])),
      capacity: _text(data, const [
        'capacity',
      ], fallback: _text(vehicle, const ['capacity', 'load_capacity'])),
      warehouseName: _text(data, const [
        'warehouse_name',
        'warehouseName',
      ], fallback: _text(warehouse, const ['name'])),
      deliveryAddress: _text(
        data,
        const [
          'delivery_address',
          'deliveryAddress',
          'shipping_address',
          'shippingAddress',
          'address',
        ],
        fallback: _firstText([
          _text(order, const [
            'delivery_address',
            'deliveryAddress',
            'shipping_address',
            'shippingAddress',
            'address',
          ]),
          _text(customer, const [
            'delivery_address',
            'deliveryAddress',
            'shipping_address',
            'shippingAddress',
            'billing_address',
            'billingAddress',
            'address',
          ]),
        ]),
      ),
      scheduledDate: deliveryScheduledDate(data),
      dispatchedAt: _date(_text(data, const ['dispatched_at', 'dispatchedAt'])),
      confirmedAt: _date(
        _text(data, const ['confirmed_at', 'confirmedAt', 'delivered_at']),
      ),
      previousPendingBalance: _number(
        data['previous_pending_balance'] ?? data['previousPendingBalance'],
      ),
      hasAmountDue:
          (data['amount_due'] ??
              data['amountDue'] ??
              data['due_amount'] ??
              order['amount_due']) !=
          null,
      amountDue: _number(
        data['amount_due'] ??
            data['amountDue'] ??
            data['due_amount'] ??
            order['amount_due'],
      ),
      failureReason: _text(data, const [
        'failure_reason',
        'failureReason',
        'reject_reason',
        'rejection_reason',
      ]),
      items: items,
      notes: _text(data, const ['notes', 'delivery_notes']),
      podPhotos: _list(
        data['pod_photo_file_ids'] ??
            data['podPhotos'] ??
            data['pod_photos'] ??
            data['proof_photos'],
      ).map((e) => e.toString()).where((e) => e.trim().isNotEmpty).toList(),
      deliveryProofUrl: _text(data, const [
        'delivery_proof_url',
        'deliveryProofUrl',
      ]),
      paymentProofUrl: _text(data, const [
        'payment_proof_url',
        'paymentProofUrl',
      ]),
      signatureUrl: _text(data, const [
        'signature_url',
        'signatureUrl',
        'signature',
      ]),
      paymentMethod: _text(data, const [
        'payment_method',
        'paymentMethod',
        'payment_type',
        'paymentType',
      ]),
      paidAmount: _number(
        data['paid_amount'] ??
            data['paidAmount'] ??
            data['payment_amount'] ??
            data['paymentAmount'],
      ),
    );
  }

  DeliveryTotals get totals {
    return DeliveryTotals(
      planned: items.fold<int>(0, (sum, item) => sum + item.planned),
      picked: items.fold<int>(0, (sum, item) => sum + item.picked),
      loaded: items.fold<int>(0, (sum, item) => sum + item.loaded),
      delivered: items.fold<int>(0, (sum, item) => sum + item.delivered),
      pending: items.fold<int>(0, (sum, item) => sum + item.pending),
    );
  }

  bool get canConfirm =>
      status == 'in_transit' || status == 'partially_delivered';
}

class DeliveryDetailItem {
  final String id;
  final String productId;
  final String productName;
  final String variant;
  final String sku;
  final String imageUrl;
  final int planned;
  final int picked;
  final int loaded;
  final int delivered;
  final int pending;
  final double unitPrice;
  final double discountPercent;
  final double taxRate;
  final double amount;
  final String batch;
  final String expiry;

  const DeliveryDetailItem({
    required this.id,
    required this.productId,
    required this.productName,
    required this.variant,
    this.sku = '',
    required this.imageUrl,
    required this.planned,
    required this.picked,
    required this.loaded,
    required this.delivered,
    required this.pending,
    this.unitPrice = 0,
    this.discountPercent = 0,
    this.taxRate = 0,
    this.amount = 0,
    required this.batch,
    required this.expiry,
  });

  /// Unit price adjusted for discount and tax — the effective per-unit cost.
  double get effectiveUnitPrice =>
      unitPrice * (1 - discountPercent / 100) * (1 + taxRate / 100);

  factory DeliveryDetailItem.fromJson(Map<String, dynamic> json) {
    final product = _map(json['product']) ?? const {};
    final variantMap = _map(json['variant']) ?? const {};
    final planned = _int(
      json['planned'] ?? json['planned_quantity'] ?? json['quantity'],
    );
    final delivered = _int(json['delivered'] ?? json['delivered_quantity']);
    // Prefer the locked order price from the delivery line; fall back to the
    // catalogue product price only when the line does not carry a price at all.
    final unitPrice = _number(
      json['unit_price'] ?? json['unitPrice'] ?? product['price'],
    );
    final discountPercent = _number(
      json['discount_percent'] ?? json['discountPercent'],
    );
    final taxRate = _number(json['tax_rate'] ?? json['taxRate']);
    final amount = _number(
      json['amount'] ??
          json['line_total'] ??
          json['lineTotal'] ??
          json['total'],
    );
    final effectiveUp =
        unitPrice * (1 - discountPercent / 100) * (1 + taxRate / 100);
    return DeliveryDetailItem(
      id: _text(json, const ['id', 'delivery_item_id', '_id']),
      productId: _text(json, const [
        'product_id',
        'productId',
      ], fallback: _text(product, const ['id', '_id'])),
      productName: _text(json, const [
        'product_name',
        'productName',
        'name',
      ], fallback: _text(product, const ['name'], fallback: 'Product')),
      variant: _text(json, const [
        'variant_name',
        'variantName',
        'variant',
      ], fallback: _text(variantMap, const ['name', 'title'])),
      sku: _text(json, const ['sku', 'variant_sku', 'variantSku']),
      imageUrl: productImageUrlFromJson(json) ?? '',
      planned: planned,
      picked: _int(
        json['picked'] ?? json['picked_quantity'],
        fallback: planned,
      ),
      loaded: _int(
        json['loaded'] ?? json['loaded_quantity'],
        fallback: planned,
      ),
      delivered: delivered,
      pending: _int(
        json['pending'] ?? json['pending_quantity'],
        fallback: mathMax(0, planned - delivered),
      ),
      unitPrice: unitPrice,
      discountPercent: discountPercent,
      taxRate: taxRate,
      // Use backend line_total when present; otherwise derive from delivered qty.
      amount: amount > 0 ? amount : effectiveUp * delivered,
      batch: _text(json, const ['batch', 'batch_number', 'batchNumber']),
      expiry: _text(json, const ['expiry', 'expiry_date', 'expiryDate']),
    );
  }
}

class DeliveryTotals {
  final int planned;
  final int picked;
  final int loaded;
  final int delivered;
  final int pending;

  const DeliveryTotals({
    required this.planned,
    required this.picked,
    required this.loaded,
    required this.delivered,
    required this.pending,
  });
}

class DeliveryCapacity {
  final String deliveryId;
  final double deliveredValue;
  final double orderDeliveredValue;
  final double paidAmount;
  final double appAmountDue;
  final Map<String, DeliveryItemCapacity> itemsById;

  const DeliveryCapacity({
    required this.deliveryId,
    required this.deliveredValue,
    required this.orderDeliveredValue,
    required this.paidAmount,
    required this.appAmountDue,
    required this.itemsById,
  });

  factory DeliveryCapacity.fromJson(Map<String, dynamic> json) {
    final items = <String, DeliveryItemCapacity>{};
    for (final raw in _list(json['items'])) {
      final map = _map(raw);
      if (map == null) continue;
      final item = DeliveryItemCapacity.fromJson(map);
      if (item.deliveryItemId.isNotEmpty) items[item.deliveryItemId] = item;
    }
    return DeliveryCapacity(
      deliveryId: _text(json, const ['delivery_id', 'deliveryId']),
      deliveredValue: _number(json['delivered_value']),
      orderDeliveredValue: _number(json['order_delivered_value']),
      paidAmount: _number(json['paid_amount']),
      appAmountDue: _number(json['app_amount_due']),
      itemsById: items,
    );
  }
}

class DeliveryItemCapacity {
  final String deliveryItemId;
  final int ownRemaining;
  final int transferableSurplus;
  final int maxAllowedDelivery;
  final String blockedReason;

  const DeliveryItemCapacity({
    required this.deliveryItemId,
    required this.ownRemaining,
    required this.transferableSurplus,
    required this.maxAllowedDelivery,
    required this.blockedReason,
  });

  factory DeliveryItemCapacity.fromJson(Map<String, dynamic> json) {
    return DeliveryItemCapacity(
      deliveryItemId: _text(json, const ['delivery_item_id', 'deliveryItemId']),
      ownRemaining: _int(json['own_remaining']),
      transferableSurplus: _int(json['transferable_surplus']),
      maxAllowedDelivery: _int(json['max_allowed_delivery']),
      blockedReason: _text(json, const [
        'redistribution_blocked_reason',
        'redistributionBlockedReason',
      ]),
    );
  }
}

Map<String, dynamic>? _map(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

Map<String, dynamic>? _firstMap(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = _map(json[key]);
    if (value != null) return value;
  }
  return null;
}

List<dynamic> _list(dynamic value) => value is List ? value : const [];

String _text(
  Map<String, dynamic> json,
  List<String> keys, {
  String fallback = '',
}) {
  for (final key in keys) {
    final value = json[key];
    if (value == null) continue;
    final text = value.toString().trim();
    if (text.isNotEmpty) return text;
  }
  return fallback;
}

String _firstText(List<String> values, {String fallback = ''}) {
  for (final value in values) {
    final text = value.trim();
    if (text.isNotEmpty) return text;
  }
  return fallback;
}

double _number(dynamic value) {
  if (value is num) return value.toDouble();
  final text = (value?.toString() ?? '')
      .replaceAll(',', '')
      .replaceAll('Rs.', '')
      .trim();
  return double.tryParse(text) ?? 0;
}

int _int(dynamic value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.round();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

bool _bool(dynamic value) {
  if (value is bool) return value;
  final text = value?.toString().trim().toLowerCase();
  return text == 'true' || text == '1' || text == 'yes';
}

DateTime? _date(String value) {
  if (value.trim().isEmpty) return null;
  return DateTime.tryParse(value)?.toLocal();
}

String _normalize(String value) {
  return value.trim().toLowerCase().replaceAll('-', '_').replaceAll(' ', '_');
}

int mathMax(int a, int b) => a > b ? a : b;
