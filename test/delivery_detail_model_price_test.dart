import 'package:flutter_test/flutter_test.dart';
import 'package:crm_saas/models/delivery_detail_model.dart';

// Mirror of delivery_detail_screen.dart's _itemUnitPrice for unit testing.
// Keep in sync if the screen function changes.
double _itemUnitPrice(DeliveryDetailItem item) {
  if (item.unitPrice > 0) return item.unitPrice;
  final divisor = item.delivered > 0
      ? item.delivered
      : item.planned > 0
          ? item.planned
          : 0;
  return divisor > 0 ? item.amount / divisor : 0;
}

void main() {
  group('DeliveryDetailItem price mapping', () {
    test('uses unit_price from delivery line as primary source', () {
      final item = DeliveryDetailItem.fromJson({
        'id': '1',
        'product_name': 'Widget',
        'unit_price': '100',
        'planned_quantity': 5,
        'delivered': 3,
      });
      expect(item.unitPrice, 100.0);
    });

    test('falls back to product.price when unit_price absent', () {
      final item = DeliveryDetailItem.fromJson({
        'id': '1',
        'product_name': 'Widget',
        'product': {'price': '200'},
        'planned_quantity': 5,
        'delivered': 3,
      });
      expect(item.unitPrice, 200.0);
    });

    test('effectiveUnitPrice applies discount and tax', () {
      final item = DeliveryDetailItem.fromJson({
        'id': '1',
        'product_name': 'Widget',
        'unit_price': '100',
        'discount_percent': '10',
        'tax_rate': '5',
        'planned_quantity': 5,
        'delivered': 3,
      });
      // 100 * (1 - 10/100) * (1 + 5/100) = 100 * 0.9 * 1.05 = 94.5
      expect(item.discountPercent, 10.0);
      expect(item.taxRate, 5.0);
      expect(item.effectiveUnitPrice, closeTo(94.5, 0.001));
    });

    test('effectiveUnitPrice equals unitPrice when no discount or tax', () {
      final item = DeliveryDetailItem.fromJson({
        'id': '1',
        'product_name': 'Widget',
        'unit_price': '500',
        'planned_quantity': 2,
        'delivered': 2,
      });
      expect(item.effectiveUnitPrice, 500.0);
    });

    test('amount uses line_total from backend when present', () {
      final item = DeliveryDetailItem.fromJson({
        'id': '1',
        'product_name': 'Widget',
        'unit_price': '100',
        'discount_percent': '10',
        'tax_rate': '5',
        'line_total': '283.5',
        'planned_quantity': 3,
        'delivered': 3,
      });
      expect(item.amount, 283.5);
    });

    test('amount computed from effectiveUnitPrice * delivered when line_total absent', () {
      final item = DeliveryDetailItem.fromJson({
        'id': '1',
        'product_name': 'Widget',
        'unit_price': '100',
        'discount_percent': '10',
        'tax_rate': '5',
        'planned_quantity': 5,
        'delivered': 3,
      });
      // effectiveUnitPrice = 94.5, delivered = 3 → 283.5
      expect(item.amount, closeTo(283.5, 0.001));
    });

    test('amount uses delivered qty not planned qty in fallback', () {
      final item = DeliveryDetailItem.fromJson({
        'id': '1',
        'product_name': 'Widget',
        'unit_price': '500',
        'planned_quantity': 10,
        'delivered': 4,
      });
      // 500 * 4 = 2000, NOT 500 * 10 = 5000
      expect(item.amount, 2000.0);
    });

    test('reads sku from delivery line', () {
      final item = DeliveryDetailItem.fromJson({
        'id': '1',
        'product_name': 'Widget',
        'unit_price': '100',
        'sku': 'SKU-ABC-123',
        'planned_quantity': 1,
        'delivered': 1,
      });
      expect(item.sku, 'SKU-ABC-123');
    });

    test('sku is empty when not present', () {
      final item = DeliveryDetailItem.fromJson({
        'id': '1',
        'product_name': 'Widget',
        'unit_price': '100',
        'planned_quantity': 1,
        'delivered': 1,
      });
      expect(item.sku, '');
    });

    test('web totals scenario: 100/500/100/500 = Rs 1200', () {
      // Simulates SO-10001-2026-1268 four lines, each with locked order price.
      final lines = [
        {'unit_price': '100', 'delivered': 1},
        {'unit_price': '500', 'delivered': 1},
        {'unit_price': '100', 'delivered': 1},
        {'unit_price': '500', 'delivered': 1},
      ];
      double total = 0;
      for (final l in lines) {
        final item = DeliveryDetailItem.fromJson({
          'id': 'x',
          'product_name': 'P',
          'planned_quantity': 1,
          ...l,
        });
        total += item.effectiveUnitPrice * item.delivered;
      }
      expect(total, closeTo(1200.0, 0.001));
    });

    test('Sahyadri scenario: Rs 275 unit, 12% tax → Rs 308 order amount', () {
      final item = DeliveryDetailItem.fromJson({
        'id': 'x',
        'product_name': 'Sahyadri Masala Chai Premix',
        'unit_price': '275',
        'tax_rate': '12',
        'planned_quantity': 1,
        'delivered': 1,
      });
      expect(item.unitPrice, 275.0);
      expect(item.effectiveUnitPrice, closeTo(308.0, 0.001));
    });
  });

  group('_itemUnitPrice display-price guard', () {
    test('returns unitPrice when present', () {
      final item = DeliveryDetailItem.fromJson({
        'id': '1',
        'product_name': 'P',
        'unit_price': '500',
        'planned_quantity': 5,
        'delivered': 3,
      });
      expect(_itemUnitPrice(item), 500.0);
    });

    test('when unitPrice absent and delivered > 0, divides amount by delivered', () {
      // No unit_price on the line; amount = 1200; delivered = 4 → price = 300
      final item = DeliveryDetailItem.fromJson({
        'id': '1',
        'product_name': 'P',
        'amount': '1200',
        'planned_quantity': 5,
        'delivered': 4,
      });
      expect(_itemUnitPrice(item), closeTo(300.0, 0.001));
    });

    test('when delivered == 0 (in-transit), falls back to planned as divisor', () {
      // line_total provided by backend; delivered = 0 (delivery not yet done)
      final item = DeliveryDetailItem.fromJson({
        'id': '1',
        'product_name': 'P',
        'line_total': '1500',
        'planned_quantity': 5,
        'delivered': 0,
      });
      // amount = line_total = 1500; divisor = planned = 5 → 300
      expect(_itemUnitPrice(item), closeTo(300.0, 0.001));
    });

    test('returns 0 when both delivered and planned are 0', () {
      final item = DeliveryDetailItem.fromJson({
        'id': '1',
        'product_name': 'P',
        'planned_quantity': 0,
        'delivered': 0,
      });
      expect(_itemUnitPrice(item), 0.0);
    });
  });
}
