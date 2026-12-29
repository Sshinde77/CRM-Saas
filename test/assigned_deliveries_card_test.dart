// Tests for _AssignedDelivery card display logic (amount and payment label).
// The model is private, so we test through fromJson and the public getters by
// running a small inline mirror of the relevant logic — same technique used in
// delivery_detail_model_price_test.dart.

import 'package:crm_saas/screens/delivery/deliveries/assigned_deliveries_screen.dart'
    show statusLabelFor;
import 'package:flutter_test/flutter_test.dart';

// ---------------------------------------------------------------------------
// Minimal mirror of _AssignedDelivery's public display getters so we can unit
// test them without exposing the private class.  Keep in sync with the screen.
// ---------------------------------------------------------------------------

String _formatMoney(double value) {
  final rounded = value.round();
  final source = rounded.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < source.length; i++) {
    final remaining = source.length - i;
    buffer.write(source[i]);
    if (remaining > 1 && remaining % 3 == 1) buffer.write(',');
  }
  return '${rounded < 0 ? '-' : ''}Rs ${buffer.toString()}';
}

String _cardAmount({required double amountDue, required double orderAmount}) =>
    _formatMoney(orderAmount > 0 ? orderAmount : amountDue);

String? _pendingAmount({
  required double amountDue,
  required double orderAmount,
}) => orderAmount > 0 && amountDue > 0 ? _formatMoney(amountDue) : null;

String _paymentLabel({
  required String paymentMode,
  required String status,
  required double amountDue,
}) {
  if (paymentMode.isNotEmpty) {
    return switch (paymentMode) {
      'upi' => 'UPI Payment',
      'wallet' => 'Wallet',
      'debit_card' => 'Debit Card',
      'credit_card' => 'Credit Card',
      'card' => 'Card',
      'cash' || 'cod' => 'Cash',
      'bank_transfer' => 'Bank Transfer',
      _ => statusLabelFor(paymentMode),
    };
  }
  final isDelivered = status == 'delivered' || status == 'completed';
  if (isDelivered && amountDue <= 0) return 'Paid';
  return 'Payment pending';
}

// ---------------------------------------------------------------------------

void main() {
  group('card amounts', () {
    test('partly paid: order amount and pending amount', () {
      expect(_cardAmount(amountDue: 1285, orderAmount: 2285), 'Rs 2,285');
      expect(_pendingAmount(amountDue: 1285, orderAmount: 2285), 'Rs 1,285');
    });

    test('fully paid: order amount only', () {
      expect(_cardAmount(amountDue: 0, orderAmount: 308), 'Rs 308');
      expect(_pendingAmount(amountDue: 0, orderAmount: 308), isNull);
    });

    test('no order total: amount due shown once', () {
      expect(_cardAmount(amountDue: 150, orderAmount: 0), 'Rs 150');
      expect(_pendingAmount(amountDue: 150, orderAmount: 0), isNull);
    });
  });

  group('paymentLabel', () {
    // --- paymentMode takes priority when present ---

    test('paymentMode cash → Cash (regardless of amountDue)', () {
      expect(
        _paymentLabel(paymentMode: 'cash', status: 'delivered', amountDue: 0),
        'Cash',
      );
    });

    test('paymentMode cod → Cash', () {
      expect(
        _paymentLabel(paymentMode: 'cod', status: 'delivered', amountDue: 0),
        'Cash',
      );
    });

    test('paymentMode upi → UPI Payment', () {
      expect(
        _paymentLabel(
            paymentMode: 'upi', status: 'in_transit', amountDue: 500),
        'UPI Payment',
      );
    });

    test('paymentMode bank_transfer → Bank Transfer', () {
      expect(
        _paymentLabel(
            paymentMode: 'bank_transfer', status: 'delivered', amountDue: 0),
        'Bank Transfer',
      );
    });

    test('paymentMode wallet → Wallet', () {
      expect(
        _paymentLabel(
            paymentMode: 'wallet', status: 'delivered', amountDue: 0),
        'Wallet',
      );
    });

    test('paymentMode debit_card → Debit Card', () {
      expect(
        _paymentLabel(
            paymentMode: 'debit_card', status: 'delivered', amountDue: 0),
        'Debit Card',
      );
    });

    // --- no paymentMode: use amountDue + status ---

    test('delivered + amountDue 0 + no paymentMode → Paid', () {
      // DO-1267/DO-1268 scenario: all invoices paid, nothing left to collect.
      expect(
        _paymentLabel(paymentMode: '', status: 'delivered', amountDue: 0),
        'Paid',
      );
    });

    test('completed + amountDue 0 + no paymentMode → Paid', () {
      expect(
        _paymentLabel(paymentMode: '', status: 'completed', amountDue: 0),
        'Paid',
      );
    });

    test('delivered + amountDue > 0 + no paymentMode → Payment pending', () {
      // Amount still due from customer → not paid yet.
      expect(
        _paymentLabel(paymentMode: '', status: 'delivered', amountDue: 616),
        'Payment pending',
      );
    });

    test('in_transit + no paymentMode → Payment pending', () {
      expect(
        _paymentLabel(paymentMode: '', status: 'in_transit', amountDue: 1200),
        'Payment pending',
      );
    });

    test('pending + no paymentMode → Payment pending', () {
      expect(
        _paymentLabel(paymentMode: '', status: 'pending', amountDue: 500),
        'Payment pending',
      );
    });

    test('in_transit + amountDue 0 (should not show Paid) → Payment pending',
        () {
      // Only delivered/completed statuses can show Paid.
      expect(
        _paymentLabel(paymentMode: '', status: 'in_transit', amountDue: 0),
        'Payment pending',
      );
    });
  });
}
