import 'end_of_day_return_models.dart' show closureApprovalStatus;
typedef FieldRow = Map<String, dynamic>;

String fieldText(FieldRow row, List<String> keys, {String fallback = '—'}) {
  for (final key in keys) {
    final v = row[key];
    if (v is String && v.trim().isNotEmpty) return v.trim();
    if (v is num) return v.toString();
  }
  return fallback;
}

String fieldName(FieldRow row) {
  for (final k in ['customer', 'lead', 'supplier']) {
    final item = row[k];
    if (item is FieldRow) {
      final n = fieldText(item, [
        'business_name',
        'name',
        'company_name',
        'contact_name',
      ]);
      if (n != '—') return n;
    }
  }
  return fieldText(row, [
    'customer_name',
    'lead_name',
    'business_name',
    'supplier_name',
    'contact_name',
    'title',
    'purpose',
  ]);
}

bool fieldDone(FieldRow r) => [
  'completed',
  'closed',
  'done',
].contains(fieldText(r, ['status', 'visit_status']).toLowerCase());
String workId(FieldRow row, bool visit) =>
    fieldText(row, ['id', visit ? 'visit_id' : 'follow_up_id'], fallback: '');
String safeWorkId(String s) {
  if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(s))
    throw const FormatException('Missing record identifier');
  return s;
}

FieldRow visitRequest(
  String kind,
  String id,
  String purpose,
  String notes,
  String outcome,
) {
  if (!['customer', 'lead'].contains(kind) || purpose.trim().isEmpty)
    throw const FormatException(
      'Select a customer or lead and enter the purpose.',
    );
  return {
    '${kind}_id': safeWorkId(id),
    'visit_type': kind,
    'purpose': purpose.trim(),
    'notes': notes.trim(),
    'outcome': outcome.trim(),
    'status': 'in_progress',
  };
}

FieldRow taskRequest(
  String id,
  String title,
  String note,
  DateTime date,
  int hour,
  int minute,
  String priority,
) {
  if (title.trim().isEmpty ||
      hour < 0 ||
      hour > 23 ||
      minute < 0 ||
      minute > 59)
    throw const FormatException();
  String pad(int x) => x.toString().padLeft(2, '0');
  return {
    'lead_id': safeWorkId(id),
    'title': title.trim(),
    'description': note.trim(),
    'due_date': '${date.year}-${pad(date.month)}-${pad(date.day)}',
    'due_time': '${pad(hour)}:${pad(minute)}',
    'priority': priority,
  };
}

Future<List<FieldRow>> readActivity(
  bool visits,
  Future<dynamic> Function(Map<String, String>) fetch,
) async {
  final result = <FieldRow>[];
  final seen = <String>{};
  for (int page = 1; page <= 100; page++) {
    final raw = await fetch(
      visits
          ? {'page': '$page', 'page_size': '100'}
          : {'offset': '${result.length}', 'limit': '100'},
    );
    final envelope = raw is FieldRow ? raw : <String, dynamic>{};
    final data = envelope['data'] ?? raw;
    final meta = data is FieldRow ? data : envelope;
    final rows = data is List
        ? data
        : meta['items'] ??
              meta[visits ? 'visits' : 'follow_ups'] ??
              meta['results'] ??
              meta['records'];
    if (rows is! List) throw const FormatException('Unexpected list response');
    final p = meta['pagination'] ?? envelope['pagination'] ?? meta;
    int? read(String key) =>
        int.tryParse('${(p is Map ? p[key] : null) ?? envelope[key]}');
    final total = read('total'), pages = read('total_pages');
    if (rows.isEmpty) {
      if (total != null && result.length < total)
        throw const FormatException('Incomplete response');
      return result;
    }
    for (final row in rows) {
      if (row is! FieldRow || !seen.add(safeWorkId(workId(row, visits))))
        throw const FormatException('Invalid or repeated record');
      result.add(row);
    }
    if (total != null && result.length >= total) return result;
    if (visits && pages != null && page >= pages) return result;
    if (total == null && pages == null && (visits || rows.length < 100))
      return result;
  }
  throw const FormatException('Too many records');
}

String metricValue(FieldRow summary, String key) {
  final n = num.tryParse('${summary[key]}');
  if (n == null || !n.isFinite) return 'Unavailable';
  return key == 'sales_amount' ? '₹${n.toStringAsFixed(2)}' : n.toString();
}

bool stockBlocksCheckout(FieldRow? row) {
  if (row == null) return false;
  for (final key in ['session', 'vehicle_stock', 'vehicleStock']) {
    if (row.containsKey(key)) {
      final nested = row[key];
      if (nested == null) return false;
      if (nested is FieldRow) return stockBlocksCheckout(nested);
    }
  }
  // Submitted loads wait on an Admin/Accountant, not on the partner.
  if (closureApprovalStatus(Map<String, dynamic>.from(row)) == 'pending') {
    return false;
  }
  final status = fieldText(row, [
    'status',
    'session_status',
    'sessionStatus',
  ]).toLowerCase();
  if ([
    'active',
    'open',
    'loaded',
    'in_progress',
    'reconciled',
    'dispatched',
  ].contains(status))
    return true;
  if ([
    'closed',
    'completed',
    'returned',
    'cancelled',
    'canceled',
  ].contains(status))
    return false;
  throw const FormatException('Unknown stock state');
}

String collectionFeedback(FieldRow response) {
  final state = fieldText(response, [
    'collection_status',
    'status',
    'reconciliation_status',
  ]).toLowerCase();
  if (['completed', 'reconciled', 'approved'].contains(state))
    return 'Payment completed.';
  if ([
    'collected',
    'recorded',
    'awaiting_approval',
    'pending_approval',
    'pending',
    'submitted',
    'awaiting_reconciliation',
  ].contains(state))
    return 'Payment collected. Check Completed for final confirmation.';
  return 'Check the collection status before collecting again.';
}

class ClosingAttempt {
  String? _session;
  Map<String, double>? _counts;
  String? _notes;
  bool get reconciled => _session != null;
  void reset() {
    _session = null;
    _counts = null;
    _notes = null;
  }

  void remember(String id, Map<String, double> counts, String notes) {
    _session = id;
    _counts = Map.unmodifiable(counts);
    _notes = notes;
  }

  bool canRetry(String id, Map<String, double> counts, String notes) =>
      _session == id &&
      _notes == notes &&
      _counts?.length == counts.length &&
      counts.entries.every((e) => _counts?[e.key] == e.value);
}

bool alreadyAssigned(FieldRow response, String expected) {
  if (expected.trim().isEmpty) return false;
  final payload = response['data'] ?? response;
  if (payload is! FieldRow) return false;
  final order = payload['order'] ?? payload;
  if (order is! FieldRow) return false;
  final delivery = order['delivery'];
  final assigned =
      order['assigned_delivery_partner_id'] ??
      (delivery is FieldRow ? delivery['delivery_partner_id'] : null);
  final state = fieldText(delivery is FieldRow ? delivery : order, [
    'delivery_status',
    'fulfilment_status',
    'status',
  ]).toLowerCase();
  return assigned?.toString() == expected &&
      [
        'assigned',
        'loaded',
        'dispatched',
        'in_transit',
        'delivered',
      ].contains(state);
}
