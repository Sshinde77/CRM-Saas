import '../../../widgets/live_screen.dart';
import '../../../widgets/saved_first.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_text_styles.dart';
import '../../../models/purchase.dart';
import '../../../providers/api_provider.dart';
import 'create_purchase_screen.dart';

/// Purchases from the server, for one supplier or for all of them.
class PurchaseList extends StatefulWidget {
  final String? supplierId;

  /// Shown above the list.
  final Widget? header;

  const PurchaseList({super.key, this.supplierId, this.header});

  @override
  State<PurchaseList> createState() => _PurchaseListState();
}

class _PurchaseListState extends State<PurchaseList>
    with LiveScreen, SavedFirst {
  @override
  bool get visible => true;
  @override
  Future<void> reloadVisible() async => _load();

  List<Purchase>? _items;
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
      view: widget.supplierId ?? '',
      fetch: () => service.fetchPurchases(supplierId: widget.supplierId),
      show: (rows) => _items = rows.map(Purchase.fromJson).toList(),
      loading: (_) {},
      failed: (error) =>
          _error = error == null ? null : 'Unable to load purchases.',
    );
  }

  Future<void> _create() async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CreatePurchaseScreen(supplierId: widget.supplierId),
      ),
    );
    if (created == true && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          ?widget.header,
          FilledButton.icon(
            onPressed: _create,
            icon: const Icon(Icons.add),
            label: const Text('Create Purchase'),
          ),
          const SizedBox(height: 12),
          if (_error != null) ...[
            Text(_error!),
            TextButton(onPressed: _load, child: const Text('Retry')),
          ] else if (items == null)
            const LinearProgressIndicator()
          else if (items.isEmpty)
            const Center(child: Text('No purchases found')),
          for (final item in items ?? const <Purchase>[])
            Card(
              child: ListTile(
                title: Text(
                  item.number.isNotEmpty ? item.number : item.invoiceNumber,
                ),
                subtitle: Text(
                  [
                    item.supplierName,
                    item.date,
                    '${item.itemCount} items',
                    item.status,
                  ].where((part) => part.isNotEmpty).join(' · '),
                ),
                trailing: Text(
                  '₹${item.total.toStringAsFixed(2)}',
                  style: AppTextStyles.bodyStrong,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
