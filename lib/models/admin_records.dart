typedef RecordMap = Map<String, dynamic>;

class AdminRows {
  final List<RecordMap> items;
  final int pages;
  final bool server;
  AdminRows(this.items, this.pages, this.server);
  factory AdminRows.parse(dynamic raw, String path, int page) {
    final root = raw is RecordMap ? raw : <String, dynamic>{};
    dynamic payload =
        root['data'] ?? root['dashboard'] ?? root['admin_dashboard'] ?? raw;
    final meta = payload is RecordMap ? payload : <String, dynamic>{};
    final paging =
        meta['pagination'] ??
        root['pagination'] ??
        (meta.containsKey('page') ? meta : root);
    final report = path.startsWith('/reports/');
    final activity = path == '/dashboard/admin';
    dynamic list = payload;
    if (payload is RecordMap) {
      list = activity
          ? payload['recent_activity'] ?? payload['recent_activities']
          : payload['items'] ??
                payload['records'] ??
                payload['rows'] ??
                payload['results'] ??
                payload[path.substring(1).replaceAll('-', '_')];
      if (report && list == null) {
        list = payload.values.whereType<List>().firstOrNull;
        if (list == null && payload.isNotEmpty)
          list = [payload['summary'] ?? payload];
      }
    }
    if (list is! List || list.any((v) => v is! RecordMap))
      throw const FormatException('Unsupported response');
    final items = list.cast<RecordMap>();
    int? count(String k) => paging is Map ? int.tryParse('${paging[k]}') : null;
    final total = count('total'), size = count('page_size') ?? 25;
    final pages =
        count('total_pages') ??
        (total != null && size > 0 ? (total / size).ceil() : null);
    if (pages != null && count('page') != null && count('page') != page)
      throw const FormatException('Unexpected page');
    return AdminRows(
      items,
      pages == null || pages < 1 ? 1 : pages,
      pages != null,
    );
  }
}

String labelFor(String key) => key.replaceAll('_', ' ').replaceAll('-', ' ');
const displayKeys = [
  'invoice_number',
  'delivery_number',
  'return_number',
  'order_number',
  'customer_name',
  'business_name',
  'employee_name',
  'user_name',
  'full_name',
  'name',
  'title',
  'category',
  'action',
  'description',
  'date',
  'attendance_date',
  'office_check_in',
  'departure',
  'return_to_office',
  'final_check_out',
  'check_in',
  'check_out',
  'delivery_partner_name',
  'scheduled_date',
  'delivery_date',
  'expense_date',
  'invoice_date',
  'due_date',
  'created_at',
  'status',
  'payment_status',
  'amount',
  'total_amount',
  'total',
  'grand_total',
  'outstanding_amount',
  'balance_due',
  'payment_mode',
  'workspace',
  'data_scope',
  'is_default',
  'quantity',
  'product_name',
  'supplier_name',
  'submitted_by_name',
  'reference_number',
  'message',
  'type',
  'value',
  'count',
  'net_amount',
  'tax_amount',
  'gst_amount',
  'sales',
  'profit',
  'loss',
  'revenue',
  'expenses',
];
Map<String, String> visibleFields(RecordMap row) {
  final out = <String, String>{};
  for (final key in displayKeys) {
    final value = row[key];
    if ((value is String || value is num || value is bool) &&
        value.toString().trim().isNotEmpty)
      out[key] = value.toString();
  }
  for (final key in [
    'customer',
    'employee',
    'user',
    'delivery_partner',
    'supplier',
  ]) {
    final nested = row[key];
    if (nested is Map && nested['name'] is String)
      out['${key}_name'] = nested['name'];
  }
  if (row['permissions'] is Map) {
    for (final entry in (row['permissions'] as Map).entries) {
      final actions = entry.value;
      if (actions is Map) {
        final enabled = actions.keys
            .where((k) => actions[k] == true)
            .join(', ');
        if (enabled.isNotEmpty) out['${entry.key} access'] = enabled;
      }
    }
  }
  return out;
}

String attendanceCsv(List<RecordMap> records) {
  const keys = [
    'employee_name',
    'user_name',
    'name',
    'date',
    'attendance_date',
    'office_check_in',
    'check_in',
    'departure',
    'return_to_office',
    'final_check_out',
    'check_out',
    'status',
  ];
  String cell(String s) {
    final clean = s
        .replaceAll(RegExp(r'[\x00-\x1f]'), ' ')
        .replaceAll('"', '""');
    final prefix = RegExp(r'^\s*[=+@-]').hasMatch(clean) ? "'" : '';
    return '"$prefix$clean"';
  }

  return [
    keys.join(','),
    for (final fields in records.map(visibleFields))
      keys.map((k) => cell(fields[k] ?? '')).join(','),
  ].join('\r\n');
}

/// Copy the server's existing workspace matrix without inventing permissions.
Map<String, Map<String, bool>> roleTemplate(RecordMap source) {
  final matrix = source['permissions'];
  if (matrix is! RecordMap ||
      matrix.isEmpty ||
      source['workspace'] is! String ||
      (source['workspace'] as String).trim().isEmpty)
    throw const FormatException();
  final out = <String, Map<String, bool>>{};
  for (final entry in matrix.entries) {
    final actions = entry.value;
    if (actions is! RecordMap || actions.values.any((v) => v is! bool))
      throw const FormatException();
    out[entry.key] = Map<String, bool>.from(actions);
  }
  return out;
}
