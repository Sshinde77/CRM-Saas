import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/app_colors.dart';
import '../core/theme/app_text_styles.dart';
import '../models/picker_product.dart';
import '../services/api_service.dart';
import 'product_image.dart';

/// Every active product, with variants filled in where the list omits them.
Future<List<PickerProduct>> loadPickerProducts(
  ApiService service,
  List<Map<String, dynamic>> rows,
) async {
  final products = rows.map(PickerProduct.fromJson).toList();
  for (var i = 0; i < products.length; i += 4) {
    await Future.wait([
      for (var j = i; j < i + 4 && j < products.length; j++)
        if (products[j].needsVariantDetail)
          service
              .productForOrder(products[j].id)
              .then((detail) {
                products[j] = PickerProduct.fromJson(detail);
              })
              .catchError((_) {}),
    ]);
  }
  return products
      .where((product) => product.id.isNotEmpty && product.name.isNotEmpty)
      .toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// Search, category chips, then each product with its variants nested below,
/// every line with its stock and a quantity box.
class ProductVariantPicker extends StatefulWidget {
  final List<PickerProduct> products;

  /// Quantity by [pickerKey].
  final Map<String, int> quantities;
  final void Function(String key, int quantity) onChanged;

  /// Loading a vehicle needs stock in hand; buying stock does not.
  final bool requireStock;

  const ProductVariantPicker({
    super.key,
    required this.products,
    required this.quantities,
    required this.onChanged,
    this.requireStock = false,
  });

  @override
  State<ProductVariantPicker> createState() => _ProductVariantPickerState();
}

class _ProductVariantPickerState extends State<ProductVariantPicker> {
  String _query = '';
  String _category = 'All';

  @override
  Widget build(BuildContext context) {
    final categories = [
      'All',
      ...(widget.products
          .map((product) => product.category)
          .where((category) => category.isNotEmpty)
          .toSet()
          .toList()
        ..sort()),
    ];
    final query = _query.trim().toLowerCase();
    final products = widget.products.where((product) {
      if (_category != 'All' && product.category != _category) return false;
      return query.isEmpty ||
          product.name.toLowerCase().contains(query) ||
          product.variants.any(
            (variant) => variant.name.toLowerCase().contains(query),
          );
    }).toList();

    return Column(
      children: [
        TextField(
          decoration: const InputDecoration(
            hintText: 'Search products by name',
            prefixIcon: Icon(Icons.search_rounded),
            isDense: true,
            border: OutlineInputBorder(),
          ),
          onChanged: (value) => setState(() => _query = value),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final category in categories)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(category),
                    selected: category == _category,
                    onSelected: (_) => setState(() => _category = category),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: products.isEmpty
              ? const Center(child: Text('No products found'))
              : ListView.builder(
                  itemCount: products.length,
                  itemBuilder: (_, index) => _product(products[index]),
                ),
        ),
      ],
    );
  }

  Widget _product(PickerProduct product) {
    final hasVariants = product.variants.isNotEmpty;
    return Column(
      key: ValueKey(product.id),
      children: [
        _line(
          lineKey: hasVariants ? null : pickerKey(product.id),
          name: product.name,
          detail: product.categoryLine,
          image: product.image,
          available: product.available,
          badge: hasVariants ? '${product.variants.length} variants' : null,
          imageSize: 56,
        ),
        for (final variant in product.variants)
          Padding(
            padding: const EdgeInsets.only(left: 40),
            child: _line(
              lineKey: pickerKey(product.id, variant.id),
              name: variant.name,
              image: variant.image,
              available: variant.available,
              imageSize: 44,
            ),
          ),
        const Divider(height: 1),
      ],
    );
  }

  Widget _line({
    required String? lineKey,
    required String name,
    required String image,
    required double? available,
    required double imageSize,
    String detail = '',
    String? badge,
  }) {
    final empty = available != null && available <= 0;
    final showBox = lineKey != null && !(widget.requireStock && empty);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          ProductImage(imageUrl: image, size: imageSize, seed: name),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: AppTextStyles.bodyStrong),
                if (badge != null)
                  Text(
                    badge,
                    style: AppTextStyles.smallStrong.copyWith(
                      color: AppColors.blue,
                    ),
                  ),
                if (detail.isNotEmpty)
                  Text(detail, style: AppTextStyles.smallStrong),
                if (available != null)
                  Text(
                    'Available - ${_amount(available)}',
                    style: AppTextStyles.smallStrong.copyWith(
                      color: empty ? AppColors.red : AppColors.deliveryGreen,
                    ),
                  ),
              ],
            ),
          ),
          if (showBox)
            SizedBox(
              width: 76,
              child: TextFormField(
                key: ValueKey('quantity-$lineKey'),
                initialValue: widget.quantities[lineKey]?.toString() ?? '',
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(7),
                ],
                textAlign: TextAlign.center,
                decoration: const InputDecoration(
                  hintText: 'Qty',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onChanged: (value) =>
                    widget.onChanged(lineKey, int.tryParse(value) ?? 0),
              ),
            ),
        ],
      ),
    );
  }

  String _amount(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2);
}
