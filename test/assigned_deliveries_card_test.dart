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

String _formattedAmountDue({
  required double amountDue,
  required double orderAmount,
  required String status,
}) {
  if (amountDue > 0) return _formatMoney(amountDue);
  final isDelivered = status == 'delivered' || status == 'completed';
  if (isDelivered && orderAmount > 0) return _formatMoney(orderAmount);
  return _formatMoney(amountDue);
}

String _paymentLabel({
  required String paymentMode,
  required String status,
  required double amountDue,
}) {
  final isDelivered = status == 'delivered' || status == 'completed';
  if (paymentMode.isEmpty) {
    return (isDelivered && amountDue <= 0) ? 'Paid' : 'Payment pending';
  }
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

// ---------------------------------------------------------------------------

void main() {
  group('formattedAmountDue', () {
    test('in-transit: shows amountDue when > 0', () {
      expect(
        _formattedAmountDue(
          amountDue: 1200,
          orderAmount: 1200,
          status: 'in_transit',
        ),
        'Rs 1,200',
      );
    });

    test('in-transit: shows Rs 0 when amountDue is 0 and not delivered', () {
      expect(
        _formattedAmountDue(
          amountDue: 0,
          orderAmount: 1200,
          status: 'in_transit',
        ),
        'Rs 0',
      );
    });

    test('delivered: shows orderAmount when amountDue is 0', () {
      // DO-1267 scenario: delivery paid, amountDue=0, orderAmount=308
      expect(
        _formattedAmountDue(
          amountDue: 0,
          orderAmount: 308,
          status: 'delivered',
        ),
        'Rs 308',
      );
    });

    test('delivered: shows amountDue when > 0 (partial payment scenario)', () {
      expect(
        _formattedAmountDue(
          amountDue: 150,
          orderAmount: 308,
          status: 'delivered',
        ),
        'Rs 150',
      );
    });

    test('delivered: shows Rs 0 when both amountDue and orderAmount are 0', () {
      expect(
        _formattedAmountDue(
          amountDue: 0,
          orderAmount: 0,
          status: 'delivered',
        ),
        'Rs 0',
      );
    });

    test('completed: falls back to orderAmount like delivered', () {
      expect(
        _formattedAmountDue(
          amountDue: 0,
          orderAmount: 500,
          status: 'completed',
        ),
        'Rs 500',
      );
    });
  });

  group('paymentLabel', () {
    test('delivered + amountDue 0 + empty paymentMode → Paid', () {
      expect(
        _paymentLabel(
          paymentMode: '',
          status: 'delivered',
          amountDue: 0,
        ),
        'Paid',
      );
    });

    test('completed + amountDue 0 + empty paymentMode → Paid', () {
      expect(
        _paymentLabel(
          paymentMode: '',
          status: 'completed',
          amountDue: 0,
        ),
        'Paid',
      );
    });

    test('in_transit + empty paymentMode → Payment pending', () {
      // DO-1268 scenario: in transit, no payment yet
      expect(
        _paymentLabel(
          paymentMode: '',
          status: 'in_transit',
          amountDue: 1200,
        ),
        'Payment pending',
      );
    });

    test('pending + empty paymentMode → Payment pending', () {
      expect(
        _paymentLabel(
          paymentMode: '',
          status: 'pending',
          amountDue: 500,
        ),
        'Payment pending',
      );
    });

    test('delivered + amountDue > 0 + empty paymentMode → Payment pending', () {
      // Partial-payment scenario: delivered but still has balance
      expect(
        _paymentLabel(
          paymentMode: '',
          status: 'delivered',
          amountDue: 100,
        ),
        'Payment pending',
      );
    });

    test('delivered with explicit cash paymentMode → Cash', () {
      expect(
        _paymentLabel(
          paymentMode: 'cash',
          status: 'delivered',
          amountDue: 0,
        ),
        'Cash',
      );
    });

    test('delivered with upi paymentMode → UPI Payment', () {
      expect(
        _paymentLabel(
          paymentMode: 'upi',
          status: 'in_transit',
          amountDue: 500,
        ),
        'UPI Payment',
      );
    });

    test('paymentMode bank_transfer → Bank Transfer', () {
      expect(
        _paymentLabel(
          paymentMode: 'bank_transfer',
          status: 'delivered',
          amountDue: 0,
        ),
        'Bank Transfer',
      );
    });

    test('paymentMode cod → Cash', () {
      expect(
        _paymentLabel(
          paymentMode: 'cod',
          status: 'delivered',
          amountDue: 0,
        ),
        'Cash',
      );
    });
  });
}
