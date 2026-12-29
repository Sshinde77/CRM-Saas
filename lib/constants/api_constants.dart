class ApiConstants {
  const ApiConstants._();

  static const String _configuredBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: '',
  );
  static const String _productionBaseUrl =
      'https://crm-saas-backend.bsmart.workers.dev';

  // Use API_BASE_URL only when a developer intentionally points the app at a
  // different API, such as the optional local CORS proxy.
  static String get baseUrl {
    if (_configuredBaseUrl.trim().isNotEmpty) {
      return _configuredBaseUrl.trim();
    }

    return _productionBaseUrl;
  }

  static const Duration requestTimeout = Duration(seconds: 20);
  static const Duration loginRequestTimeout = Duration(seconds: 60);

  static const String acceptHeader = 'accept';
  static const String authorizationHeader = 'Authorization';
  static const String contentTypeHeader = 'Content-Type';
  static const String jsonMimeType = 'application/json';
  static const String bearerPrefix = 'Bearer';

  static const Map<String, String> defaultHeaders = {
    acceptHeader: jsonMimeType,
    contentTypeHeader: 'application/json; charset=utf-8',
  };

  static Map<String, String> authorizedHeaders(String token) {
    return {...defaultHeaders, authorizationHeader: '$bearerPrefix $token'};
  }
}

class ApiEndpoints {
  const ApiEndpoints._();

  static const String health = '/health';
  static const String adminDashboard = '/dashboard/admin';
  static const String salesDashboard = '/dashboard/me/sales';
  static const String deliveryDashboard = '/dashboard/me/delivery';
  static const String deliveryPartnerDashboard = '/dashboard/delivery-partner';
  static const String deliveryPartnerDashboardOrders =
      '/dashboard/delivery-partner/orders';

  static const String authLogin = '/auth/login';
  static const String authPhoneSendOtp = '/auth/phone/send-otp';
  static const String authPhoneVerifyOtp = '/auth/phone/verify-otp';
  static const String authRegister = '/auth/register';
  static const String authMe = '/auth/me';
  static const String authRefresh = '/auth/refresh';
  static const String authLogout = '/auth/logout';
  static const String pushDevicesRegister = '/notifications/devices/register';
  static String pushDeviceDelete(String deviceId) =>
      '/notifications/devices/$deviceId';
  static const String pushDevicesTest = '/notifications/devices/test';
  static const String notifications = '/notifications';
  static const String notificationsUnreadCount = '/notifications/unread-count';
  static String notificationRead(String id) => '/notifications/$id/read';
  static const String notificationsReadAll = '/notifications/read-all';
  static const String authChangePassword = '/auth/change-password';
  static const String plansList = '/plans';
  static const String rolesList = '/roles';
  static const String organizationsMe = '/organizations/me';
  static const String organizationsSettings = '/organizations/settings';
  static const String organizationsSettingsUploadFile =
      '/organizations/settings/upload-file';
  static const String organizationsSettingsLogo =
      '/organizations/settings/logo';
  static const String filesUpload = '/files/upload';
  static const String fileDetailTemplate = '/files/{file_id}';

  static const String customersList = '/customers';
  static const String customersCreate = '/customers';
  static const String customersDetailTemplate = '/customers/{customer_id}';
  static const String customersUpdateTemplate = '/customers/{customer_id}';
  static const String customersDeleteTemplate = '/customers/{customer_id}';
  static const String customersStatusTemplate =
      '/customers/{customer_id}/status';
  static const String customersLedgerTemplate =
      '/customers/{customer_id}/ledger';
  static const String customersPaymentsTemplate =
      '/customers/{customer_id}/payments';
  static const String customersPendingPaymentsTemplate =
      '/customers/{customer_id}/payments/pending';
  static const String customersCollectedPaymentsTemplate =
      '/customers/{customer_id}/payments/collected';
  static const String customerPaymentCollections =
      '/customer-payments/collections';
  static const String customersDocumentsTemplate =
      '/customers/{customer_id}/documents';
  static const String ordersList = '/orders';
  static const String ordersCreateAndDeliver = '/orders/create-and-deliver';
  static const String ordersDetailTemplate = '/orders/{order_id}';
  static const String ordersPaymentsTemplate = '/orders/{order_id}/payments';
  static const String ordersPickupConfirmTemplate =
      '/orders/{order_id}/pickup/confirm';
  static const String ordersConfirmTemplate = '/orders/{order_id}/confirm';
  static const String ordersCancelTemplate = '/orders/{order_id}/cancel';
  static const String ordersAssignDeliveryPartnerTemplate =
      '/orders/{order_id}/assign-delivery-partner';
  static const String leadsList = '/leads';
  static const String leadsDetailTemplate = '/leads/{lead_id}';
  static const String leadsConvertTemplate =
      '/leads/{lead_id}/convert-to-customer';
  static const String visitsList = '/visits';
  static const String followUpsList = '/follow-ups';
  static const String visitFollowUpsTemplate = '/visits/{visit_id}/follow-ups';
  static const String deliveriesList = '/deliveries';
  static const String deliveriesPartners = '/deliveries/partners';
  static const String deliveryCollections = '/deliveries/collections';
  static String deliveryCollectionReconcile(String id) =>
      '/deliveries/collections/$id/reconcile';
  static const String deliveriesDetailTemplate =
      '/deliveries/by-id/{delivery_id}';
  static const String deliveriesChallanPdfTemplate =
      '/deliveries/{delivery_id}/challan/pdf';
  static const String deliveriesAcceptTemplate =
      '/deliveries/{delivery_id}/accept';
  static const String deliveriesPickTemplate = '/deliveries/{delivery_id}/pick';
  static const String deliveriesReadyTemplate =
      '/deliveries/{delivery_id}/ready';
  static const String deliveriesLoadTemplate = '/deliveries/{delivery_id}/load';
  static const String deliveriesLoadBatch = '/deliveries/load-batch';
  static const String deliveriesRejectTemplate =
      '/deliveries/{delivery_id}/reject';
  static const String deliveriesConfirmTemplate =
      '/deliveries/{delivery_id}/confirm';
  static const String deliveriesAppCapacityTemplate =
      '/deliveries/{delivery_id}/app/delivery-capacity';
  static const String deliveriesAppConfirmTemplate =
      '/deliveries/{delivery_id}/app/confirm';
  static const String vehicleStock = '/vehicle-stock';
  static const String inventoryList = '/inventory';
  static const String vehicleStockLoading = '/vehicle-stock/loading';
  static const String vehicleStockCurrentTemplate =
      '/vehicle-stock/current/{delivery_partner_id}';
  static String vehicleStockApprove(String sessionId) =>
      '/vehicle-stock/$sessionId/closure/approve';
  static String vehicleStockReject(String sessionId) =>
      '/vehicle-stock/$sessionId/closure/reject';
  static const String vehicleStockEndOfDayTemplate =
      '/vehicle-stock/{session_id}/end-of-day';
  static const String vehicleStockReconcileTemplate =
      '/vehicle-stock/{session_id}/reconcile';
  static const String vehicleStockConfirmTemplate =
      '/vehicle-stock/{session_id}/confirm';
  static const String vehicleStockExtraLoadTemplate =
      '/vehicle-stock/{session_id}/extra-load';
  static const String vehicleStockReconciliationsTemplate =
      '/vehicle-stock/{session_id}/reconciliations';
  static const String vehiclesList = '/vehicles';
  static const String attendanceMe = '/attendance/me';
  static const String attendanceCheckIn = '/attendance/check-in';
  static String attendanceRecord(String id) => '/attendance/$id';
  static const String leavesList = '/leaves';
  static const String leavesMe = '/leaves/me';
  static const String leaveDetailTemplate = '/leaves/{leave_id}';
  static const String usersMeLocation = '/users/me/location';
  static const String expensesList = '/expenses';
  static const String expenseCategories = '/expenses/categories';
  static const String expenseDetailTemplate = '/expenses/{expense_id}';
  static const String expenseReceiptTemplate = '/expenses/{expense_id}/receipt';
  static const String quotationsList = '/quotations';
  static const String quotationsDetailTemplate = '/quotations/{quotation_id}';
  static const String quotationsPdfTemplate = '/quotations/{quotation_id}/pdf';
  static const String quotationsConvertTemplate =
      '/quotations/{quotation_id}/convert-to-order';
  static const String warehousesList = '/warehouses';
  static const String suppliersList = '/suppliers';
  static const String purchasesList = '/purchases';
  static const String categoriesList = '/categories';
  static const String brandsList = '/brands';
  static const String productsList = '/products';

  static const String ordersWhatsappHistoryTemplate =
      '/orders/{order_id}/whatsapp';
  static const String deliveryOrdersWhatsappInvoiceTemplate =
      '/delivery/orders/{order_id}/whatsapp/invoice';
  static const String ordersWhatsappInvoiceTemplate =
      '/orders/{order_id}/whatsapp/invoice';
  static const String ordersWhatsappReceiptTemplate =
      '/orders/{order_id}/whatsapp/receipt';
  static const String invoicesPdfTemplate = '/invoices/{invoice_id}/pdf';
  static const String ordersPaymentReceiptPdfTemplate =
      '/orders/{order_id}/payments/{payment_id}/receipt/pdf';

  static const String usersList = '/users';
  static const String usersAssignable = '/users/assignable';
  static const String usersCreate = '/users';
  static const String usersDetailTemplate = '/users/{user_id}';
  static const String usersUpdateTemplate = '/users/{user_id}';
  static const String usersDeleteTemplate = '/users/{user_id}';
  static const String usersStatusTemplate = '/users/{user_id}/status';
  static const String usersIdentityProofTemplate =
      '/users/{user_id}/identity-proof';
  static const String usersFilesTemplate = '/users/{user_id}/files/{field}';
  static const String usersResetPasswordTemplate =
      '/users/{user_id}/reset-password';

  static const String plans = plansList;
  static const String roles = rolesList;
  static const String customers = customersList;
  static const String users = usersList;

  static String customersOverview(String customerId) =>
      '${customersDetail(customerId)}/overview';

  static String customersDetail(String customerId) =>
      customersDetailTemplate.replaceFirst('{customer_id}', customerId);

  static String customersUpdate(String customerId) =>
      customersUpdateTemplate.replaceFirst('{customer_id}', customerId);

  static String customersDelete(String customerId) =>
      customersDeleteTemplate.replaceFirst('{customer_id}', customerId);

  static String customersStatus(String customerId) =>
      customersStatusTemplate.replaceFirst('{customer_id}', customerId);

  static String customersLedger(String customerId) =>
      customersLedgerTemplate.replaceFirst('{customer_id}', customerId);

  static String customersPayments(String customerId) =>
      customersPaymentsTemplate.replaceFirst('{customer_id}', customerId);

  static String customersPendingPayments(String customerId) =>
      customersPendingPaymentsTemplate.replaceFirst(
        '{customer_id}',
        customerId,
      );

  static String customersCollectedPayments(String customerId) =>
      customersCollectedPaymentsTemplate.replaceFirst(
        '{customer_id}',
        customerId,
      );

  static String customersDocuments(String customerId) =>
      customersDocumentsTemplate.replaceFirst('{customer_id}', customerId);

  static String fileDetail(String fileId) =>
      fileDetailTemplate.replaceFirst('{file_id}', fileId);

  static String ordersDetail(String orderId) =>
      ordersDetailTemplate.replaceFirst('{order_id}', orderId);

  static String ordersPayments(String orderId) =>
      ordersPaymentsTemplate.replaceFirst('{order_id}', orderId);

  static String ordersPickupConfirm(String orderId) =>
      ordersPickupConfirmTemplate.replaceFirst('{order_id}', orderId);

  static String ordersConfirm(String orderId) =>
      ordersConfirmTemplate.replaceFirst('{order_id}', orderId);

  static String ordersCancel(String orderId) =>
      ordersCancelTemplate.replaceFirst('{order_id}', orderId);

  static String ordersAssignDeliveryPartner(String orderId) =>
      ordersAssignDeliveryPartnerTemplate.replaceFirst('{order_id}', orderId);

  static String quotationsDetail(String quotationId) =>
      quotationsDetailTemplate.replaceFirst('{quotation_id}', quotationId);

  static String leadsDetail(String leadId) =>
      leadsDetailTemplate.replaceFirst('{lead_id}', leadId);

  static String leadsConvert(String leadId) =>
      leadsConvertTemplate.replaceFirst('{lead_id}', leadId);

  static String visitFollowUps(String visitId) =>
      visitFollowUpsTemplate.replaceFirst('{visit_id}', visitId);

  static String deliveriesAccept(String deliveryId) =>
      deliveriesAcceptTemplate.replaceFirst('{delivery_id}', deliveryId);

  static String deliveriesPick(String deliveryId) =>
      deliveriesPickTemplate.replaceFirst('{delivery_id}', deliveryId);

  static String deliveriesReady(String deliveryId) =>
      deliveriesReadyTemplate.replaceFirst('{delivery_id}', deliveryId);

  static String deliveriesLoad(String deliveryId) =>
      deliveriesLoadTemplate.replaceFirst('{delivery_id}', deliveryId);

  static String deliveriesReject(String deliveryId) =>
      deliveriesRejectTemplate.replaceFirst('{delivery_id}', deliveryId);

  static String deliveriesDetail(String deliveryId) =>
      deliveriesDetailTemplate.replaceFirst('{delivery_id}', deliveryId);

  static String deliveriesChallanPdf(String deliveryId) =>
      deliveriesChallanPdfTemplate.replaceFirst('{delivery_id}', deliveryId);

  static String deliveriesConfirm(String deliveryId) =>
      deliveriesConfirmTemplate.replaceFirst('{delivery_id}', deliveryId);

  static String deliveriesAppCapacity(String deliveryId) =>
      deliveriesAppCapacityTemplate.replaceFirst('{delivery_id}', deliveryId);

  static String deliveriesAppConfirm(String deliveryId) =>
      deliveriesAppConfirmTemplate.replaceFirst('{delivery_id}', deliveryId);

  static String expenseDetail(String expenseId) =>
      expenseDetailTemplate.replaceFirst('{expense_id}', expenseId);

  static String expenseReceipt(String expenseId) =>
      expenseReceiptTemplate.replaceFirst('{expense_id}', expenseId);

  static String leaveDetail(String leaveId) =>
      leaveDetailTemplate.replaceFirst('{leave_id}', leaveId);

  static String vehicleStockCurrent(String deliveryPartnerId) =>
      vehicleStockCurrentTemplate.replaceFirst(
        '{delivery_partner_id}',
        deliveryPartnerId,
      );

  static String vehicleStockEndOfDay(String sessionId) =>
      vehicleStockEndOfDayTemplate.replaceFirst('{session_id}', sessionId);

  static String vehicleStockReconcile(String sessionId) =>
      vehicleStockReconcileTemplate.replaceFirst('{session_id}', sessionId);

  static String vehicleStockConfirm(String sessionId) =>
      vehicleStockConfirmTemplate.replaceFirst('{session_id}', sessionId);

  static String vehicleStockExtraLoad(String sessionId) =>
      vehicleStockExtraLoadTemplate.replaceFirst('{session_id}', sessionId);

  static String vehicleStockReconciliations(String sessionId) =>
      vehicleStockReconciliationsTemplate.replaceFirst(
        '{session_id}',
        sessionId,
      );

  static String quotationsPdf(String quotationId) =>
      quotationsPdfTemplate.replaceFirst('{quotation_id}', quotationId);

  static String quotationsConvert(String quotationId) =>
      quotationsConvertTemplate.replaceFirst('{quotation_id}', quotationId);

  static String usersDetail(String userId) =>
      usersDetailTemplate.replaceFirst('{user_id}', userId);

  static String usersUpdate(String userId) =>
      usersUpdateTemplate.replaceFirst('{user_id}', userId);

  static String usersDelete(String userId) =>
      usersDeleteTemplate.replaceFirst('{user_id}', userId);

  static String usersStatus(String userId) =>
      usersStatusTemplate.replaceFirst('{user_id}', userId);

  static String usersIdentityProof(String userId) =>
      usersIdentityProofTemplate.replaceFirst('{user_id}', userId);

  static String usersFiles(String userId, String field) => usersFilesTemplate
      .replaceFirst('{user_id}', userId)
      .replaceFirst('{field}', field);

  static String usersResetPassword(String userId) =>
      usersResetPasswordTemplate.replaceFirst('{user_id}', userId);

  static String ordersWhatsappHistory(String orderId) =>
      ordersWhatsappHistoryTemplate.replaceFirst('{order_id}', orderId);

  static String deliveryOrdersWhatsappInvoice(String orderId) =>
      deliveryOrdersWhatsappInvoiceTemplate.replaceFirst(
        '{order_id}',
        orderId,
      );

  static String ordersWhatsappInvoice(String orderId) =>
      ordersWhatsappInvoiceTemplate.replaceFirst('{order_id}', orderId);

  static String ordersWhatsappReceipt(String orderId) =>
      ordersWhatsappReceiptTemplate.replaceFirst('{order_id}', orderId);

  static String invoicesPdf(String invoiceId) =>
      invoicesPdfTemplate.replaceFirst('{invoice_id}', invoiceId);

  static String ordersPaymentReceiptPdf(String orderId, String paymentId) =>
      ordersPaymentReceiptPdfTemplate
          .replaceFirst('{order_id}', orderId)
          .replaceFirst('{payment_id}', paymentId);
}
