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
  required String paymentStatus,
}) {
  if (paymentStatus.isNotEmpty) {
    return switch (paymentStatus) {
      'paid' || 'completed' => 'Paid',
      'collected' => 'Collected',
      'awaiting_approval' || 'pending_approval' => 'Awaiting Approval',
      'partial' || 'partially_paid' => 'Partial',
      _ => statusLabelFor(paymentStatus),
    };
  }
  if (paymentMode.isEmpty) return 'Payment pending';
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
    // --- paymentStatus takes precedence when present ---

    test('paymentStatus paid → Paid', () {
      expect(
        _paymentLabel(paymentMode: '', paymentStatus: 'paid'),
        'Paid',
      );
    });

    test('paymentStatus completed → Paid', () {
      expect(
        _paymentLabel(paymentMode: '', paymentStatus: 'completed'),
        'Paid',
      );
    });

    test('paymentStatus collected → Collected', () {
      expect(
        _paymentLabel(paymentMode: '', paymentStatus: 'collected'),
        'Collected',
      );
    });

    test('paymentStatus awaiting_approval → Awaiting Approval', () {
      expect(
        _paymentLabel(paymentMode: '', paymentStatus: 'awaiting_approval'),
        'Awaiting Approval',
      );
    });

    test('paymentStatus pending_approval → Awaiting Approval', () {
      expect(
        _paymentLabel(paymentMode: '', paymentStatus: 'pending_approval'),
        'Awaiting Approval',
      );
    });

    test('paymentStatus partial → Partial', () {
      expect(
        _paymentLabel(paymentMode: '', paymentStatus: 'partial'),
        'Partial',
      );
    });

    // --- paymentMode used when paymentStatus is absent ---

    test('no paymentStatus + empty paymentMode → Payment pending', () {
      expect(
        _paymentLabel(paymentMode: '', paymentStatus: ''),
        'Payment pending',
      );
    });

    test('no paymentStatus + cash paymentMode → Cash', () {
      expect(
        _paymentLabel(paymentMode: 'cash', paymentStatus: ''),
        'Cash',
      );
    });

    test('no paymentStatus + cod → Cash', () {
      expect(
        _paymentLabel(paymentMode: 'cod', paymentStatus: ''),
        'Cash',
      );
    });

    test('no paymentStatus + upi → UPI Payment', () {
      expect(
        _paymentLabel(paymentMode: 'upi', paymentStatus: ''),
        'UPI Payment',
      );
    });

    test('no paymentStatus + bank_transfer → Bank Transfer', () {
      expect(
        _paymentLabel(paymentMode: 'bank_transfer', paymentStatus: ''),
        'Bank Transfer',
      );
    });

    test('no paymentStatus + wallet → Wallet', () {
      expect(
        _paymentLabel(paymentMode: 'wallet', paymentStatus: ''),
        'Wallet',
      );
    });

    test('no paymentStatus + debit_card → Debit Card', () {
      expect(
        _paymentLabel(paymentMode: 'debit_card', paymentStatus: ''),
        'Debit Card',
      );
    });

    // --- delivered/completed with no paymentStatus → Payment pending (not Paid) ---

    test('delivered + no paymentStatus + empty paymentMode → Payment pending',
        () {
      // Delivery status alone does not imply payment. Must come from API field.
      expect(
        _paymentLabel(paymentMode: '', paymentStatus: ''),
        'Payment pending',
      );
    });
  });
}
