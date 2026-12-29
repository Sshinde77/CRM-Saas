import 'package:flutter/material.dart';

import '../../../core/theme/app_text_styles.dart';
import '../../../models/picker_product.dart';
import '../../../services/api_service.dart';
import '../../../widgets/product_variant_picker.dart';

/// "Add New Load" product selection. Pops quantities keyed by [pickerKey].
class AddStockSheet extends StatefulWidget {
  final ApiService service;
  final List<Map<String, dynamic>> productRows;

  const AddStockSheet({
    super.key,
    required this.service,
    required this.productRows,
  });

  @override
  State<AddStockSheet> createState() => _AddStockSheetState();
}

class _AddStockSheetState extends State<AddStockSheet> {
  late final Future<List<PickerProduct>> _products = loadPickerProducts(
    widget.service,
    widget.productRows,
  );
  final Map<String, int> _quantities = {};

  @override
  Widget build(BuildContext context) {
    final hasQuantity = _quantities.values.any((value) => value > 0);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.8,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Add More Stock', style: AppTextStyles.sectionHeading),
              const SizedBox(height: 12),
              Expanded(
                child: FutureBuilder<List<PickerProduct>>(
                  future: _products,
                  builder: (context, snapshot) {
                    final products = snapshot.data;
                    if (products == null) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    return ProductVariantPicker(
                      products: products,
                      quantities: _quantities,
                      requireStock: true,
                      onChanged: (key, quantity) =>
                          setState(() => _quantities[key] = quantity),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: hasQuantity
                      ? () => Navigator.of(context).pop(_quantities)
                      : null,
                  child: const Text('Add Stock'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
