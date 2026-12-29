import 'package:flutter/material.dart';

import '../purchases/purchase_list.dart';

/// Supplier details with their purchases, and Create Purchase with the
/// supplier already chosen.
class SupplierDetailScreen extends StatelessWidget {
  /// The row from `GET /suppliers`.
  final Map<String, dynamic> supplier;

  const SupplierDetailScreen({super.key, required this.supplier});

  @override
  Widget build(BuildContext context) {
    String text(String key) => supplier[key]?.toString().trim() ?? '';
    final details = [
      ('Contact Person', text('contact_person')),
      ('Phone', text('phone')),
      ('Email', text('email')),
      ('City', text('city')),
      ('GST Number', text('gst_number')),
      ('Total Purchases', text('total_purchases')),
      ('Outstanding Payable', text('outstanding_payable')),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(text('name'))),
      body: SafeArea(
        child: PurchaseList(
          supplierId: text('id'),
          header: Card(
            margin: const EdgeInsets.only(bottom: 16),
            child: Column(
              children: [
                for (final (label, value) in details)
                  if (value.isNotEmpty)
                    ListTile(
                      dense: true,
                      title: Text(label),
                      trailing: Text(value),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
