import 'dart:typed_data';

import 'roles/new_workspace_role.dart';

import 'package:flutter/material.dart';

import '../../models/admin_records.dart';
import '../../providers/api_provider.dart';
import '../../core/roles/mobile_access.dart';

import 'package:share_plus/share_plus.dart';

import 'dart:convert';

import '../../widgets/admin/app_drawer.dart';
import '../../utils/pdf_helper.dart';

class AdminRecordsScreen extends StatefulWidget {
  final String title, path;
  const AdminRecordsScreen(this.title, this.path, {super.key});
  @override
  State<AdminRecordsScreen> createState() => _AdminRecordsState();
}

class _AdminRecordsState extends State<AdminRecordsScreen> {
  static const reports = [
    'sales',
    'purchase',
    'expense',
    'customer-outstanding',
    'supplier-outstanding',
    'payment-collection',
    'cash-collection',
    'gst-summary',
    'profit-loss',
    'daily-transaction',
    'sales-return',
    'purchase-return',
  ];
  final search = TextEditingController();
  String report = reports.first;
  String get path =>
      widget.path == '/reports' ? '/reports/$report' : widget.path;
  bool get attendance => path == '/attendance';
  bool get dated => attendance || widget.path == '/reports';
  late DateTimeRange range;
  int page = 1, seq = 0;
  bool busy = false, action = false;
  String? error;
  AdminRows? data;
  bool allowed(ApiProvider p) => verifiedOwner(p.authMe);
  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    range = DateTimeRange(
      start: attendance ? now : DateTime(now.year, now.month),
      end: now,
    );
    load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  String date(DateTime d) => d.toIso8601String().substring(0, 10);
  Future<void> load({int target = 1}) async {
    final request = ++seq;
    final provider = ApiProviderScope.read(context);
    setState(() {
      busy = true;
      error = null;
      data = null;
      page = target;
      search.clear();
    });
    try {
      if (!allowed(provider)) throw StateError('Not authorized');
      final response = await provider.service.adminRead(path, {
        if (dated) ...{
          'date_from': date(range.start),
          'date_to': date(range.end),
        },
        if (const [
          '/attendance',
          '/deliveries',
          '/expenses',
        ].contains(path)) ...{
          'page': '$target',
          'page_size': '25',
        },
      });
      if (!mounted || request != seq) return;
      data = AdminRows.parse(response, path, target);
    } catch (e) {
      if (!mounted || request != seq) return;
      error = e is FormatException
          ? 'The server did not return a supported record list.'
          : 'Unable to load this view. Check access and connection.';
    } finally {
      if (mounted && request == seq)
        setState(() {
          busy = false;
        });
    }
  }

  Future<void> choose() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
      initialDateRange: range,
    );
    if (picked == null || !mounted) return;
    if (picked.duration.inDays > 92) {
      message('Choose a range of 93 days or less.');
      return;
    }
    range = picked;
    await load();
  }

  void message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  Future<void> perform(
    String label,
    Future<void> Function(ApiProvider) run,
  ) async {
    if (action) return;
    final provider = ApiProviderScope.read(context);
    setState(() {
      action = true;
    });
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(label),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (ok == true && mounted && allowed(provider)) await run(provider);
    } catch (_) {
      if (mounted)
        message('Could not confirm the result. Refresh before trying again.');
    } finally {
      if (mounted)
        setState(() {
          action = false;
        });
    }
  }

  Widget clock(bool start) => OutlinedButton(
    onPressed: action || busy
        ? null
        : () => perform(
            start ? 'Check yourself in now?' : 'Check yourself out now?',
            (p) async {
              await p.service.checkInAttendance(
                start ? 'office_check_in' : 'final_check_out',
              );
              if (!mounted) return;
              message('Attendance recorded.');
              final now = DateTime.now();
              range = DateTimeRange(start: now, end: now);
              await load();
            },
          ),
    child: Text(start ? 'Check in' : 'Check out'),
  );
  Widget card(RecordMap row) {
    final values = visibleFields(row);
    final id = row['id']?.toString() ?? '';
    if (values.isEmpty)
      return const ListTile(title: Text('Record format unavailable'));
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        title: Text(values.values.first),
        subtitle: Text(
          values.entries
              .skip(1)
              .take(3)
              .map((e) => '${labelFor(e.key)} · ${e.value}')
              .join('\n'),
        ),
        children: [
          for (final e in values.entries)
            ListTile(
              dense: true,
              title: Text(labelFor(e.key)),
              subtitle: SelectableText(e.value),
            ),
          if (path == '/roles')
            TextButton(
              onPressed: () async {
                try {
                  roleTemplate(row);
                } on FormatException {
                  message(
                    'The server must provide a complete workspace and permission matrix.',
                  );
                  return;
                }
                final saved = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(builder: (_) => NewWorkspaceRole(row)),
                );
                if (saved == true && mounted) {
                  message('Role created.');
                  await load();
                }
              },
              child: const Text('Create limited role from template'),
            ),
          if ((path == '/invoices' || path == '/deliveries') &&
              RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id))
            TextButton.icon(
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: Text(
                path == '/invoices' ? 'Open invoice' : 'Open challan',
              ),
              onPressed: action
                  ? null
                  : () => perform('Open this document in a PDF viewer?', (
                      p,
                    ) async {
                      final bytes = path == '/invoices'
                          ? await p.service.downloadInvoicePdf(id)
                          : await p.service.downloadDeliveryChallan(id);
                      if (!mounted ||
                          !allowed(p) ||
                          bytes.length < 5 ||
                          String.fromCharCodes(bytes.take(5)) != '%PDF-')
                        throw const FormatException();
                      await openPdfBytes(
                        Uint8List.fromList(bytes),
                        'document-${DateTime.now().microsecondsSinceEpoch}.pdf',
                      );
                    }),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!allowed(ApiProviderScope.of(context)))
      return const Scaffold(body: Center(child: Text('Admin access required')));
    final q = search.text.toLowerCase().trim();
    final filtered = (data?.items ?? <RecordMap>[])
        .where(
          (row) =>
              q.isEmpty ||
              visibleFields(row).values.any((s) => s.toLowerCase().contains(q)),
        )
        .toList();
    final server = data?.server ?? false;
    final pages = server
        ? data!.pages
        : (filtered.isEmpty ? 1 : (filtered.length / 25).ceil());
    final rows = server
        ? filtered
        : filtered.skip((page - 1) * 25).take(25).toList();
    void go(int n) {
      if (server) {
        load(target: n);
      } else {
        setState(() {
          page = n;
        });
      }
    }

    return Scaffold(
      drawer: AppDrawer(activeItem: widget.title),
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (attendance && rows.isNotEmpty)
            IconButton(
              tooltip: 'Share displayed attendance page',
              icon: const Icon(Icons.ios_share),
              onPressed: action || busy
                  ? null
                  : () => perform(
                      'Share the ${rows.length} attendance records on this page? Choose an authorised recipient only.',
                      (p) async {
                        final box = context.findRenderObject() as RenderBox;
                        final bytes = Uint8List.fromList(
                          utf8.encode(attendanceCsv(rows)),
                        );
                        await Share.shareXFiles(
                          [
                            XFile.fromData(
                              bytes,
                              mimeType: 'text/csv',
                              name: 'attendance.csv',
                            ),
                          ],
                          fileNameOverrides: ['attendance.csv'],
                          sharePositionOrigin:
                              box.localToGlobal(Offset.zero) & box.size,
                        );
                      },
                    ),
            ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: busy || action
                ? null
                : () => load(target: server ? page : 1),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => load(),
          child: ListView(
            padding: const EdgeInsets.all(16),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (widget.path == '/reports')
                DropdownButton<String>(
                  value: report,
                  isExpanded: true,
                  items: [
                    for (final r in reports)
                      DropdownMenuItem(
                        value: r,
                        child: Text(labelFor(r).toUpperCase()),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      report = v;
                      load();
                    }
                  },
                ),
              if (path == '/dashboard/admin')
                const Text(
                  'Recent dashboard activity only. This is not a complete audit trail.',
                ),
              if (dated)
                OutlinedButton.icon(
                  onPressed: action ? null : choose,
                  icon: const Icon(Icons.calendar_month),
                  label: Text('${date(range.start)} – ${date(range.end)}'),
                ),
              if (attendance)
                Wrap(spacing: 8, children: [clock(true), clock(false)]),
              if (busy || action) const LinearProgressIndicator(),
              if (error != null) ...[
                Text(error!),
                TextButton(onPressed: () => load(), child: const Text('Retry')),
              ],
              if (data != null) ...[
                TextField(
                  controller: search,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: server ? 'Search this page' : 'Search records',
                  ),
                  onChanged: (_) => setState(() {
                    if (!server) page = 1;
                  }),
                ),
                const SizedBox(height: 12),
                if (rows.isEmpty)
                  const Center(child: Text('No matching records')),
                ...rows.map(card),
                if (pages > 1)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: 'Previous',
                        onPressed: page > 1 ? () => go(page - 1) : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Text('$page / $pages'),
                      IconButton(
                        tooltip: 'Next',
                        onPressed: page < pages ? () => go(page + 1) : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
