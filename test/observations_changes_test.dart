import 'dart:convert';

import 'package:crm_saas/constants/customer_options.dart';
import 'package:crm_saas/services/api_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:crm_saas/models/admin_collection.dart';
import 'package:crm_saas/models/app_user.dart';
import 'package:crm_saas/models/attendance_summary.dart';
import 'package:crm_saas/models/customer_model.dart';
import 'package:crm_saas/models/end_of_day_return_models.dart';
import 'package:crm_saas/models/picker_product.dart';
import 'package:crm_saas/screens/delivery/end_of_day/widgets/stock_return_form.dart';
import 'package:crm_saas/widgets/product_variant_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

EndOfDaySession _session([Map<String, dynamic> extra = const {}]) =>
    EndOfDaySession.fromJson({
      'id': 's1',
      'items': [
        {
          'id': 'a',
          'product_id': 'p1',
          'product_name': 'A',
          'loaded_quantity': 100,
          'delivered_quantity': 70,
        },
        {
          'id': 'b',
          'product_id': 'p2',
          'product_name': 'B',
          'loaded_quantity': 80,
          'delivered_quantity': 80,
        },
      ],
      ...extra,
    });

void main() {
  testWidgets('returns are filled in as loaded minus delivered', (
    tester,
  ) async {
    Map<String, double>? submitted;
    Set<String>? edited;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StockReturnForm(
              session: _session(),
              error: null,
              isSaving: false,
              onDismissError: () {},
              onSubmit: (returns, typed) async {
                submitted = returns;
                edited = typed;
              },
            ),
          ),
        ),
      ),
    );
    await tester.ensureVisible(find.text('Continue to Stock Count'));
    await tester.tap(find.text('Continue to Stock Count'));
    await tester.pumpAndSettle();
    expect(submitted, {'a': 30.0, 'b': 0.0});
    // Untouched lines are left to the server.
    expect(edited, isEmpty);

    await tester.enterText(find.byType(TextField).first, '25');
    await tester.ensureVisible(find.text('Continue to Stock Count'));
    await tester.tap(find.text('Continue to Stock Count'));
    await tester.pumpAndSettle();
    expect(edited, {'a'});
    expect(submitted!['a'], 25.0);
  });

  test('stock held for open orders is not pre-filled as returned', () {
    final item = EndOfDayStockItem.fromJson({
      'id': 'a',
      'loaded_qty': 10,
      'delivered_qty': 6,
      'held_for_open_deliveries_qty': 1,
    });
    expect(item.suggestedReturn, 3);
    expect(item.returnableQuantity, 4);
  });

  test('closure approval state is read from the session', () {
    expect(_session().approvalStatus, '');
    expect(
      _session({'status': 'pending_approval'}).isPendingApproval,
      isTrue,
    );
    final rejected = _session({
      'approval_status': 'rejected',
      'rejection_reason': 'Count again',
    });
    expect(rejected.isRejected, isTrue);
    expect(rejected.rejectionReason, 'Count again');
  });

  test('attendance counts all staff except the Company Admin', () {
    AppUser user(String id, String role) =>
        AppUser(id: id, name: 'User $id', email: '$id@x.com', role: role);
    final summary = AttendanceSummary.from(
      [
        user('admin', 'admin'),
        for (var i = 1; i <= 9; i++) user('$i', 'delivery_partner'),
      ],
      [
        for (final id in ['1', '2', 'admin'])
          {
            'id': 'r$id',
            'user_id': id,
            'date': '2026-12-26',
            'office_check_in': '2026-12-26T09:00:00Z',
          },
      ],
    );
    expect(summary.total, 9);
    expect(summary.attended, 2);
    expect(summary.notAttended, 7);
    expect(summary.percentage.toStringAsFixed(2), '22.22');
  });

  test('customer type and category are separate fields', () {
    final create = const CustomerCreateRequest(
      name: 'Shop',
      customerType: 'business',
      customerCategory: 'Retail',
    ).toJson();
    expect(create['basic_information']['customer_type'], 'business');
    expect(create['basic_information']['customer_category'], 'Retail');
    expect(create.containsKey('category'), isFalse);

    final update = const CustomerUpdateRequest(
      customerCategory: 'VIP',
    ).toJson();
    expect(update['basic_information'], {'customer_category': 'VIP'});

    final read = CustomerModel.fromJson({
      'id': 'c1',
      'basic_information': {
        'customer_type': 'dealer',
        'customer_category': 'Wholesale',
      },
    });
    expect(read.customerType, 'dealer');
    expect(read.customerCategory, 'Wholesale');
  });

  test('a collection is pending until reconciled and keeps its proofs', () {
    final pending = AdminCollection.fromJson({
      'id': '1',
      'amount': 665,
      'reconciliation_status': 'recorded',
      'payment_proof_url': '/files/abc',
      'attachments': [
        {'url': '/files/def'},
        {'file_id': 'ghi'},
      ],
    });
    expect(pending.isPending, isTrue);
    expect(pending.attachments.map((a) => a.url), [
      '/files/abc',
      '/files/def',
      'ghi',
    ]);
    expect(
      AdminCollection.fromJson({
        'reconciliation_status': 'reconciled',
      }).isCompleted,
      isTrue,
    );
  });

  test('a G5 collection uses collection_status and the listed proofs', () {
    final row = AdminCollection.fromJson({
      'id': '2',
      'status': 'reconciled',
      'collection_status': 'voided',
      'payment_proof_url': '/files/abc',
      'attachments': [
        {
          'url': 'https://x.test/files/abc',
          'name': 'Payment proof',
          'kind': 'payment_proof',
        },
        {
          'url': 'https://x.test/files/def',
          'name': 'Delivery photo 1',
          'kind': 'delivery_photo',
        },
      ],
    });
    expect(row.isVoided, isTrue);
    expect(row.attachments.map((a) => a.name), [
      'Payment proof',
      'Delivery photo 1',
    ]);
  });

  test('closure lines keep unknown held figures empty', () {
    final lines = ClosureLine.fromSession({
      'closure': {
        'items': [
          {
            'product_name': 'Water Can 20L',
            'returned_qty': 3,
            'remaining_qty': 4,
            'held_for_open_deliveries_qty': null,
            'expected_return_qty': null,
            'left_on_vehicle_qty': 1,
          },
        ],
      },
    });
    expect(lines.single.held, isNull);
    expect(lines.single.leftOnVehicle, 1);
    expect(ClosureLine.fromSession({'closure': null}), isEmpty);
  });

  test('customer types and categories come from the server', () async {
    ApiService.setAccessToken('test-token');
    addTearDown(() => ApiService.setAccessToken(null));
    await loadCustomerOptions(
      ApiService(
        baseUrl: 'https://example.test',
        client: MockClient((request) async {
          expect(request.url.path, '/customers/types');
          return http.Response(
            jsonEncode({
              'customer_types': ['business', 'walk-in customer'],
              'customer_categories': ['Retail', 'VIP'],
            }),
            200,
          );
        }),
      ),
    );
    expect(customerTypeOptions, ['Business', 'Walk-In Customer']);
    expect(customerCategoryOptions, ['Retail', 'VIP']);
  });

  testWidgets('variants are listed, and empty ones cannot be loaded', (
    tester,
  ) async {
    final product = PickerProduct.fromJson({
      'id': 'p1',
      'name': 'Cola',
      'category': {'name': 'Drinks'},
      'sub_category': 'CSD',
      'variations': [
        {'id': 'v1', 'name': '250 ml', 'inventory': 20},
        {'id': 'v2', 'name': '1 L', 'inventory': 0},
      ],
    });
    final quantities = <String, int>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProductVariantPicker(
            products: [product],
            quantities: quantities,
            requireStock: true,
            onChanged: (key, value) => quantities[key] = value,
          ),
        ),
      ),
    );
    expect(find.text('2 variants'), findsOneWidget);
    expect(find.text('Drinks - CSD'), findsOneWidget);
    expect(find.text('250 ml'), findsOneWidget);
    expect(find.text('Available - 0'), findsOneWidget);
    // Only the variant with stock has a quantity box.
    expect(find.byType(TextFormField), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '5');
    expect(quantities, {'p1::v1': 5});
  });
}
