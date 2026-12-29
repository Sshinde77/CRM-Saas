import '../utils/product_image_url.dart';

/// Identifies one selectable line: a product, or one of its variants.
String pickerKey(String productId, [String variantId = '']) =>
    variantId.isEmpty ? productId : '$productId::$variantId';

class PickerVariant {
  final String id;
  final String name;
  final String image;
  final double? available;
  final double price;

  const PickerVariant({
    required this.id,
    required this.name,
    this.image = '',
    this.available,
    this.price = 0,
  });
}

class PickerProduct {
  final String id;
  final String name;
  final String category;
  final String subCategory;
  final String image;
  final double? available;
  final double price;
  final List<PickerVariant> variants;

  /// The server says there are variants but the list row did not carry them.
  final bool needsVariantDetail;

  const PickerProduct({
    required this.id,
    required this.name,
    this.category = '',
    this.subCategory = '',
    this.image = '',
    this.available,
    this.price = 0,
    this.variants = const [],
    this.needsVariantDetail = false,
  });

  factory PickerProduct.fromJson(Map<String, dynamic> json) {
    final category = json['category'];
    final rawVariants =
        json['variations'] ?? json['variants'] ?? json['product_variants'];
    final image = productImageUrlFromJson(json) ?? '';
    final price = _number(json, const ['price', 'selling_price']) ?? 0;
    final variants = [
      if (rawVariants is List)
        for (final row in rawVariants.whereType<Map>())
          if (_text(row, const ['id', '_id', 'variant_id']).isNotEmpty)
            PickerVariant(
              id: _text(row, const ['id', '_id', 'variant_id']),
              name: _text(row, const ['name', 'variant_name', 'sku']),
              image:
                  productImageUrlFromJson(Map<String, dynamic>.from(row)) ??
                  image,
              available: _number(row, const [
                'available_quantity',
                'inventory',
                'stock',
              ]),
              price: _number(row, const ['price', 'selling_price']) ?? price,
            ),
    ];
    return PickerProduct(
      id: _text(json, const ['id', '_id', 'product_id']),
      name: _text(json, const ['name', 'product_name', 'title']),
      category: category is Map
          ? _text(category, const ['name'])
          : _text(json, const ['category_name', 'category']),
      subCategory: _text(json, const ['sub_category', 'subcategory_name']),
      image: image,
      available: _number(json, const [
        'available_quantity',
        'total_stock',
        'total_inventory',
        'stock',
      ]),
      price: price,
      variants: variants,
      needsVariantDetail: json['has_variants'] == true && variants.isEmpty,
    );
  }

  String get categoryLine =>
      [category, subCategory].where((part) => part.isNotEmpty).join(' - ');

  static String _text(Map<dynamic, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = json[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static double? _number(Map<dynamic, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = double.tryParse('${json[key]}');
      if (value != null) return value;
    }
    return null;
  }
}
