import 'package:crm_saas/models/list_pagination.dart';
import 'dart:convert';

import 'package:crm_saas/models/auth_models.dart';
import 'package:crm_saas/models/customer_model.dart';
import 'package:crm_saas/models/app_user.dart';
import 'package:crm_saas/providers/api_provider.dart';
import 'package:crm_saas/screens/admin/orders/create_order_screen.dart';
import 'package:crm_saas/screens/delivery/orders/create_delivery_order_screen.dart';
import 'package:crm_saas/services/api_service.dart';
import 'package:crm_saas/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _OrderProvider extends ApiProvider {
  bool variants = false;
  bool warehouseFails = true;
  bool inventoryDenied = false;
  bool? requestedIsActive;
  List<Map<String, dynamic>> warehouseRows = [
    {
      'id': 'main',
      'name': 'Main Warehouse',
      'code': 'WH001',
      'is_active': true,
    },
    {'id': 'old', 'name': 'Old Warehouse', 'is_active': false},
  ];
  int productRequests = 0;
  int extraProducts = 0;
  double productTaxRate = 0;
  bool includeCustomer = false;
  Map<String, dynamic>? createdOrder;
  ApiException? orderError;
  int partnerRequests = 0;
  int createRequests = 0;
  int assignmentRequests = 0;
  bool assignmentFails = false;
  String? assignedPartnerId;
  CurrentUserProfile? deliveryProfile;
  final deliverKeys = <String>[];
  Map<String, dynamic>? deliverRequest;
  final deliverErrors = <ApiException>[];

  @override
  Future<Map<String, dynamic>> createOrderAndDeliver({
    required Map<String, dynamic> request,
    required String idempotencyKey,
  }) async {
    deliverKeys.add(idempotencyKey);
    deliverRequest = request;
    if (deliverErrors.isNotEmpty) throw deliverErrors.removeAt(0);
    return {'order_id': 'order-1', 'delivery_id': 'delivery-1'};
  }

  @override
  Future<AuthMeResponse?> fetchAuthMe({bool force = false}) async => null;

  @override
  Future<CurrentUserProfile?> fetchCurrentUserProfile({
    bool force = false,
  }) async => deliveryProfile;

  @override
  Future<List<AppUser>> fetchDeliveryPartners() async {
    partnerRequests++;
    return const [
      AppUser(
        id: 'driver-1',
        name: 'Delivery Partner One',
        email: '',
        role: 'delivery_partner',
      ),
      AppUser(
        id: 'driver-2',
        name: 'Delivery Partner Two',
        email: '',
        role: 'delivery_partner',
      ),
    ];
  }

  @override
  Future<Map<String, dynamic>> assignOrderDeliveryPartner({
    required String orderId,
    required String deliveryPartnerId,
  }) async {
    assignmentRequests++;
    if (assignmentFails) {
      throw const ApiException(message: 'Assignment failed');
    }
    assignedPartnerId = deliveryPartnerId;
    return {'id': orderId};
  }

  @override
  Future<List<CustomerModel>> fetchCustomers({
    ListPagination? pagination,
    String? search,
    String? category,
    bool? isActive,
    String? assignedSalesOfficerId,
    bool? hasCollectable,
  }) async => includeCustomer
      ? [
          CustomerModel.fromJson({
            'id': 'customer-1',
            'name': 'Riyal Retail Store',
            'address': '12 MG Road, Bengaluru',
            'outstanding': 2500,
          }),
        ]
      : [];

  @override
  Future<Map<String, dynamic>> fetchOrderById(String orderId) async {
    expect(orderId, 'order-1');
    return {'id': orderId, 'status': 'confirmed'};
  }

  @override
  Future<Map<String, dynamic>> createOrder({
    required Map<String, dynamic> request,
  }) async {
    createRequests++;
    if (orderError != null) throw orderError!;
    createdOrder = request;
    return {'id': 'order-1'};
  }

  @override
  Future<List<Map<String, dynamic>>> fetchProducts({
    ListPagination? pagination,
    String? search,
    String? categoryId,
    bool? isActive,
    String? barcode,
  }) async {
    productRequests++;
    if (variants)
      return [
        {
          'id': 'pickle',
          'name': 'Lemon Pickle',
          'sku': 'PCK',
          'variants': [
            {
              'id': 'v500',
              'variant_id': 'VAR-1',
              'name': '500 grams',
              'sku': 'P5',
              'selling_price': 500,
              'stock': 100,
            },
            {
              'id': 'v100',
              'variant_id': 'VAR-2',
              'name': '100 grams',
              'sku': 'P1',
              'selling_price': 100,
              'stock': 100,
            },
          ],
        },
      ];
    return [
      {
        'id': 'rice',
        'name': 'Rice 10kg',
        'price': 620,
        'tax_rate': productTaxRate,
      },
      for (var i = 0; i < extraProducts; i++)
        {'id': 'product-$i', 'name': 'Product $i', 'price': 100},
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> fetchWarehouses({bool? isActive}) async {
    requestedIsActive = isActive;
    if (warehouseFails) {
      throw ApiException(
        statusCode: 403,
        message: inventoryDenied
            ? "You don't have permission to view inventory"
            : 'Forbidden',
      );
    }
    return warehouseRows;
  }
}

void main() {
  testWidgets('payment options are left aligned within their columns', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final provider = _OrderProvider()..warehouseFails = false;
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ApiProviderScope(
        notifier: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const CreateDeliveryOrderScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Payment Type *'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    final titleLeft = tester.getTopLeft(find.text('Payment Type *')).dx;
    final cashLeft = tester
        .getTopLeft(find.widgetWithText(ChoiceChip, 'Cash'))
        .dx;
    final otherLeft = tester
        .getTopLeft(find.widgetWithText(ChoiceChip, 'Other'))
        .dx;
    final phonePeLeft = tester
        .getTopLeft(find.widgetWithText(ChoiceChip, 'Phone Pe'))
        .dx;
    final googlePayLeft = tester
        .getTopLeft(find.widgetWithText(ChoiceChip, 'Google Pay'))
        .dx;

    expect(cashLeft, closeTo(titleLeft, 1));
    expect(otherLeft, closeTo(cashLeft, 1));
    expect(googlePayLeft, closeTo(phonePeLeft, 1));
    expect(phonePeLeft, greaterThan(cashLeft));
    expect(tester.takeException(), isNull);
  });

  testWidgets('customer popup filters results and closes without selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final provider = _OrderProvider()
      ..warehouseFails = false
      ..includeCustomer = true;
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ApiProviderScope(
        notifier: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const CreateDeliveryOrderScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select customer'));
    await tester.pumpAndSettle();
    expect(find.text('Search Customer'), findsOneWidget);
    expect(find.text('Create Customer'), findsOneWidget);
    final search = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(search, 'missing customer');
    await tester.pumpAndSettle();
    expect(
      find.text('No customers found. Try another search.'),
      findsOneWidget,
    );
    await tester.enterText(search, 'CUSTOMER-1');
    await tester.pumpAndSettle();
    expect(find.text('Riyal Retail Store'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Select customer'), findsOneWidget);
  });

  test('current user profile reads an associated delivery partner', () {
    final profile = CurrentUserProfile.fromJson({
      'id': 'user-1',
      'name': 'Delivery User',
      'role': 'delivery_partner',
      'assigned_delivery_partner': {
        'id': 'partner-1',
        'name': 'Associated Partner',
      },
    });
    expect(profile.deliveryPartnerId, 'partner-1');
    expect(profile.deliveryPartnerName, 'Associated Partner');
  });

  testWidgets('Delivery home order pre-selects its associated partner', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var completed = false;
    final provider = _OrderProvider()
      ..warehouseFails = false
      ..includeCustomer = true
      ..deliveryProfile = const CurrentUserProfile(
        id: 'user-1',
        name: 'Delivery User',
        role: 'Delivery Partner',
        deliveryPartnerId: 'partner-1',
        deliveryPartnerName: 'Associated Partner',
      );
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ApiProviderScope(
        notifier: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: CreateDeliveryOrderScreen(onCreated: () => completed = true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FormField<CustomerModel>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Riyal Retail Store').last);
    await tester.pumpAndSettle();
    final warehouseField = find.byType(DropdownButtonFormField<String>);
    await tester.ensureVisible(warehouseField);
    await tester.tap(warehouseField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Main Warehouse (WH001)').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Add one Rice 10kg'));
    await tester.tap(find.byTooltip('Add one Rice 10kg'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Home Delivery'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Home Delivery'));
    await tester.pumpAndSettle();

    final partnerField = find.byType(FormField<String>).last;
    expect(find.text('Delivery Partner *'), findsOneWidget);
    expect(
      tester.state<FormFieldState<String>>(partnerField).value,
      'partner-1',
    );
    expect(tester.widget<FormField<String>>(partnerField).enabled, isTrue);
    expect(provider.partnerRequests, 1);
    await tester.tap(partnerField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delivery Partner Two').last);
    await tester.pumpAndSettle();
    expect(
      tester.state<FormFieldState<String>>(partnerField).value,
      'driver-2',
    );
    await tester.tap(find.text('Preview Sales Order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create Order'));
    await tester.pumpAndSettle();
    expect(provider.assignedPartnerId, 'driver-2');
    expect(completed, isTrue);
    expect(
      provider.createdOrder?['delivery_date'],
      matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Delivery defaults to the signed-in user when no separate partner is linked',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = _OrderProvider()
        ..warehouseFails = false
        ..deliveryProfile = const CurrentUserProfile(
          id: 'delivery-user-1',
          name: 'Current Driver',
          role: 'Delivery Partner',
        );
      addTearDown(provider.dispose);
      await tester.pumpWidget(
        ApiProviderScope(
          notifier: provider,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const CreateDeliveryOrderScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Home Delivery'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.drag(find.byType(ListView).first, const Offset(0, -160));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Home Delivery'));
      await tester.pumpAndSettle();

      final partnerField = find.byType(FormField<String>).last;
      expect(
        tester.state<FormFieldState<String>>(partnerField).value,
        'delivery-user-1',
      );
      expect(find.text('Current Driver'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final salesManager in [false, true]) {
    testWidgets(
      '${salesManager ? 'Sales Manager' : 'Admin'} home delivery loads and assigns a partner',
      (tester) async {
        tester.view.physicalSize = const Size(430, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final provider = _OrderProvider()
          ..warehouseFails = false
          ..includeCustomer = true;
        addTearDown(provider.dispose);
        await tester.pumpWidget(
          ApiProviderScope(
            notifier: provider,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: CreateOrderScreen(useSalesManagerShell: salesManager),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Delivery Partner *'), findsNothing);
        await tester.tap(find.byType(FormField<CustomerModel>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Riyal Retail Store').last);
        await tester.pumpAndSettle();
        final warehouseField = find.byType(DropdownButtonFormField<String>);
        await tester.ensureVisible(warehouseField);
        await tester.tap(warehouseField);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Main Warehouse (WH001)').last);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byTooltip('Add one Rice 10kg'));
        await tester.tap(find.byTooltip('Add one Rice 10kg'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Home Delivery'));
        await tester.tap(find.text('Home Delivery'));
        await tester.pumpAndSettle();
        expect(provider.partnerRequests, 1);
        expect(find.text('Delivery Partner *'), findsOneWidget);
        await tester.tap(find.text('Preview Sales Order'));
        await tester.pumpAndSettle();
        expect(find.text('Sales Order Preview'), findsNothing);
        expect(find.text('Select a delivery partner'), findsOneWidget);
        final partnerField = find.byType(FormField<String>).last;
        await tester.ensureVisible(partnerField);
        await tester.tap(partnerField);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delivery Partner One').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Preview Sales Order'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Delivery Partner One'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Delivery Partner One'), findsOneWidget);
        await tester.tap(find.text('Create Order'));
        await tester.pumpAndSettle();
        expect(provider.createRequests, 1);
        expect(provider.assignmentRequests, 1);
        expect(provider.assignedPartnerId, 'driver-1');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'failed partner assignment retries without creating a duplicate order',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = _OrderProvider()
        ..warehouseFails = false
        ..includeCustomer = true
        ..assignmentFails = true;
      addTearDown(provider.dispose);
      await tester.pumpWidget(
        ApiProviderScope(
          notifier: provider,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const CreateOrderScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FormField<CustomerModel>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Riyal Retail Store').last);
      await tester.pumpAndSettle();
      final warehouseField = find.byType(DropdownButtonFormField<String>);
      await tester.ensureVisible(warehouseField);
      await tester.tap(warehouseField);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Main Warehouse (WH001)').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Add one Rice 10kg'));
      await tester.tap(find.byTooltip('Add one Rice 10kg'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Home Delivery'));
      await tester.tap(find.text('Home Delivery'));
      await tester.pumpAndSettle();
      final partnerField = find.byType(FormField<String>).last;
      await tester.ensureVisible(partnerField);
      await tester.tap(partnerField);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delivery Partner One').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Preview Sales Order'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create Order'));
      await tester.pumpAndSettle();

      expect(provider.createRequests, 1);
      expect(provider.assignmentRequests, 1);
      expect(find.text('Retry Assignment'), findsOneWidget);
      provider.assignmentFails = false;
      await tester.tap(find.text('Retry Assignment'));
      await tester.pumpAndSettle();
      expect(provider.createRequests, 1);
      expect(provider.assignmentRequests, 2);
      expect(provider.assignedPartnerId, 'driver-1');
      expect(tester.takeException(), isNull);
    },
  );

  for (final salesManager in [false, true]) {
    testWidgets(
      '${salesManager ? 'Sales Manager' : 'Admin'} Create Order opens the shared live form',
      (tester) async {
        tester.view.physicalSize = const Size(430, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final provider = _OrderProvider()
          ..warehouseFails = false
          ..includeCustomer = true;
        addTearDown(provider.dispose);
        await tester.pumpWidget(
          ApiProviderScope(
            notifier: provider,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: CreateOrderScreen(useSalesManagerShell: salesManager),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Customer *'), findsOneWidget);
        expect(find.text('Warehouse *'), findsOneWidget);
        expect(find.text('Preview Sales Order'), findsOneWidget);
        expect(provider.productRequests, 1);
        expect(find.text('Create Order is not wired yet'), findsNothing);

        await tester.tap(find.byType(FormField<CustomerModel>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Riyal Retail Store').last);
        await tester.pumpAndSettle();
        final warehouseField = find.byType(DropdownButtonFormField<String>);
        await tester.ensureVisible(warehouseField);
        await tester.tap(warehouseField);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Main Warehouse (WH001)').last);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byTooltip('Add one Rice 10kg'));
        await tester.tap(find.byTooltip('Add one Rice 10kg'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Preview Sales Order'));
        await tester.pumpAndSettle();
        expect(find.text('Sales Order Preview'), findsOneWidget);
        await tester.tap(find.text('Create Order'));
        await tester.pumpAndSettle();
        expect(provider.createdOrder?['customer_id'], 'customer-1');
        expect(provider.createdOrder?['warehouse_id'], 'main');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'variant product is one expandable card with per-variant quantity',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = _OrderProvider()
        ..warehouseFails = false
        ..variants = true
        ..includeCustomer = true;
      addTearDown(provider.dispose);
      await tester.pumpWidget(
        ApiProviderScope(
          notifier: provider,
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const CreateOrderScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 variants'), findsOneWidget);
      expect(find.text('200 total stock'), findsOneWidget);
      expect(find.byTooltip('Add one Lemon Pickle / 500 grams'), findsNothing);
      await tester.tap(find.byType(FormField<CustomerModel>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Riyal Retail Store').last);
      await tester.pumpAndSettle();
      final warehouseField = find.byType(DropdownButtonFormField<String>);
      await tester.ensureVisible(warehouseField);
      await tester.tap(warehouseField);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Main Warehouse (WH001)').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('2 variants'));
      await tester.tap(find.text('2 variants'));
      await tester.pumpAndSettle();
      for (final name in ['500 grams', '100 grams']) {
        final add = find.byTooltip('Add one Lemon Pickle / $name');
        await tester.ensureVisible(add);
        await tester.tap(add);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Preview Sales Order'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create Order'));
      await tester.pumpAndSettle();
      final items = provider.createdOrder!['items'] as List;
      expect(items.map((i) => i['product_id']), ['pickle', 'pickle']);
      expect(items.map((i) => i['variant_id']), ['v500', 'v100']);
      expect(items.map((i) => i['unit_price']), [500, 100]);
      expect(tester.takeException(), isNull);
    },
  );

  Future<_OrderProvider> openDeliverPreview(
    WidgetTester tester, {
    List<ApiException> errors = const [],
  }) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final provider = _OrderProvider()
      ..warehouseFails = false
      ..includeCustomer = true
      ..deliveryProfile = const CurrentUserProfile(
        id: 'partner-1',
        name: 'Partner',
        role: 'Delivery Partner',
      );
    provider.deliverErrors.addAll(errors);
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ApiProviderScope(
        notifier: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const CreateDeliveryOrderScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FormField<CustomerModel>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Riyal Retail Store').last);
    await tester.pumpAndSettle();
    final warehouseField = find.byType(DropdownButtonFormField<String>);
    await tester.ensureVisible(warehouseField);
    await tester.tap(warehouseField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Main Warehouse (WH001)').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Add one Rice 10kg'));
    await tester.tap(find.byTooltip('Add one Rice 10kg'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview Sales Order'));
    await tester.pumpAndSettle();
    return provider;
  }

  Future<void> deliver(WidgetTester tester) async {
    await tester.tap(find.text('Create Order & Delivery'));
    await tester.pumpAndSettle();
  }

  VoidCallback? button(WidgetTester tester, String label) => tester
      .widget<FilledButton>(find.widgetWithText(FilledButton, label))
      .onPressed;

  testWidgets('create and deliver is one request with no other order calls', (
    tester,
  ) async {
    final provider = await openDeliverPreview(tester);
    await deliver(tester);
    expect(provider.deliverKeys, hasLength(1));
    expect(
      provider.deliverKeys.single,
      matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab]')),
    );
    expect(provider.createRequests, 0);
    expect(provider.assignmentRequests, 0);
    final request = provider.deliverRequest!;
    expect(request['fulfilment_method'], 'delivery');
    expect(request.containsKey('delivery_partner_id'), isFalse);
    expect(request.containsKey('delivery_date'), isFalse);
    expect(request['paid_amount'], 0);
    expect(find.text('Sales order created successfully.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // The order is 620 and the customer already owes 2500.
  for (final (paid, status) in [
    ('619', 'partial'),
    ('620', 'paid'),
    ('3120', 'paid'),
  ]) {
    testWidgets('paying $paid marks the order $status', (tester) async {
      final provider = await openDeliverPreview(tester);
      final field = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.prefixText == '₹ ',
      );
      await tester.ensureVisible(field);
      await tester.enterText(field, paid);
      await tester.pumpAndSettle();
      await deliver(tester);
      expect(provider.deliverRequest!['paid_amount'], double.parse(paid));
      expect(provider.deliverRequest!['payment_status'], status);
    });
  }

  testWidgets('a timeout is retried with the same idempotency key', (
    tester,
  ) async {
    final provider = await openDeliverPreview(
      tester,
      errors: const [ApiException(message: 'The request timed out.')],
    );
    await deliver(tester);
    expect(find.textContaining('could not confirm'), findsOneWidget);
    // A normal create now could make a second order.
    expect(button(tester, 'Create Order'), isNull);
    await deliver(tester);
    expect(provider.deliverKeys, hasLength(2));
    expect(provider.deliverKeys.last, provider.deliverKeys.first);
    expect(provider.createRequests, 0);
  });

  testWidgets('a rejected request gets a new key next time', (tester) async {
    final provider = await openDeliverPreview(
      tester,
      errors: const [
        ApiException(statusCode: 400, message: 'Day-End is closed.'),
      ],
    );
    await deliver(tester);
    expect(find.text('Day-End is closed.'), findsOneWidget);
    expect(button(tester, 'Create Order'), isNotNull);
    await deliver(tester);
    expect(provider.deliverKeys, hasLength(2));
    expect(provider.deliverKeys.last, isNot(provider.deliverKeys.first));
  });

  testWidgets('delivery stock shortage lists the products', (tester) async {
    await openDeliverPreview(
      tester,
      errors: [
        ApiException(
          statusCode: 400,
          message: 'Invalid request.',
          body: jsonEncode({
            'detail': {
              'error': 'INSUFFICIENT_STOCK',
              'shortages': [
                {
                  'product_id': 'rice',
                  'required_quantity': 1,
                  'available_quantity': 0,
                },
              ],
            },
          }),
        ),
      ],
    );
    await deliver(tester);
    expect(find.text('Rice 10kg: 0 available, 1 needed.'), findsOneWidget);
    expect(button(tester, 'Create Order & Delivery'), isNull);
  });

  testWidgets('a non delivery partner cannot retry create and deliver', (
    tester,
  ) async {
    await openDeliverPreview(
      tester,
      errors: const [
        ApiException(
          statusCode: 403,
          code: 'NOT_A_DELIVERY_PARTNER',
          message: 'You are not a delivery partner.',
        ),
      ],
    );
    await deliver(tester);
    expect(find.text('You are not a delivery partner.'), findsOneWidget);
    expect(button(tester, 'Create Order & Delivery'), isNull);
  });

  testWidgets('an in-progress request is waited for and retried', (
    tester,
  ) async {
    final provider = await openDeliverPreview(
      tester,
      errors: const [
        ApiException(
          statusCode: 409,
          code: 'IDEMPOTENCY_IN_PROGRESS',
          message: 'Still running.',
        ),
      ],
    );
    await tester.tap(find.text('Create Order & Delivery'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(provider.deliverKeys, hasLength(2));
    expect(provider.deliverKeys.last, provider.deliverKeys.first);
    expect(find.text('Sales order created successfully.'), findsOneWidget);
  });

  test('create and deliver sends the key and keeps the error body', () async {
    ApiService.setAccessToken('test-session-token');
    addTearDown(() => ApiService.setAccessToken(null));
    var calls = 0;
    final service = ApiService(
      client: MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/orders/create-and-deliver');
        expect(request.headers['Idempotency-Key'], 'key-1');
        expect(request.headers['Authorization'], 'Bearer test-session-token');
        if (++calls == 1) return http.Response('{"order_id":"o1"}', 201);
        return http.Response(
          '{"detail":{"error":"INSUFFICIENT_STOCK","shortages":[]}}',
          400,
        );
      }),
    );
    addTearDown(service.close);
    Future<Map<String, dynamic>> send() => service.createOrderAndDeliver(
      request: {'customer_id': 'c1'},
      idempotencyKey: 'key-1',
    );
    expect((await send())['order_id'], 'o1');
    await expectLater(
      send(),
      throwsA(
        isA<ApiException>()
            .having((e) => e.statusCode, 'status', 400)
            .having((e) => e.body, 'body', contains('INSUFFICIENT_STOCK')),
      ),
    );
  });

  testWidgets('products scroll independently of the order form', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final provider = _OrderProvider()
      ..warehouseFails = false
      ..extraProducts = 11;
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ApiProviderScope(
        notifier: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const CreateDeliveryOrderScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final products = find.byKey(const ValueKey('order-product-list'));
    await tester.scrollUntilVisible(
      products,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final outer = tester.state<ScrollableState>(find.byType(Scrollable).first);
    final inner = tester.state<ScrollableState>(
      find.descendant(of: products, matching: find.byType(Scrollable)).first,
    );
    final outerOffset = outer.position.pixels;
    await tester.drag(products, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(inner.position.pixels, greaterThan(0));
    expect(outer.position.pixels, outerOffset);
    expect(tester.takeException(), isNull);
  });

  test('warehouses request uses the authenticated GET endpoint', () async {
    ApiService.setAccessToken('test-session-token');
    addTearDown(() => ApiService.setAccessToken(null));
    final service = ApiService(
      client: MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.scheme, 'https');
        expect(request.url.path, '/warehouses');
        expect(request.url.queryParameters['is_active'], 'true');
        expect(request.url.queryParameters['page'], '1');
        expect(request.headers['accept'], 'application/json');
        expect(request.headers['Authorization'], 'Bearer test-session-token');
        return http.Response(
          '[{"id":"main","name":"Main Warehouse","is_active":true}]',
          200,
        );
      }),
    );
    addTearDown(service.close);
    final warehouses = await service.fetchWarehouses(isActive: true);
    expect(warehouses.single['name'], 'Main Warehouse');
  });

  test(
    'delivery partners come from active delivery users in the API',
    () async {
      ApiService.setAccessToken('test-session-token');
      addTearDown(() => ApiService.setAccessToken(null));
      final service = ApiService(
        client: MockClient((request) async {
          expect(request.method, 'GET');
          if (request.url.path == '/deliveries/partners') {
            return http.Response('{"detail":"Not found"}', 404);
          }
          expect(request.url.path, '/users/assignable');
          expect(request.headers['Authorization'], 'Bearer test-session-token');
          return http.Response(
            jsonEncode([
              {
                'id': 'driver-1',
                'name': 'Driver One',
                'role': 'delivery_partner',
                'is_active': true,
              },
              {
                'id': 'driver-2',
                'name': 'Driver Two',
                'role_detail': {
                  'id': 'role-2',
                  'name': 'Delivery Partner',
                  'is_default': false,
                },
                'is_active': true,
              },
              {
                'id': 'driver-3',
                'name': 'Inactive Driver',
                'role': 'delivery_partner',
                'is_active': false,
              },
              {
                'id': 'driver-4',
                'name': 'Former Driver',
                'role': 'delivery_partner',
                'status': 'inactive',
              },
              {
                'id': 'sales-1',
                'name': 'Sales Person',
                'role': 'sales_officer',
                'is_active': true,
              },
            ]),
            200,
          );
        }),
      );
      addTearDown(service.close);

      final partners = await service.fetchDeliveryPartners();
      expect(partners.map((partner) => partner.id), ['driver-1', 'driver-2']);
    },
  );

  test(
    'sales officer loads delivery partners without users-list access',
    () async {
      ApiService.setAccessToken('sales-session-token');
      addTearDown(() => ApiService.setAccessToken(null));
      final requestedPaths = <String>[];
      final service = ApiService(
        client: MockClient((request) async {
          requestedPaths.add(request.url.path);
          expect(
            request.headers['Authorization'],
            'Bearer sales-session-token',
          );
          if (request.url.path == '/users/assignable') {
            return http.Response(
              jsonEncode({
                'users': [
                  {
                    'id': 'driver-1',
                    'name': 'Driver One',
                    'role': 'delivery_partner',
                    'is_active': true,
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(
            '{"detail":"You do not have permission to perform this action"}',
            403,
          );
        }),
      );
      addTearDown(service.close);

      final partners = await service.fetchDeliveryPartners();
      expect(partners.map((partner) => partner.id), ['driver-1']);
      expect(requestedPaths, ['/deliveries/partners', '/users/assignable']);
    },
  );

  test('API diagnostics include status without logging credentials', () async {
    final logs = <String>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null) logs.add(message);
    };
    addTearDown(() => debugPrint = previousDebugPrint);
    ApiService.setAccessToken('secret-token-for-test');
    addTearDown(() => ApiService.setAccessToken(null));
    final service = ApiService(
      client: MockClient((request) async {
        if (request.url.path == '/auth/login') {
          return http.Response('{"detail":"private-login-response"}', 401);
        }
        return http.Response(
          '{"detail":"You don\'t have permission to view inventory"}',
          403,
        );
      }),
    );
    addTearDown(service.close);

    await expectLater(
      service.login(
        request: const LoginRequest(
          email: 'test@example.com',
          password: 'private-password-for-test',
        ),
      ),
      throwsA(isA<ApiException>()),
    );
    await expectLater(
      service.fetchWarehouses(isActive: true),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 403)),
    );

    final output = logs.join('\n');
    expect(output, contains('/warehouses'));
    expect(output, contains('-> 403'));
    expect(output, isNot(contains('Authorization:')));
    expect(output, isNot(contains('secret-token-for-test')));
    expect(output, isNot(contains('private-password-for-test')));
    expect(output, isNot(contains('private-login-response')));
  });

  testWidgets('warehouse failure preserves form and products; retry recovers', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final provider = _OrderProvider()..inventoryDenied = true;
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ApiProviderScope(
        notifier: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const CreateDeliveryOrderScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Customer *'), findsOneWidget);
    expect(
      find.text("Warehouses: You don't have permission to view inventory"),
      findsOneWidget,
    );
    expect(find.text('Retry warehouses'), findsOneWidget);
    expect(
      find.text("You don't have permission to view inventory"),
      findsOneWidget,
    );
    expect(provider.requestedIsActive, isTrue);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Preview Sales Order'),
          )
          .onPressed,
      isNull,
    );

    final pageScroll = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Rice 10kg'),
      200,
      scrollable: pageScroll,
    );
    expect(find.text('Rice 10kg'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Retry').first,
      -200,
      scrollable: pageScroll,
    );
    provider.warehouseFails = false;
    await tester.tap(find.text('Retry').first);
    await tester.pumpAndSettle();

    expect(find.text('Some order details are unavailable'), findsNothing);
    expect(provider.productRequests, 1);
    final warehouseField = find.byType(DropdownButtonFormField<String>);
    await tester.ensureVisible(warehouseField);
    await tester.tap(warehouseField);
    await tester.pumpAndSettle();
    expect(tester.state<FormFieldState<String>>(warehouseField).value, 'main');
    expect(find.text('Old Warehouse'), findsNothing);
    await tester.tap(find.text('Main Warehouse (WH001)').last);
    await tester.pumpAndSettle();
    expect(tester.state<FormFieldState<String>>(warehouseField).value, 'main');
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Preview Sales Order'),
          )
          .onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty active warehouse list leaves the order unavailable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final provider = _OrderProvider()
      ..warehouseFails = false
      ..warehouseRows = [];
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ApiProviderScope(
        notifier: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const CreateDeliveryOrderScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(provider.requestedIsActive, isTrue);
    expect(find.text('No warehouses available'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Preview Sales Order'),
          )
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  for (final taxRate in [0.0, 18.0]) {
    testWidgets(
      'preview shows tax and creates the selected order ($taxRate%)',
      (tester) async {
        tester.view.physicalSize = const Size(430, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final provider = _OrderProvider()
          ..warehouseFails = false
          ..includeCustomer = true
          ..productTaxRate = taxRate;
        addTearDown(provider.dispose);
        await tester.pumpWidget(
          ApiProviderScope(
            notifier: provider,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const CreateDeliveryOrderScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final customerField = find.byType(FormField<CustomerModel>);
        await tester.tap(customerField);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Riyal Retail Store').last);
        await tester.pumpAndSettle();

        final warehouseField = find.byType(DropdownButtonFormField<String>);
        await tester.ensureVisible(warehouseField);
        await tester.tap(warehouseField);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Main Warehouse (WH001)').last);
        await tester.pumpAndSettle();

        final priceInput = find.byKey(const ValueKey('order-price-rice'));
        expect(priceInput, findsNothing);
        final addProduct = find.byTooltip('Add one Rice 10kg');
        await tester.ensureVisible(addProduct);
        await tester.tap(addProduct);
        await tester.pumpAndSettle();
        expect(priceInput, findsOneWidget);
        expect(tester.widget<TextFormField>(priceInput).initialValue, '620.00');
        await tester.enterText(priceInput, '99');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Preview Sales Order'));
        await tester.pumpAndSettle();

        expect(find.text('Sales Order Preview'), findsOneWidget);
        expect(find.text('Draft Sales Order'), findsOneWidget);
        expect(find.text('Tax'), findsOneWidget);
        final taxRow = find
            .ancestor(of: find.text('Tax'), matching: find.byType(Row))
            .first;
        expect(
          find.descendant(
            of: taxRow,
            matching: find.text(
              '\u20b9 ${(99 * taxRate / 100).toStringAsFixed(2)}',
            ),
          ),
          findsOneWidget,
        );
        final totalRow = find
            .ancestor(of: find.text('Total').last, matching: find.byType(Row))
            .first;
        expect(
          find.descendant(
            of: totalRow,
            matching: find.text(
              '\u20b9 ${(99 + 99 * taxRate / 100).toStringAsFixed(2)}',
            ),
          ),
          findsOneWidget,
        );
        expect(find.text('Riyal Retail Store'), findsOneWidget);
        expect(find.text('Previous Balance'), findsOneWidget);
        expect(find.text('Create Order'), findsOneWidget);
        expect(provider.createdOrder, isNull);

        await tester.ensureVisible(find.text('Create Order'));
        await tester.tap(find.text('Create Order'));
        await tester.pumpAndSettle();
        expect(provider.createdOrder?['customer_id'], 'customer-1');
        expect(provider.createdOrder?['warehouse_id'], 'main');
        expect((provider.createdOrder?['items'] as List).single['quantity'], 1);
        expect(
          (provider.createdOrder?['items'] as List).single['unit_price'],
          99,
        );
        expect(
          (provider.createdOrder?['items'] as List).single['tax_rate'],
          taxRate,
        );
        expect(find.text('Sales order created successfully.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('stock shortage shows a clear error and lets the user edit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final provider = _OrderProvider()
      ..warehouseFails = false
      ..includeCustomer = true
      ..orderError = ApiException(
        statusCode: 409,
        message: jsonEncode({
          'detail': {
            'error': 'INSUFFICIENT_STOCK',
            'shortages': [
              {
                'product_id': 'rice',
                'product_name': 'Rice 10kg',
                'required_quantity': 1,
                'available_quantity': 0,
              },
            ],
          },
        }),
      );
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ApiProviderScope(
        notifier: provider,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const CreateDeliveryOrderScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Availability: Checked on order'), findsOneWidget);
    await tester.tap(find.byType(FormField<CustomerModel>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Riyal Retail Store').last);
    await tester.pumpAndSettle();
    final warehouseField = find.byType(DropdownButtonFormField<String>);
    await tester.ensureVisible(warehouseField);
    await tester.tap(warehouseField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Main Warehouse (WH001)').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Add one Rice 10kg'));
    await tester.tap(find.byTooltip('Add one Rice 10kg'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview Sales Order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create Order'));
    await tester.pumpAndSettle();

    expect(
      find.text('Not enough stock in Main Warehouse to create this order.'),
      findsOneWidget,
    );
    expect(find.text('Rice 10kg: 0 available, 1 needed.'), findsOneWidget);
    expect(find.textContaining('INSUFFICIENT_STOCK'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Create Order'),
          )
          .onPressed,
      isNull,
    );
    await tester.ensureVisible(find.text('Back to Edit'));
    await tester.tap(find.text('Back to Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Sales Order Preview'), findsNothing);
    expect(find.text('Create Order'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
