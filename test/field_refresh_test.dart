import 'package:crm_saas/theme/app_theme.dart';
import 'package:crm_saas/screens/delivery/attendance/delivery_attendance_screen.dart';
import 'package:crm_saas/models/list_pagination.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:crm_saas/services/voice_customer_extraction_service.dart';
import 'package:crm_saas/models/delivery_attendance_record.dart';
import 'package:crm_saas/services/api_service.dart';
import 'package:crm_saas/providers/api_provider.dart';

class ShiftApi extends ApiService {
  @override
  Future<List<Map<String, dynamic>>> fetchMyAttendance({
    ListPagination? pagination,
  }) async => [];
  @override
  Future<Map<String, dynamic>> checkInAttendance(String type) async => {
    type: type == 'office_check_in' ? '09:30:00' : '18:15:00',
  };
}

void main() {
  testWidgets(
    'attendance reflects dashboard check-in and both times after checkout without pull',
    (tester) async {
      final p = ApiProvider(apiService: ShiftApi());
      addTearDown(p.dispose);
      await tester.pumpWidget(
        ApiProviderScope(
          notifier: p,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const DeliveryAttendanceScreen(insideShell: true),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await p.checkInAttendance('office_check_in');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('On Duty'), findsOneWidget);
      expect(find.text('Check In'), findsNothing);
      await p.checkInAttendance('final_check_out');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text('Check-In: 09:30 AM\nCheck-Out: 06:15 PM'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
  test(
    'company order query includes own records and uses server total',
    () async {
      ApiService.setAccessToken('fixture');
      addTearDown(ApiService.clearAccessToken);
      final api = ApiService(
        baseUrl: 'https://example.test',
        client: MockClient((r) async {
          expect(r.url.path, '/orders');
          expect(
            r.url.queryParameters.keys,
            isNot(contains('assigned_delivery_partner_id')),
          );
          expect(r.url.queryParameters.keys, isNot(contains('exclude_self')));
          return http.Response(
            jsonEncode({
              'items': [
                {'id': 'mine'},
                {'id': 'other'},
              ],
              'total': 37,
              'page': 1,
              'page_size': 2,
              'total_pages': 19,
            }),
            200,
          );
        }),
      );
      addTearDown(api.close);
      final pager = ListPagination()..pageSize = 2;
      addTearDown(pager.dispose);
      final items = await api.fetchDeliveryPartnerCompanyOrders(
        pagination: pager,
      );
      expect(pager.total, 37);
      expect(items.map((e) => e['id']), ['mine', 'other']);
    },
  );
  test('order notes keep UTF-8 characters and line breaks', () async {
    ApiService.setAccessToken('fixture');
    addTearDown(ApiService.clearAccessToken);
    const notes = 'తెలుగు हिन्दी தமிழ் ಕನ್ನಡ മലയാളം\n中文 العربية 🚚';
    final api = ApiService(
      baseUrl: 'https://example.test',
      client: MockClient((r) async {
        expect(jsonDecode(utf8.decode(r.bodyBytes))['notes'], notes);
        return http.Response('{"id":"test"}', 200);
      }),
    );
    addTearDown(api.close);
    await api.createOrder(request: {'notes': notes});
  });

  test('stale history cannot erase confirmed checkpoints', () async {
    final p = ApiProvider(apiService: ShiftApi());
    addTearDown(p.dispose);
    await p.checkInAttendance('office_check_in');
    expect(p.currentShift(null)?.checkIn?.hour, 9);
    final old = p.currentShift(null);
    await p.checkInAttendance('final_check_out');
    expect(formatAttendanceTime(p.currentShift(old)?.checkIn), '09:30 AM');
    expect(formatAttendanceTime(p.currentShift(old)?.checkOut), '06:15 PM');
  });
  test('Telugu mixed transcript and regional numerals', () async {
    final x = await const VoiceCustomerExtractionService().extract(
      transcript:
          'షాప్ పేరు శ్రీ లక్ష్మి మొబైల్ నంబర్ ౯౮౭౬౫౪౩౨౧౦ నగరం హైదరాబాద్ పిన్ కోడ్ ౫౦౦౦౦౧',
      customerTypes: [],
    );
    expect(x.shopName.value, 'శ్రీ లక్ష్మి');
    expect(x.mobileNumber.value, '9876543210');
    expect(x.city.value, 'హైదరాబాద్');
    expect(x.pincode.value, '500001');
  });
  test(
    'Hindi transcript and names beginning with connector syllables',
    () async {
      final x = await const VoiceCustomerExtractionService().extract(
        transcript: 'दुकान का नाम Kamal, शहर दिल्ली, मोबाइल ९८७६५४३२१०',
        customerTypes: [],
      );
      expect(x.shopName.value, 'Kamal');
      expect(x.city.value, 'दिल्ली');
      expect(x.mobileNumber.value, '9876543210');
    },
  );
}
