/// Customer dropdown values shared with the web app
/// (web: `CustomerForm.jsx` and `customerConstants.js`).
///
/// Type and Category are separate fields. Do not merge them.
library;

import '../services/api_service.dart';

/// Both lists come from `GET /customers/types`, the list web and mobile share.
/// These built-in values are used until it answers, or when it cannot.
List<String> _types = const [
  'Individual',
  'Business',
  'Government',
  'Dealer',
  'Distributor',
  'Vendor',
];
List<String> _categories = const [
  'Retail',
  'Wholesale',
  'Corporate',
  'VIP',
  'Dealer',
  'Distributor',
];

/// `basic_information.customer_type`, checked by the server; sent lowercase.
List<String> get customerTypeOptions => _types;

/// `basic_information.customer_category`, sent as written here.
List<String> get customerCategoryOptions => _categories;

/// Replaces the lists with the server's. Keeps the current ones on any failure.
Future<void> loadCustomerOptions(ApiService service) async {
  try {
    final data = await service.fetchCustomerTypes();
    List<String> read(String key) => [
      for (final value in data[key] is List ? data[key] as List : const [])
        if ('$value'.trim().isNotEmpty) '$value'.trim(),
    ];
    final types = read('customer_types');
    final categories = read('customer_categories');
    // Types arrive in lowercase: 'walk-in customer' -> 'Walk-In Customer'.
    if (types.isNotEmpty) {
      _types = [
        for (final type in types)
          type.replaceAllMapped(
            RegExp(r'(^|[ -])([a-z])'),
            (m) => '${m[1]}${m[2]!.toUpperCase()}',
          ),
      ];
    }
    if (categories.isNotEmpty) _categories = categories;
  } catch (_) {
    // The built-in lists still work.
  }
}

/// The dropdown label for a stored value, or null when it is not one of
/// [options].
String? matchOption(String? value, List<String> options) {
  final text = value?.trim().toLowerCase();
  if (text == null || text.isEmpty) return null;
  for (final option in options) {
    if (option.toLowerCase() == text) return option;
  }
  return null;
}
