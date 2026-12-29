/// A purchase as listed by `GET /purchases`.
class Purchase {
  final String number;
  final String invoiceNumber;
  final String supplierName;
  final String status;
  final String date;
  final double total;
  final int itemCount;

  const Purchase({
    required this.number,
    required this.invoiceNumber,
    required this.supplierName,
    required this.status,
    required this.date,
    required this.total,
    required this.itemCount,
  });

  factory Purchase.fromJson(Map<String, dynamic> json) {
    String text(String key) => json[key]?.toString().trim() ?? '';
    final supplier = json['supplier'];
    final items = json['items'] is List ? json['items'] as List : const [];
    var itemTotal = 0.0;
    for (final item in items.whereType<Map>()) {
      itemTotal +=
          (double.tryParse('${item['quantity']}') ?? 0) *
          (double.tryParse('${item['purchase_price']}') ?? 0);
    }
    return Purchase(
      number: text('purchase_number'),
      invoiceNumber: text('invoice_number'),
      supplierName: supplier is Map
          ? supplier['name']?.toString() ?? ''
          : text('supplier_name'),
      status: text('status').isEmpty ? 'draft' : text('status'),
      date: text('invoice_date').split('T').first,
      total: double.tryParse(text('total')) ?? itemTotal,
      itemCount: items.length,
    );
  }
}
