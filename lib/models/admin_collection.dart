/// A field collection as the Company Admin reviews it
/// (`GET /deliveries/collections`).
/// One proof on a collection: payment proof, delivery photo or signature.
class CollectionAttachment {
  final String url;

  /// The server's label; empty on a backend that sends none.
  final String name;

  const CollectionAttachment(this.url, [this.name = '']);
}

class AdminCollection {
  final String id;
  final String customerName;
  final String collectedBy;
  final String paymentMode;
  final String reference;
  final String notes;
  final String collectedAt;
  final String status;
  final double amount;
  final List<CollectionAttachment> attachments;

  const AdminCollection({
    required this.id,
    required this.customerName,
    required this.collectedBy,
    required this.paymentMode,
    required this.reference,
    required this.notes,
    required this.collectedAt,
    required this.status,
    required this.amount,
    required this.attachments,
  });

  /// Not yet confirmed: the money has not reached the customer's balance.
  bool get isPending => !isCompleted && !isVoided;
  bool get isCompleted =>
      status == 'reconciled' || status == 'completed' || status == 'approved';
  bool get isVoided => status == 'voided';

  String get statusLabel => isVoided
      ? 'Voided'
      : isCompleted
      ? 'Completed'
      : 'Pending';

  factory AdminCollection.fromJson(Map<String, dynamic> json) {
    String text(List<String> keys, {String? parent}) {
      for (final key in keys) {
        final value = json[key]?.toString().trim() ?? '';
        if (value.isNotEmpty) return value;
      }
      final nested = parent == null ? null : json[parent];
      return nested is Map ? nested['name']?.toString().trim() ?? '' : '';
    }

    return AdminCollection(
      id: text(const ['id', 'collection_id']),
      customerName: text(const ['customer_name'], parent: 'customer'),
      collectedBy: text(const [
        'recorded_by_name',
        'collected_by_name',
        'delivery_partner_name',
      ], parent: 'delivery_partner'),
      paymentMode: text(const ['payment_mode', 'payment_method', 'mode']),
      reference: text(const ['reference', 'transaction_reference']),
      notes: text(const ['notes', 'note']),
      collectedAt: text(const ['collected_at', 'recorded_at', 'created_at']),
      status: text(const [
        'collection_status',
        'reconciliation_status',
        'status',
        'state',
      ]).toLowerCase(),
      amount:
          double.tryParse(
            '${json['amount'] ?? json['amount_collected'] ?? 0}',
          ) ??
          0,
      attachments: _attachments(json),
    );
  }

  /// Every uploaded proof. `attachments[]` entries that carry a `kind` are
  /// the complete list; otherwise the older single-proof fields are read too.
  static List<CollectionAttachment> _attachments(Map<String, dynamic> json) {
    final found = <String, CollectionAttachment>{};
    void add(Object? value) {
      if (value is List) {
        value.forEach(add);
        return;
      }
      final map = value is Map ? value : null;
      final url =
          '${(map == null ? value : map['url'] ?? map['file_url'] ?? map['file_id']) ?? ''}'
              .trim();
      if (url.isEmpty) return;
      found.putIfAbsent(
        url,
        () => CollectionAttachment(url, '${map?['name'] ?? ''}'.trim()),
      );
    }

    final listed = json['attachments'];
    if (listed is List &&
        listed.any((entry) => entry is Map && entry['kind'] != null)) {
      add(listed);
      return found.values.toList();
    }
    for (final key in const [
      'payment_proof_url',
      'proof_url',
      'payment_proof',
      'proof_file_id',
      'payment_proof_file_id',
      'screenshot_url',
      'attachments',
      'attachment_urls',
      'documents',
    ]) {
      add(json[key]);
    }
    return found.values.toList();
  }
}
