class WhatsAppMessage {
  WhatsAppMessage({
    required this.id,
    required this.kind,
    required this.trigger,
    required this.status,
    required this.createdAt,
    this.orderId,
    this.paymentId,
    this.invoiceId,
    this.error,
    this.toPhone,
    this.documentName,
    this.documentUrl,
    this.sentAt,
  });

  factory WhatsAppMessage.fromJson(Map<String, dynamic> j) {
    return WhatsAppMessage(
      id: (j['id'] ?? '') as String,
      orderId: j['order_id'] as String?,
      paymentId: j['payment_id'] as String?,
      invoiceId: j['invoice_id'] as String?,
      kind: ((j['kind'] ?? '') as String).toLowerCase(),
      trigger: ((j['trigger'] ?? '') as String).toLowerCase(),
      status: ((j['status'] ?? '') as String).toLowerCase(),
      error: j['error'] as String?,
      toPhone: j['to_phone'] as String?,
      documentName: j['document_name'] as String?,
      documentUrl: j['document_url'] as String?,
      createdAt: DateTime.tryParse((j['created_at'] ?? '') as String) ??
          DateTime.now(),
      sentAt: j['sent_at'] == null
          ? null
          : DateTime.tryParse(j['sent_at'] as String),
    );
  }

  final String id;
  final String? orderId;
  final String? paymentId;
  final String? invoiceId;

  /// "receipt", "invoice", or legacy "bill"
  final String kind;

  /// "auto" or "manual"
  final String trigger;

  /// "queued", "sent", "failed", "skipped"
  final String status;

  final String? error;
  final String? toPhone;
  final String? documentName;
  final String? documentUrl;
  final DateTime createdAt;
  final DateTime? sentAt;

  String get kindLabel => switch (kind) {
        'receipt' => 'Receipt',
        'invoice' => 'Invoice',
        'bill' => 'Bill',
        _ => kind,
      };

  String get triggerLabel =>
      trigger == 'auto' ? 'Automatic' : 'Manual';

  String get statusLabel => switch (status) {
        'sent' => 'Sent',
        'queued' => 'Sending…',
        'failed' => 'Failed',
        'skipped' => 'Not Sent',
        _ => status,
      };
}

class OrderWhatsAppHistory {
  const OrderWhatsAppHistory({
    required this.available,
    required this.messages,
    this.unavailableReason,
  });

  factory OrderWhatsAppHistory.fromJson(Map<String, dynamic> j) {
    final rawMessages = j['messages'];
    final messages = rawMessages is List
        ? rawMessages
            .whereType<Map<String, dynamic>>()
            .map(WhatsAppMessage.fromJson)
            .toList()
        : <WhatsAppMessage>[];
    return OrderWhatsAppHistory(
      available: j['available'] == true,
      unavailableReason: j['unavailable_reason'] as String?,
      messages: messages,
    );
  }

  final bool available;
  final String? unavailableReason;

  /// Newest first (as returned by the API).
  final List<WhatsAppMessage> messages;
}
