import 'customer_activity_models.dart';
import 'customer_model.dart';

/// Response of `GET /customers/{customer_id}/overview`: everything the delivery
/// and sales Customer Details screen shows, in one call.
class CustomerOverview {
  final CustomerModel customer;
  final double totalBilled;
  final double outstanding;
  final int totalOrders;
  final List<CustomerOverviewOrder> orders;
  final List<CustomerPaymentRecord> payments;
  final List<CustomerPendingInvoice> pendingInvoices;
  final double pendingTotal;
  final List<CustomerVisitRecord> visits;
  final List<CustomerDocument> documents;

  const CustomerOverview({
    required this.customer,
    required this.totalBilled,
    required this.outstanding,
    required this.totalOrders,
    this.orders = const [],
    this.payments = const [],
    this.pendingInvoices = const [],
    this.pendingTotal = 0,
    this.visits = const [],
    this.documents = const [],
  });

  factory CustomerOverview.fromJson(Map<String, dynamic> json) {
    final summary = _map(json['summary']);
    final pending = _map(json['pending_payments']);
    final orders = _rows(
      json['orders'],
    ).map(CustomerOverviewOrder.fromJson).toList();
    return CustomerOverview(
      customer: CustomerModel.fromJson(_map(json['customer'])),
      totalBilled: _number(summary['total_billed']),
      outstanding: _number(summary['outstanding']),
      totalOrders: (summary['total_orders'] as num?)?.toInt() ?? orders.length,
      orders: orders,
      payments: _rows(
        json['payments'],
      ).map(CustomerPaymentRecord.fromJson).toList(),
      pendingInvoices: _rows(
        pending['items'],
      ).map(CustomerPendingInvoice.fromJson).toList(),
      pendingTotal: _number(_map(pending['summary'])['total_outstanding']),
      visits: _rows(
        _map(json['visits'])['items'],
      ).map(CustomerVisitRecord.fromJson).toList(),
      documents: _rows(
        json['documents'],
      ).map(CustomerDocument.fromJson).toList(),
    );
  }
}

class CustomerOverviewOrder extends CustomerOrderRecord {
  final double paidAmount;
  final double balance;
  final String paymentStatus;
  final String fulfilmentMethod;
  final String? deliveryId;
  final String? deliveryNumber;
  final String? deliveryPartnerId;

  CustomerOverviewOrder.fromRecord(
    CustomerOrderRecord record, {
    this.paidAmount = 0,
    this.balance = 0,
    this.paymentStatus = '-',
    this.fulfilmentMethod = '-',
    this.deliveryId,
    this.deliveryNumber,
    this.deliveryPartnerId,
  }) : super(
         id: record.id,
         orderNumber: record.orderNumber,
         date: record.date,
         status: record.status,
         fulfillment: record.fulfillment,
         total: record.total,
       );

  factory CustomerOverviewOrder.fromJson(Map<String, dynamic> json) =>
      CustomerOverviewOrder.fromRecord(
        CustomerOrderRecord.fromJson(json),
        paidAmount: _number(json['paid_amount']),
        balance: _number(json['balance']),
        paymentStatus: _text(json['payment_status']) ?? '-',
        fulfilmentMethod: _text(json['fulfilment_method']) ?? '-',
        deliveryId: _text(json['delivery_id']),
        deliveryNumber: _text(json['delivery_number']),
        deliveryPartnerId: _text(json['delivery_partner_id']),
      );
}

class CustomerPendingInvoice {
  final String invoiceNumber;
  final DateTime? invoiceDate;
  final DateTime? dueDate;
  final double total;
  final double outstanding;
  final bool isOverdue;
  final String paymentStatus;

  const CustomerPendingInvoice({
    required this.invoiceNumber,
    required this.invoiceDate,
    required this.dueDate,
    required this.total,
    required this.outstanding,
    required this.isOverdue,
    required this.paymentStatus,
  });

  factory CustomerPendingInvoice.fromJson(Map<String, dynamic> json) =>
      CustomerPendingInvoice(
        invoiceNumber: _text(json['invoice_number']) ?? '-',
        invoiceDate: DateTime.tryParse(_text(json['invoice_date']) ?? ''),
        dueDate: DateTime.tryParse(_text(json['due_date']) ?? ''),
        total: _number(json['total']),
        outstanding: _number(json['outstanding']),
        isOverdue: json['is_overdue'] == true,
        paymentStatus: _text(json['payment_status']) ?? '-',
      );
}

Map<String, dynamic> _map(Object? value) =>
    value is Map<String, dynamic> ? value : const {};

Iterable<Map<String, dynamic>> _rows(Object? value) =>
    value is List ? value.whereType<Map<String, dynamic>>() : const [];

double _number(Object? value) => value is num
    ? value.toDouble()
    : double.tryParse(value?.toString() ?? '') ?? 0;

String? _text(Object? value) {
  final text = value?.toString().trim();
  return text == null || text.isEmpty ? null : text;
}
