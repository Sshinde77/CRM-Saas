import 'dart:convert';
import 'package:crm_saas/models/delivery_expense_model.dart';
import 'package:crm_saas/models/field_work.dart';
import 'package:crm_saas/services/api_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late List<http.Request> sent;
  late ApiService service;
  setUp(() {
    sent = [];
    ApiService.setAccessToken('fixture');
    service = ApiService(
      baseUrl: 'https://example.test',
      client: MockClient((req) async {
        sent.add(req);
        expect(req.headers['Authorization'], 'Bearer fixture');
        if (req.url.path == '/deliveries/partners') {
          final page = int.parse(req.url.queryParameters['page']!);
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'p$page',
                  'name': 'Test driver $page',
                  'is_active': page == 2,
                },
              ],
              'total': 2,
              'page': page,
              'page_size': 1,
              'total_pages': 2,
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({'id': 'qa-1', ...jsonDecode(req.body) as Map}),
          200,
        );
      }),
    );
  });
  tearDown(() {
    service.close();
    ApiService.clearAccessToken();
  });
  test('Sales records a visit and a follow-up and completes both', () async {
    await service.createVisit(
      request: visitRequest('customer', 'c1', 'Stock check', '', ''),
    );
    await service.completeFieldActivity(true, 'v1', 'Counted');
    await service.createFollowUp(
      request: taskRequest(
        'l1',
        'Contact',
        '',
        DateTime(2026, 12, 21),
        14,
        30,
        'high',
      ),
    );
    await service.completeFieldActivity(false, 'f1', 'Closed');
    expect(sent.map((r) => '${r.method} ${r.url.path}'), [
      'POST /visits',
      'PATCH /visits/v1',
      'POST /follow-ups',
      'POST /follow-ups/f1/complete',
    ]);
    expect(jsonDecode(sent[0].body)['customer_id'], 'c1');
    expect(jsonDecode(sent[2].body)['lead_id'], 'l1');
  });
  test(
    'Partner lookup checks all pages and excludes inactive drivers',
    () async {
      final partners = await service.fetchDeliveryPartners();
      expect(partners.single.id, 'p2');
      expect(sent.length, 2);
    },
  );
  test(
    'Delivery expense is recorded between office check-in and checkout',
    () async {
      await service.checkInAttendance('office_check_in');
      await service.createExpense(
        DeliveryExpenseRequest(
          category: 'fuel',
          amount: 12,
          expenseDate: DateTime(2026, 12, 21),
          paymentMode: 'cash',
          description: 'Test',
        ),
      );
      await service.checkInAttendance('final_check_out');
      expect(sent.map((r) => r.url.path), [
        '/attendance/check-in',
        '/expenses',
        '/attendance/check-in',
      ]);
      expect(jsonDecode(sent[1].body)['amount'], 12);
      expect(jsonDecode(sent.last.body)['type'], 'final_check_out');
    },
  );
}
