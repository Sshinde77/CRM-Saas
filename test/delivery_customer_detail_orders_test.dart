import 'dart:convert';

import 'package:crm_saas/models/auth_models.dart';
import 'package:crm_saas/models/customer_overview.dart';
import 'package:crm_saas/providers/api_provider.dart';
import 'package:crm_saas/screens/delivery/customers/delivery_customer_detail_screen.dart';
import 'package:crm_saas/services/api_service.dart';
import 'package:crm_saas/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Trimmed copy of the example response in the backend's change notes.
final _overview = <String, dynamic>{
  'customer': {
    'id': 'c1',
    'customer_id': 'CS-10001-2026-0001',
    'name': 'Naseeb Pan Shop',
    'business_name': null,
    'profile_photo_url': null,
    'phone': '9876543210',
    'map_latitude': 28.6139,
    'map_longitude': 77.209,
    'total_billed': 400.0,
    'outstanding': 200.0,
    'last_order_date': '2026-12-25',
    'communication_preference': [],
    'customer_tags': [],
  },
  'summary': {'total_orders': 2, 'total_billed': 400.0, 'outstanding': 200.0},
  'orders': [
    {
      'id': 'o2',
      'order_number': 'SO-DELIVERY',
      'order_date': '2026-12-25T08:36:50',
      'status': 'completed',
      'fulfillment_status': 'delivered',
      'total': 200.0,
      'paid_amount': 0.0,
      'balance': 200.0,
      'payment_status': 'pending',
      'fulfilment_method': 'delivery',
      'delivery_id': 'd1',
      'delivery_number': 'DO-1',
      'delivery_partner_id': 'someone-else',
    },
    {
      'id': 'o1',
      'order_number': 'SO-TAKEAWAY',
      'order_date': '2026-12-25T08:36:49',
      'status': 'completed',
      'fulfillment_status': 'delivered',
      'total': 200.0,
      'fulfilment_method': 'pickup',
      'delivery_id': null,
    },
  ],
  'payments': [
    {
      'id': 'p1',
      'reference_number': 'RCPT-1',
      'payment_date': '2026-12-25T08:36:50',
      'amount': 200.0,
      'payment_method': 'cash',
      'status': 'recorded',
    },
  ],
  'pending_payments': {
    'summary': {'total_outstanding': 200.0},
    'items': [
      {
        'invoice_number': 'IN-PENDING',
        'invoice_date': '2026-12-25T08:36:50',
        'due_date': null,
        'total': 200.0,
        'outstanding': 200.0,
        'payment_status': 'unpaid',
        'is_overdue': false,
      },
    ],
  },
  'visits': {
    'items': [
      {
        'id': 'v1',
        'visit_date': '2026-12-26T08:36:51',
        'purpose': 'Follow up',
        'outcome': null,
        'status': 'planned',
      },
    ],
  },
  'documents': [
    {
      'file_id': 'f1',
      'name': 'gst.pdf',
      'document_type': 'gst_certificate',
      'mime_type': 'application/pdf',
      'url': 'https://example.com/gst.pdf?sig=1',
    },
  ],
};

class _Provider extends ApiProvider {
  _Provider({this.role = 'Delivery Partner'});

  final String role;
  ApiException? failure;
  int requests = 0;

  @override
  CurrentUserProfile? get currentUser =>
      CurrentUserProfile(id: 'partner-1', name: 'User', role: role);

  @override
  Future<CustomerOverview> fetchCustomerOverview(String customerId) async {
    requests++;
    if (failure != null) throw failure!;
    return CustomerOverview.fromJson(_overview);
  }
}

Future<void> _open(WidgetTester tester, _Provider provider) async {
  tester.view.physicalSize = const Size(430, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(provider.dispose);
  await tester.pumpWidget(
    ApiProviderScope(
      notifier: provider,
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: const DeliveryCustomerDetailScreen(customerId: 'c1'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tab(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('one overview call fills every tab', (tester) async {
    final provider = _Provider();
    await _open(tester, provider);
    expect(find.text('SO-DELIVERY'), findsOneWidget);
    expect(find.text('SO-TAKEAWAY'), findsOneWidget);
    expect(find.textContaining('Takeaway'), findsOneWidget);

    await _tab(tester, 'Collections');
    expect(find.text('IN-PENDING'), findsOneWidget);
    expect(find.text('RCPT-1'), findsOneWidget);

    await _tab(tester, 'Visits');
    expect(find.text('Follow Up'), findsOneWidget);

    await _tab(tester, 'Details');
    expect(find.text('9876543210'), findsOneWidget);
    expect(find.text('gst.pdf'), findsOneWidget);
    expect(provider.requests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('delivery partner sees a summary for another partner\'s order', (
    tester,
  ) async {
    await _open(tester, _Provider());
    await tester.tap(find.text('SO-DELIVERY'));
    await tester.pumpAndSettle();
    expect(find.text('Delivery Number'), findsOneWidget);
    expect(find.text('DO-1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('delivery partner is not offered actions that return 403', (
    tester,
  ) async {
    await _open(tester, _Provider());
    await _tab(tester, 'Visits');
    expect(find.text('Create Visit'), findsNothing);
    await _tab(tester, 'Details');
    expect(find.text('Edit Customer'), findsNothing);
  });

  testWidgets('sales keeps the visit and edit buttons', (tester) async {
    await _open(tester, _Provider(role: 'Sales Officer'));
    await _tab(tester, 'Visits');
    expect(find.text('Create Visit'), findsOneWidget);
    await _tab(tester, 'Details');
    expect(find.text('Edit Customer'), findsOneWidget);
  });

  testWidgets('a failed load is reported, not shown as empty', (tester) async {
    await _open(
      tester,
      _Provider()
        ..failure = const ApiException(
          statusCode: 404,
          message: 'Customer not found',
        ),
    );
    expect(find.text('Customer not found'), findsOneWidget);
    expect(find.text('No data present'), findsNothing);
  });

  test('overview is read from GET /customers/{id}/overview', () async {
    ApiService.setAccessToken('token');
    addTearDown(() => ApiService.setAccessToken(null));
    final service = ApiService(
      client: MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/customers/c1/overview');
        return http.Response(jsonEncode(_overview), 200);
      }),
    );
    addTearDown(service.close);
    final data = await service.fetchCustomerOverview('c1');
    expect(data.orders.first.deliveryId, 'd1');
    expect(data.orders.first.fulfillment, 'delivered');
    expect(data.customer.phone, '9876543210');
    expect(data.pendingTotal, 200);
  });
}
