import 'dart:typed_data';
import 'package:image_picker/image_picker.dart';
import 'package:crm_saas/models/customer_model.dart';
import 'package:crm_saas/models/list_pagination.dart';
import 'dart:convert';

import 'package:crm_saas/models/auth_models.dart';
import 'package:crm_saas/models/delivery_detail_model.dart';
import 'package:crm_saas/providers/api_provider.dart';
import 'package:crm_saas/screens/delivery/deliveries/assigned_deliveries_screen.dart';
import 'package:crm_saas/screens/delivery/deliveries/delivery_detail_screen.dart';
import 'package:crm_saas/services/api_service.dart';
import 'package:crm_saas/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _DeliveryWorkflowProvider extends ApiProvider {
  String internalStatus = 'accepted';
  final actions = <String>[];
  Map<String, dynamic>? confirmedPayload;

  @override
  Future<AuthMeResponse?> fetchAuthMe({bool force = false}) async =>
      const AuthMeResponse(
        user: CurrentUserProfile(
          id: 'partner-1',
          name: 'Delivery Partner',
          role: 'delivery_partner',
        ),
        organization: null,
        fullAccess: false,
        dataScope: null,
        permissions: {},
      );

  @override
  Future<List<Map<String, dynamic>>> fetchDeliveryPartnerDeliveries({
    ListPagination? pagination,
    required String deliveryPartnerId,
  }) async => [
    {
      'id': 'delivery-1',
      'order_number': 'SO-2026-1033',
      'customer_name': 'R1',
      'status': internalStatus == 'in_transit' ? 'in_transit' : 'accepted',
      'internal_status': internalStatus,
    },
  ];

  @override
  Future<DeliveryDetail> fetchDeliveryById(String deliveryId) async =>
      DeliveryDetail.fromJson({
        'id': deliveryId,
        'status': internalStatus,
        'items': [
          {
            'id': 'line-1',
            'product_name': 'Rice 10kg',
            'planned_quantity': 2,
            'picked_quantity': 0,
            'loaded_quantity': internalStatus == 'in_transit' ? 2 : 0,
          },
        ],
      });

  @override
  Future<DeliveryCapacity> fetchDeliveryCapacity(String deliveryId) async =>
      DeliveryCapacity.fromJson({'delivery_id': deliveryId, 'items': []});

  @override
  Future<UploadedFileReference> uploadGenericFile({
    required Uint8List fileBytes,
    required String fileName,
  }) async {
    expect(fileBytes, isNotEmpty);
    return const UploadedFileReference(fileId: 'proof-id');
  }

  @override
  Future<Map<String, dynamic>> pickDelivery({
    required String deliveryId,
    required List<Map<String, dynamic>> items,
  }) async {
    expect(items.single, {'delivery_item_id': 'line-1', 'picked_quantity': 2});
    actions.add('pick');
    return {'id': deliveryId};
  }

  @override
  Future<Map<String, dynamic>> markDeliveryReady(String deliveryId) async {
    actions.add('ready');
    internalStatus = 'ready';
    return {'id': deliveryId};
  }

  @override
  Future<Map<String, dynamic>> loadDelivery(String deliveryId) async {
    actions.add('load');
    internalStatus = 'loaded';
    return {'id': deliveryId};
  }

  @override
  Future<Map<String, dynamic>> dispatchDelivery(String deliveryId) async {
    actions.add('dispatch');
    internalStatus = 'in_transit';
    return {'id': deliveryId};
  }

  @override
  Future<Map<String, dynamic>> confirmDelivery({
    required String deliveryId,
    required Map<String, dynamic> payload,
  }) async {
    confirmedPayload = payload;
    internalStatus = 'delivered';
    return {'id': deliveryId};
  }
}

void main() {
  test('delivery stages use their documented API routes', () async {
    ApiService.setAccessToken('test-token');
    addTearDown(() => ApiService.setAccessToken(null));
    final requests = <String>[];
    final service = ApiService(
      client: MockClient((request) async {
        requests.add('${request.method} ${request.url.path}');
        if (request.url.path.endsWith('/pick')) {
          expect(jsonDecode(request.body), {
            'items': [
              {'delivery_item_id': 'line-1', 'picked_quantity': 2},
            ],
          });
        }
        if (request.method == 'PATCH') {
          expect(jsonDecode(request.body), {'status': 'in_transit'});
        }
        return http.Response('{"id":"delivery-1"}', 200);
      }),
    );
    addTearDown(service.close);
    await service.pickDelivery(
      deliveryId: 'delivery-1',
      items: [
        {'delivery_item_id': 'line-1', 'picked_quantity': 2},
      ],
    );
    await service.markDeliveryReady('delivery-1');
    await service.loadDelivery('delivery-1');
    await service.dispatchDelivery('delivery-1');
    expect(requests, [
      'POST /deliveries/delivery-1/pick',
      'POST /deliveries/delivery-1/ready',
      'POST /deliveries/delivery-1/load',
      'PATCH /deliveries/by-id/delivery-1',
    ]);
  });

  testWidgets('Delivery actions follow pick, ready, load, then dispatch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final provider = _DeliveryWorkflowProvider();
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ApiProviderScope(
        notifier: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const AssignedDeliveriesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Prepare Delivery'));
    await tester.tap(find.text('Prepare Delivery'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(provider.actions, ['pick', 'ready']);

    await tester.ensureVisible(find.text('Load Vehicle'));
    await tester.tap(find.text('Load Vehicle'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(provider.actions, ['pick', 'ready', 'load']);

    await tester.ensureVisible(find.text('Start Delivery'));
    await tester.tap(find.text('Start Delivery'));
    await tester.pumpAndSettle();
    expect(provider.actions, ['pick', 'ready', 'load', 'dispatch']);
    expect(find.text('Mark Delivered'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('confirming delivery sends item quantities to the outcome API', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final provider = _DeliveryWorkflowProvider()..internalStatus = 'in_transit';
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ApiProviderScope(
        notifier: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: DeliveryDetailScreen(
            deliveryId: 'delivery-1',
            pickProof: () async => XFile.fromData(
              base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
              ),
              name: 'demo.png',
              mimeType: 'image/png',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final proof = find.byKey(const ValueKey('Delivery Confirmation'));
    await tester.scrollUntilVisible(
      proof,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(proof);
    await tester.pumpAndSettle();
    await tester.tap(proof);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Complete Order'));
    await tester.tap(find.text('Complete Order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(provider.confirmedPayload?['pod_photo_file_ids'], ['proof-id']);
    expect(provider.confirmedPayload?['payment_amount'], 0);
    expect(
      provider.confirmedPayload!.containsKey('payment_proof_url'),
      isFalse,
    );
    expect(provider.confirmedPayload?['items'], [
      {'delivery_item_id': 'line-1', 'delivered_quantity': 2},
    ]);
    expect(tester.takeException(), isNull);
  });
}
