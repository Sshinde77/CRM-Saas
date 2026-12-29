import '../../../widgets/live_screen.dart';
import '../../../widgets/saved_first.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/roles/mobile_access.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../models/admin_collection.dart';
import '../../../models/delivery_attendance_record.dart';
import '../../../models/list_pagination.dart';
import '../../../providers/api_provider.dart';
import '../../../services/api_service.dart';
import '../../../utils/product_image_url.dart';
import '../../../widgets/admin/app_drawer.dart';
import '../../../widgets/image_preview.dart';

/// Company Admin review of field collections: Pending, then Confirm, then
/// Completed.
class AdminCollectionsScreen extends StatefulWidget {
  const AdminCollectionsScreen({super.key});

  @override
  State<AdminCollectionsScreen> createState() => _AdminCollectionsScreenState();
}

class _AdminCollectionsScreenState extends State<AdminCollectionsScreen>
    with LiveScreen, SavedFirst {
  @override
  bool get visible => true;
  @override
  Future<void> reloadVisible() async => _load();

  static const _maxPages = 20;

  List<AdminCollection>? _items;
  String? _error;
  bool _didLoad = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didLoad) {
      _didLoad = true;
      _load();
    }
  }

  Future<void> _load() {
    final service = ApiProviderScope.read(context).service;
    return loadSavedFirst(
      view: 'all',
      fetch: () async {
        final pagination = ListPagination()..pageSize = 100;
        final rows = <Map<String, dynamic>>[];
        try {
          for (var page = 1; page <= _maxPages; page++) {
            pagination.page = page;
            rows.addAll(
              await service.fetchDeliveryCollections(pagination: pagination),
            );
            if (page >= pagination.totalPages) break;
          }
        } finally {
          pagination.dispose();
        }
        return rows;
      },
      show: (rows) => _items = rows.map(AdminCollection.fromJson).toList(),
      loading: (_) {},
      failed: (error) => _error = error == null
          ? null
          : 'Unable to load collections. Check access and retry.',
    );
  }

  Future<void> _open(AdminCollection item) async {
    final confirmed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => AdminCollectionDetailScreen(item: item)),
    );
    if (confirmed == true) await _load();
  }

  Widget _list(bool Function(AdminCollection) include) {
    final items = _items;
    final rows = items?.where(include).toList() ?? const <AdminCollection>[];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          if (_error != null) ...[
            Text(_error!),
            TextButton(onPressed: _load, child: const Text('Retry')),
          ] else if (items == null)
            const LinearProgressIndicator()
          else if (rows.isEmpty)
            const Center(child: Text('No collections here')),
          for (final item in rows)
            Card(
              child: ListTile(
                title: Text(item.customerName),
                subtitle: Text(
                  [
                    item.collectedBy,
                    _when(item.collectedAt),
                    item.statusLabel,
                  ].where((part) => part.isNotEmpty).join(' · '),
                ),
                trailing: Text(
                  '₹${item.amount.toStringAsFixed(2)}',
                  style: AppTextStyles.bodyStrong,
                ),
                onTap: () => _open(item),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!verifiedOwner(ApiProviderScope.of(context).authMe)) {
      return const Scaffold(body: Center(child: Text('Admin access required')));
    }
    final pending = _items?.where((item) => item.isPending).length;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        drawer: const AppDrawer(activeItem: 'Collections'),
        appBar: AppBar(
          title: const Text('Collections'),
          bottom: TabBar(
            tabs: [
              Tab(text: pending == null ? 'Pending' : 'Pending ($pending)'),
              const Tab(text: 'Completed'),
              const Tab(text: 'All'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _list((item) => item.isPending),
            _list((item) => item.isCompleted),
            _list((_) => true),
          ],
        ),
      ),
    );
  }
}

String _when(String value) {
  final date = DateTime.tryParse(value)?.toLocal();
  return date == null
      ? value
      : '${formatAttendanceDate(date)}, ${formatAttendanceTime(date)}';
}

class AdminCollectionDetailScreen extends StatefulWidget {
  final AdminCollection item;

  const AdminCollectionDetailScreen({super.key, required this.item});

  @override
  State<AdminCollectionDetailScreen> createState() =>
      _AdminCollectionDetailState();
}

class _AdminCollectionDetailState extends State<AdminCollectionDetailScreen> {
  bool _busy = false;

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _confirm() async {
    final item = widget.item;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Confirm collection?'),
        content: Text(
          '₹${item.amount.toStringAsFixed(2)} from ${item.customerName} will '
          "be posted to the customer's balance and marked Completed.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ApiProviderScope.read(
        context,
      ).service.confirmDeliveryCollection(item.id);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _message(error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _message('Could not confirm. Refresh before trying again.');
    }
  }

  Widget _attachment(CollectionAttachment attachment, int index) {
    final value = attachment.url;
    final url = normalizeProductImageUrl(value) ?? value;
    final isDocument = RegExp(
      r'\.(pdf|docx?|xlsx?)(\?|$)',
      caseSensitive: false,
    ).hasMatch(url);
    final label = attachment.name.isEmpty
        ? 'Attachment ${index + 1}'
        : attachment.name;
    return Card(
      child: ListTile(
        leading: Icon(
          isDocument ? Icons.description_outlined : Icons.image_outlined,
        ),
        title: Text(label),
        trailing: const Icon(Icons.open_in_new),
        onTap: () async {
          if (!isDocument) {
            await showImagePreview(context, url, title: label);
          } else if (!await launchUrl(
            Uri.parse(url),
            mode: LaunchMode.externalApplication,
          )) {
            if (mounted) _message('Unable to open this attachment.');
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return Scaffold(
      appBar: AppBar(title: const Text('Collection Detail')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final row in [
              ('Customer', item.customerName),
              ('Amount', '₹${item.amount.toStringAsFixed(2)}'),
              ('Payment Mode', item.paymentMode.replaceAll('_', ' ')),
              ('Reference', item.reference),
              ('Notes', item.notes),
              ('Collected By', item.collectedBy),
              ('Collected At', _when(item.collectedAt)),
              ('Status', item.statusLabel),
            ])
              ListTile(
                dense: true,
                title: Text(row.$1),
                subtitle: Text(row.$2.isEmpty ? '—' : row.$2),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                'Attachments',
                style: AppTextStyles.sectionHeading,
              ),
            ),
            if (item.attachments.isEmpty)
              const ListTile(title: Text('No attachments uploaded')),
            for (var i = 0; i < item.attachments.length; i++)
              _attachment(item.attachments[i], i),
          ],
        ),
      ),
      bottomNavigationBar: item.isPending
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton(
                  onPressed: _busy ? null : _confirm,
                  child: const Text('Confirm Collection'),
                ),
              ),
            )
          : null,
    );
  }
}
