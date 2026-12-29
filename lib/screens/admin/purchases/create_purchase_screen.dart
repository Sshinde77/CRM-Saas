import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_text_styles.dart';
import '../../../models/picker_product.dart';
import '../../../providers/api_provider.dart';
import '../../../services/api_service.dart';
import '../../../widgets/product_variant_picker.dart';

/// Records a purchase. Pops true once the server has saved it.
class CreatePurchaseScreen extends StatefulWidget {
  /// Preselected when opened from a supplier.
  final String? supplierId;

  const CreatePurchaseScreen({super.key, this.supplierId});

  @override
  State<CreatePurchaseScreen> createState() => _CreatePurchaseScreenState();
}

class _Line {
  final String productId;
  final String variantId;
  final String name;
  int quantity;
  double price;

  _Line(this.productId, this.variantId, this.name, this.quantity, this.price);
}

class _CreatePurchaseScreenState extends State<CreatePurchaseScreen> {
  final _invoice = TextEditingController();
  final _notes = TextEditingController();

  List<Map<String, dynamic>>? _suppliers;
  List<PickerProduct> _products = const [];
  final Map<String, _Line> _lines = {};
  String? _supplierId;
  DateTime _date = DateTime.now();
  bool _saving = false;
  bool _didLoad = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didLoad) {
      _didLoad = true;
      _supplierId = widget.supplierId;
      _load();
    }
  }

  @override
  void dispose() {
    _invoice.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final service = ApiProviderScope.read(context).service;
    setState(() => _error = null);
    try {
      final suppliers = await service.fetchSuppliers();
      final products = await loadPickerProducts(
        service,
        await service.fetchProducts(isActive: true),
      );
      if (!mounted) return;
      setState(() {
        _suppliers = suppliers;
        _products = products;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Unable to load suppliers and products.');
    }
  }

  Future<void> _chooseProducts() async {
    final quantities = await Navigator.of(context).push<Map<String, int>>(
      MaterialPageRoute(
        builder: (_) => _SelectProducts(
          products: _products,
          quantities: {
            for (final entry in _lines.entries) entry.key: entry.value.quantity,
          },
        ),
      ),
    );
    if (quantities == null || !mounted) return;
    setState(() {
      for (final product in _products) {
        if (product.variants.isEmpty) {
          _apply(quantities, product, null);
        }
        for (final variant in product.variants) {
          _apply(quantities, product, variant);
        }
      }
    });
  }

  void _apply(
    Map<String, int> quantities,
    PickerProduct product,
    PickerVariant? variant,
  ) {
    final key = pickerKey(product.id, variant?.id ?? '');
    final quantity = quantities[key] ?? 0;
    if (quantity <= 0) {
      _lines.remove(key);
      return;
    }
    final existing = _lines[key];
    if (existing != null) {
      existing.quantity = quantity;
      return;
    }
    _lines[key] = _Line(
      product.id,
      variant?.id ?? '',
      variant == null ? product.name : '${product.name} - ${variant.name}',
      quantity,
      variant?.price ?? product.price,
    );
  }

  double get _total => _lines.values.fold(
    0,
    (sum, line) => sum + line.quantity * line.price,
  );

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _save() async {
    final supplierId = _supplierId;
    if (supplierId == null) return _message('Select a supplier.');
    if (_invoice.text.trim().isEmpty) {
      return _message('Enter the invoice number.');
    }
    if (_lines.isEmpty) return _message('Add at least one product.');
    setState(() => _saving = true);
    try {
      final date = _date.toUtc().toIso8601String();
      await ApiProviderScope.read(context).service.createPurchase({
        'supplier_id': supplierId,
        'invoice_number': _invoice.text.trim(),
        'invoice_date': date,
        'purchase_date': date,
        if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
        'items': [
          for (final line in _lines.values)
            {
              'product_id': line.productId,
              if (line.variantId.isNotEmpty) 'variant_id': line.variantId,
              'quantity': line.quantity,
              'purchase_price': line.price,
            },
        ],
      });
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      _message(error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      _message('Could not confirm the save. Check Purchases before retrying.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final suppliers = _suppliers;
    return Scaffold(
      appBar: AppBar(title: const Text('Create Purchase')),
      body: SafeArea(
        child: suppliers == null
            ? Center(
                child: _error == null
                    ? const CircularProgressIndicator()
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!),
                          TextButton(
                            onPressed: _load,
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
              )
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  DropdownButtonFormField<String>(
                    initialValue:
                        suppliers.any((row) => '${row['id']}' == _supplierId)
                        ? _supplierId
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Supplier *'),
                    items: [
                      for (final row in suppliers)
                        DropdownMenuItem(
                          value: '${row['id']}',
                          child: Text('${row['name']}'),
                        ),
                    ],
                    onChanged: (value) => _supplierId = value,
                  ),
                  TextField(
                    controller: _invoice,
                    decoration: const InputDecoration(
                      labelText: 'Invoice Number *',
                    ),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Invoice Date'),
                    subtitle: Text(_date.toIso8601String().substring(0, 10)),
                    trailing: const Icon(Icons.calendar_month),
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _date,
                        firstDate: DateTime(2000),
                        lastDate: DateTime.now(),
                      );
                      if (picked != null && mounted) {
                        setState(() => _date = picked);
                      }
                    },
                  ),
                  const Text('Items', style: AppTextStyles.sectionHeading),
                  for (final entry in _lines.entries)
                    _lineRow(entry.key, entry.value),
                  OutlinedButton.icon(
                    onPressed: _chooseProducts,
                    icon: const Icon(Icons.add),
                    label: const Text('Select Products'),
                  ),
                  TextField(
                    controller: _notes,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Notes'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Total: ₹${_total.toStringAsFixed(2)}',
                    style: AppTextStyles.sectionHeading,
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? 'Saving...' : 'Save Purchase'),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _lineRow(String key, _Line line) {
    return Card(
      key: ValueKey(key),
      child: ListTile(
        title: Text(line.name),
        subtitle: Text('Quantity: ${line.quantity}'),
        trailing: SizedBox(
          width: 100,
          child: TextFormField(
            initialValue: line.price == 0 ? '' : '${line.price}',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
            decoration: const InputDecoration(labelText: 'Unit price'),
            onChanged: (value) =>
                setState(() => line.price = double.tryParse(value) ?? 0),
          ),
        ),
      ),
    );
  }
}

class _SelectProducts extends StatefulWidget {
  final List<PickerProduct> products;
  final Map<String, int> quantities;

  const _SelectProducts({required this.products, required this.quantities});

  @override
  State<_SelectProducts> createState() => _SelectProductsState();
}

class _SelectProductsState extends State<_SelectProducts> {
  late final Map<String, int> _quantities = {...widget.quantities};

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Select Products')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Expanded(
                child: ProductVariantPicker(
                  products: widget.products,
                  quantities: _quantities,
                  onChanged: (key, quantity) => _quantities[key] = quantity,
                ),
              ),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(_quantities),
                  child: const Text('Done'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
