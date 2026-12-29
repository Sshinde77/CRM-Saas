import 'dart:convert';

import 'package:crm_saas/providers/api_provider.dart';
import 'package:crm_saas/screens/accountant/dashboard/accountant_dashboard_screen.dart';
import 'package:crm_saas/services/api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('an accountant can approve a waiting closure', (tester) async {
    ApiService.setAccessToken('test-token');
    addTearDown(() => ApiService.setAccessToken(null));
    final calls = <String>[];
    final api = ApiService(
      baseUrl: 'https://example.test',
      client: MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        if (request.method == 'POST') return http.Response('{}', 200);
        return http.Response(
          jsonEncode([
            {
              'id': 'run-1',
              'status': 'pending_approval',
              'approval_status': 'pending',
              'session_date': '2026-12-28',
              'delivery_partner': {'name': 'Ravi'},
              'items': [],
              'closure': {
                'items': [
                  {
                    'product_name': 'Water Can',
                    'returned_qty': 3,
                    'held_for_open_deliveries_qty': 1,
                    'left_on_vehicle_qty': 1,
                  },
                ],
              },
            },
          ]),
          200,
        );
      }),
    );
    await tester.pumpWidget(
      ApiProviderScope(
        notifier: ApiProvider(apiService: api),
        child: const MaterialApp(home: AccountantDashboardScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ravi'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Approve'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Approve').last);
    await tester.pumpAndSettle();

    expect(calls, contains('GET /vehicle-stock/closures/pending'));
    expect(calls, contains('POST /vehicle-stock/run-1/closure/approve'));
  });
}
