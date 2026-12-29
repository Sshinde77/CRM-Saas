import 'dart:async';
import '../models/delivery_attendance_record.dart';

import '../models/list_pagination.dart';

import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart';

import '../models/api_response.dart';
import '../models/customer_activity_models.dart';
import '../models/customer_model.dart';
import '../models/customer_overview.dart';
import '../models/delivery_detail_model.dart';
import '../models/delivery_expense_model.dart';
import '../models/app_user.dart';
import '../models/auth_models.dart';
import '../services/api_service.dart';
import '../services/push_notification_service.dart';
import '../models/role_model.dart';
import '../core/roles/mobile_access.dart';

class ApiProvider extends ChangeNotifier {
  ApiProvider({ApiService? apiService})
    : _apiService = apiService ?? ApiService();

  final ApiService _apiService;

  int _activeRequestCount = 0;
  String? _errorMessage;
  AuthSession? _session;
  CurrentUserProfile? _currentUser;
  AuthMeResponse? _authMe;
  List<RoleModel>? _roles;

  bool get isLoading => _activeRequestCount > 0;
  String? get errorMessage => _errorMessage;
  AuthSession? get session => _session;
  CurrentUserProfile? get currentUser => _currentUser;
  AuthMeResponse? get authMe => _authMe;
  List<RoleModel>? get roles => _roles;
  bool get isAuthenticated => (_session?.accessToken ?? '').trim().isNotEmpty;
  ApiService get service => _apiService;

  bool can(String module, String action) =>
      _authMe?.can(module, action) ?? false;
  bool canView(String module) => can(module, 'view');

  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      final session = await _apiService.login(
        request: LoginRequest(email: email, password: password),
      );
      return await _completeLogin(session);
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<AuthSession> loginWithGoogle({required String idToken}) async {
    _setLoading(true);
    _errorMessage = null;
    try {
      final session = await _apiService.loginWithGoogle(idToken: idToken);
      return await _completeLogin(session);
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<AuthSession> loginWithApple({
    required String identityToken,
    required String nonce,
    String? authorizationCode,
    String? email,
    String? givenName,
    String? familyName,
  }) async {
    _setLoading(true);
    _errorMessage = null;
    try {
      final session = await _apiService.loginWithApple(
        identityToken: identityToken,
        nonce: nonce,
        authorizationCode: authorizationCode,
        email: email,
        givenName: givenName,
        familyName: familyName,
      );
      return await _completeLogin(session);
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<({String detail, int resendAfter})> sendPhoneOtp({
    required String phone,
  }) async {
    _setLoading(true);
    _errorMessage = null;
    try {
      return await _apiService.sendPhoneOtp(phone: phone);
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<AuthSession> loginWithPhoneOtp({
    required String phone,
    required String code,
  }) async {
    _setLoading(true);
    _errorMessage = null;
    try {
      final session = await _apiService.verifyPhoneOtp(
        phone: phone,
        code: code,
      );
      return await _completeLogin(session);
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<AuthSession> _completeLogin(AuthSession session) async {
    _session = null;
    _authMe = null;
    _currentUser = null;
    _confirmedShift = null;
    _roles = null;
    late final AuthMeResponse authMe;
    try {
      authMe = await _apiService.fetchAuthMeDetails();
    } catch (_) {
      await ApiService.clearLocalAuthState();
      rethrow;
    }
    if (!acceptsMobileProfile(session.user?.role, authMe)) {
      // Login responses are persisted by ApiService before auth/me is fetched.
      // Remove that session so an unsupported role cannot enter on restart.
      try {
        await _apiService.logout();
      } catch (_) {
        await ApiService.clearLocalAuthState();
      }
      _session = null;
      _currentUser = null;
      _confirmedShift = null;
      _authMe = null;
      throw const ApiException(
        message: 'This account does not have verified mobile workspace access.',
        code: 'role_not_supported',
      );
    }

    _session = session;
    _authMe = authMe;
    _currentUser = authMe.user ?? session.user;
    notifyListeners();
    // Registration is best-effort and must not block the login flow.
    if (kDebugMode)
      debugPrint('[AUTH] login successful; starting FCM token registration');
    unawaited(PushNotificationService.instance.registerForSignedInUser());
    return session;
  }

  Future<ApiResponse<void>> registerOrganization({
    required RegisterOrganizationRequest request,
  }) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      final response = await _apiService.registerOrganization(request: request);
      notifyListeners();
      return response;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<CurrentUserProfile?> fetchCurrentUserProfile({
    bool force = false,
  }) async {
    if (!force && _currentUser != null) {
      return _currentUser;
    }

    _setLoading(true);
    _errorMessage = null;

    try {
      final profile = await _apiService.fetchCurrentUserProfile();
      _currentUser = profile;
      notifyListeners();
      return profile;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<AuthMeResponse?> fetchAuthMe({bool force = false}) async {
    if (!force && _authMe != null) {
      return _authMe;
    }

    _setLoading(true);
    _errorMessage = null;

    try {
      final authMe = await _apiService.fetchAuthMeDetails();
      _authMe = authMe;
      _currentUser = authMe.user ?? _currentUser;
      notifyListeners();
      return authMe;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  /// Shows the profile saved on this device while the server one is loading.
  void useSavedProfile(AuthMeResponse saved) {
    _authMe = saved;
    _currentUser = saved.user ?? _currentUser;
    notifyListeners();
  }

  /// The server rejected the session: forget the signed-in user.
  void forgetSession() {
    _session = null;
    _currentUser = null;
    _confirmedShift = null;
    _authMe = null;
    _roles = null;
    notifyListeners();
  }

  void resetRoleCatalog() {
    _roles = null;
  }

  Future<List<RoleModel>> fetchRoles({bool force = false}) async {
    if (!force && _roles != null) {
      return _roles!;
    }

    _setLoading(true);
    _errorMessage = null;

    try {
      final roles = await _apiService.fetchRoles();
      _roles = roles;
      notifyListeners();
      return roles;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<List<AppUser>> fetchAssignableUsers() async {
    _setLoading(true);
    _errorMessage = null;

    try {
      final users = await _apiService.fetchAssignableUsers();
      notifyListeners();
      return users;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<List<AppUser>> fetchDeliveryPartners() =>
      _apiService.fetchDeliveryPartners();

  Future<List<CustomerModel>> fetchCustomers({
    ListPagination? pagination,
    String? search,
    String? category,
    bool? isActive,
    String? assignedSalesOfficerId,
    bool? hasCollectable,
  }) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      return await _apiService.fetchCustomers(
        pagination: pagination,
        search: search,
        category: category,
        isActive: isActive,
        assignedSalesOfficerId: assignedSalesOfficerId,
        hasCollectable: hasCollectable,
      );
    } catch (error) {
      _errorMessage = error.toString();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<PaginatedResult<CustomerModel>> fetchPaginatedCustomers({
    int page = 1,
    int pageSize = 10,
    String? search,
    String? category,
    bool? isActive,
    String? assignedSalesOfficerId,
  }) => _apiService.fetchPaginatedCustomers(
    page: page,
    pageSize: pageSize,
    search: search,
    category: category,
    isActive: isActive,
    assignedSalesOfficerId: assignedSalesOfficerId,
  );

  Future<List<Map<String, dynamic>>> fetchLeads({
    ListPagination? pagination,
    String? status,
  }) {
    return _apiService.fetchLeads(pagination: pagination, status: status);
  }

  Future<List<Map<String, dynamic>>> fetchDeliveryPartnerDeliveries({
    ListPagination? pagination,
    required String deliveryPartnerId,
  }) {
    return _apiService.fetchDeliveryPartnerDeliveries(
      pagination: pagination,
      deliveryPartnerId: deliveryPartnerId,
    );
  }

  Future<List<Map<String, dynamic>>> fetchDeliveryCollections({
    ListPagination? pagination,
  }) {
    return _apiService.fetchDeliveryCollections(pagination: pagination);
  }

  Future<Map<String, dynamic>> fetchDeliveryCollectionsView({
    required String view,
    String? status,
    ListPagination? pagination,
  }) {
    return _apiService.fetchDeliveryCollectionsView(
      view: view,
      status: status,
      pagination: pagination,
    );
  }

  Future<Map<String, dynamic>> recordCustomerCollection({
    required String customerId,
    required double amount,
    required String paymentMethod,
    required String paymentDate,
    String? reference,
    String? notes,
    String? paymentProofUrl,
  }) {
    return _apiService.recordCustomerCollection(
      customerId: customerId,
      amount: amount,
      paymentMethod: paymentMethod,
      paymentDate: paymentDate,
      reference: reference,
      notes: notes,
      paymentProofUrl: paymentProofUrl,
    );
  }

  Future<Map<String, dynamic>> recordOrderPayment({
    required String orderId,
    required Map<String, dynamic> payload,
  }) {
    return _apiService.recordOrderPayment(orderId: orderId, payload: payload);
  }

  Future<Map<String, dynamic>> confirmOrderPickup({
    required String orderId,
    required Map<String, dynamic> payload,
  }) {
    return _apiService.confirmOrderPickup(orderId: orderId, payload: payload);
  }

  Future<Map<String, dynamic>> fetchOrderWhatsAppHistory(String orderId) {
    return _apiService.fetchOrderWhatsAppHistory(orderId);
  }

  Future<Map<String, dynamic>> resendOrderInvoice({
    required String orderId,
    String? invoiceId,
  }) {
    return _apiService.resendOrderInvoice(
      orderId: orderId,
      invoiceId: invoiceId,
    );
  }

  Future<Map<String, dynamic>> resendDeliveryOrderInvoice({
    required String orderId,
    String? invoiceId,
  }) => _apiService.resendDeliveryOrderInvoice(
    orderId: orderId,
    invoiceId: invoiceId,
  );

  Future<Map<String, dynamic>> confirmVehicleStock(String sessionId) =>
      _apiService.confirmVehicleStock(sessionId);

  Future<Map<String, dynamic>> resendOrderReceipt({
    required String orderId,
    required String paymentId,
  }) {
    return _apiService.resendOrderReceipt(
      orderId: orderId,
      paymentId: paymentId,
    );
  }

  Future<List<int>> downloadInvoicePdf(
    String invoiceId, {
    String format = 'detailed',
  }) {
    return _apiService.downloadInvoicePdf(invoiceId, format: format);
  }

  Future<List<int>> downloadPaymentReceiptPdf(
    String orderId,
    String paymentId,
  ) {
    return _apiService.downloadPaymentReceiptPdf(orderId, paymentId);
  }

  Future<Map<String, dynamic>> fetchDeliveryPartnerDashboard() {
    return _apiService.fetchDeliveryPartnerDashboard();
  }

  Future<Map<String, dynamic>> fetchSalesDashboard({String period = 'today'}) {
    return _apiService.fetchSalesDashboard(period: period);
  }

  Future<Map<String, dynamic>> fetchDeliveryDashboard({
    String period = 'today',
  }) {
    return _apiService.fetchDeliveryDashboard(period: period);
  }

  Future<List<Map<String, dynamic>>> fetchDeliveryPartnerCompanyOrders({
    ListPagination? pagination,
    String? status,
    String? fulfilmentStatus,
    String? customerId,
    String? search,
    int limit = 50,
    int offset = 0,
  }) {
    return _apiService.fetchDeliveryPartnerCompanyOrders(
      pagination: pagination,
      status: status,
      fulfilmentStatus: fulfilmentStatus,
      customerId: customerId,
      search: search,
      limit: limit,
      offset: offset,
    );
  }

  Future<DeliveryDetail> fetchDeliveryById(String deliveryId) {
    return _apiService.fetchDeliveryById(deliveryId);
  }

  Future<List<int>> downloadDeliveryChallan(String deliveryId) {
    return _apiService.downloadDeliveryChallan(deliveryId);
  }

  Future<Map<String, dynamic>> acceptDelivery(String deliveryId) {
    return _apiService.acceptDelivery(deliveryId);
  }

  Future<Map<String, dynamic>> pickDelivery({
    required String deliveryId,
    required List<Map<String, dynamic>> items,
  }) => _apiService.pickDelivery(deliveryId: deliveryId, items: items);

  Future<Map<String, dynamic>> markDeliveryReady(String deliveryId) =>
      _apiService.markDeliveryReady(deliveryId);

  Future<Map<String, dynamic>> loadDelivery(String deliveryId) =>
      _apiService.loadDelivery(deliveryId);

  Future<Map<String, dynamic>> dispatchDelivery(String deliveryId) =>
      _apiService.dispatchDelivery(deliveryId);

  Future<Map<String, dynamic>> rejectDelivery({
    required String deliveryId,
    required String reason,
  }) {
    return _apiService.rejectDelivery(deliveryId: deliveryId, reason: reason);
  }

  Future<Map<String, dynamic>> confirmDelivery({
    required String deliveryId,
    required Map<String, dynamic> payload,
  }) {
    return _apiService.confirmDelivery(
      deliveryId: deliveryId,
      payload: payload,
    );
  }

  Future<DeliveryCapacity> fetchDeliveryCapacity(String deliveryId) =>
      _apiService.fetchDeliveryCapacity(deliveryId);

  Future<Map<String, dynamic>> confirmAppDelivery({
    required String deliveryId,
    required Map<String, dynamic> payload,
  }) =>
      _apiService.confirmAppDelivery(deliveryId: deliveryId, payload: payload);

  Future<List<Map<String, dynamic>>> fetchOrders({
    String? status,
    String? fulfilmentStatus,
    String? customerId,
    String? assignedDeliveryPartnerId,
    String? search,
  }) {
    return _apiService.fetchOrders(
      status: status,
      fulfilmentStatus: fulfilmentStatus,
      customerId: customerId,
      assignedDeliveryPartnerId: assignedDeliveryPartnerId,
      search: search,
    );
  }

  Future<PaginatedResult<Map<String, dynamic>>> fetchPaginatedOrders({
    int page = 1,
    int limit = 10,
    String? status,
    String? fulfilmentStatus,
    String? customerId,
    String? assignedDeliveryPartnerId,
    String? search,
  }) {
    return _apiService.fetchPaginatedOrders(
      page: page,
      limit: limit,
      status: status,
      fulfilmentStatus: fulfilmentStatus,
      customerId: customerId,
      assignedDeliveryPartnerId: assignedDeliveryPartnerId,
      search: search,
    );
  }

  Future<Map<String, dynamic>> fetchOrderById(String orderId) {
    return _apiService.fetchOrderById(orderId);
  }

  Future<Map<String, dynamic>> createOrder({
    required Map<String, dynamic> request,
  }) {
    return _apiService.createOrder(request: request);
  }

  Future<Map<String, dynamic>> createOrderAndDeliver({
    required Map<String, dynamic> request,
    required String idempotencyKey,
  }) {
    return _apiService.createOrderAndDeliver(
      request: request,
      idempotencyKey: idempotencyKey,
    );
  }

  Future<CustomerOverview> fetchCustomerOverview(String customerId) {
    return _apiService.fetchCustomerOverview(customerId);
  }

  Future<Map<String, dynamic>> updateOrder({
    required String orderId,
    required Map<String, dynamic> request,
  }) {
    return _apiService.updateOrder(orderId: orderId, request: request);
  }

  Future<Map<String, dynamic>> assignOrderDeliveryPartner({
    required String orderId,
    required String deliveryPartnerId,
  }) {
    return _apiService.assignOrderDeliveryPartner(
      orderId: orderId,
      deliveryPartnerId: deliveryPartnerId,
    );
  }

  Future<Map<String, dynamic>> confirmOrder(String orderId) {
    return _apiService.confirmOrder(orderId);
  }

  Future<Map<String, dynamic>> cancelOrder({
    required String orderId,
    required String reason,
    String? notes,
  }) {
    return _apiService.cancelOrder(
      orderId: orderId,
      reason: reason,
      notes: notes,
    );
  }

  Future<Map<String, dynamic>?> fetchCurrentVehicleStock(
    String deliveryPartnerId,
  ) {
    return _apiService.fetchCurrentVehicleStock(deliveryPartnerId);
  }

  Future<List<Map<String, dynamic>>> fetchVehicleStockSessions({
    ListPagination? pagination,
    String? status,
    String? deliveryPartnerId,
  }) {
    return _apiService.fetchVehicleStockSessions(
      pagination: pagination,
      status: status,
      deliveryPartnerId: deliveryPartnerId,
    );
  }

  Future<Map<String, dynamic>> addExtraVehicleStock({
    required String sessionId,
    required List<Map<String, dynamic>> items,
  }) => _apiService.addExtraVehicleStock(sessionId: sessionId, items: items);

  Future<List<Map<String, dynamic>>> fetchVehicleStockReconciliations(
    String sessionId,
  ) => _apiService.fetchVehicleStockReconciliations(sessionId);

  Future<List<Map<String, dynamic>>> fetchAssignedVehicles(
    String deliveryPartnerId,
  ) => _apiService.fetchAssignedVehicles(deliveryPartnerId);

  Future<Map<String, dynamic>> loadDeliveryBatch(List<String> deliveryIds) =>
      _apiService.loadDeliveryBatch(deliveryIds);

  Future<Map<String, dynamic>> loadVehicleStock({
    required String deliveryPartnerId,
    required DateTime date,
    required List<Map<String, dynamic>> items,
  }) {
    return _apiService.loadVehicleStock(
      deliveryPartnerId: deliveryPartnerId,
      date: date,
      items: items,
    );
  }

  Future<void> reviewVehicleStockClosure({
    required String sessionId,
    String? rejectReason,
  }) => _apiService.reviewVehicleStockClosure(
    sessionId: sessionId,
    rejectReason: rejectReason,
  );

  Future<Map<String, dynamic>> submitEndOfDayReturn({
    required String sessionId,
    required List<Map<String, dynamic>> items,
  }) {
    return _apiService.submitEndOfDayReturn(sessionId: sessionId, items: items);
  }

  Future<Map<String, dynamic>> reconcileVehicleStock({
    required String sessionId,
    required Map<String, dynamic> payload,
  }) {
    return _apiService.reconcileVehicleStock(
      sessionId: sessionId,
      payload: payload,
    );
  }

  Future<List<Map<String, dynamic>>> fetchMyAttendance({
    ListPagination? pagination,
  }) {
    return _apiService.fetchMyAttendance(pagination: pagination);
  }

  Future<Map<String, dynamic>> checkInAttendance(String type) {
    return _saveCheckpoint(type);
  }

  DeliveryAttendanceRecord? _confirmedShift;
  bool _writingShift = false;
  bool get writingShift => _writingShift;
  DeliveryAttendanceRecord? currentShift(DeliveryAttendanceRecord? row) {
    final saved = _confirmedShift;
    if (saved == null || !isSameDate(saved.date, DateTime.now())) return row;
    if (row == null) return saved;
    return DeliveryAttendanceRecord(
      date: row.date,
      rawStatus: row.rawStatus,
      officeCheckIn: row.checkIn ?? saved.checkIn,
      departure: row.departure ?? saved.departure,
      returnToOffice: row.returnToOffice ?? saved.returnToOffice,
      finalCheckOut: row.checkOut ?? saved.checkOut,
    );
  }

  Future<Map<String, dynamic>> _saveCheckpoint(String type) async {
    if (_writingShift) throw StateError('Attendance update pending');
    final session = _session;
    _writingShift = true;
    notifyListeners();
    try {
      final result = await _apiService.checkInAttendance(type);
      if (session != _session) return result;
      final body = result['attendance'] ?? result['record'] ?? result;
      final record = DeliveryAttendanceRecord.fromJson(
        body is Map<String, dynamic> ? body : result,
      );
      _confirmedShift = currentShift(record);
      return result;
    } finally {
      _writingShift = false;
      notifyListeners();
    }
  }

  Future<List<Map<String, dynamic>>> fetchMyLeaves({
    ListPagination? pagination,
  }) {
    return _apiService.fetchMyLeaves(pagination: pagination);
  }

  Future<Map<String, dynamic>> createLeave({
    required String leaveType,
    required DateTime startDate,
    required DateTime endDate,
    required String reason,
  }) {
    return _apiService.createLeave(
      leaveType: leaveType,
      startDate: startDate,
      endDate: endDate,
      reason: reason,
    );
  }

  Future<void> deleteLeave(String leaveId) {
    return _apiService.deleteLeave(leaveId);
  }

  Future<void> shareMyLocation({
    required double latitude,
    required double longitude,
    double? accuracyMeters,
    String? label,
    DateTime? capturedAt,
  }) {
    return _apiService.shareMyLocation(
      latitude: latitude,
      longitude: longitude,
      accuracyMeters: accuracyMeters,
      label: label,
      capturedAt: capturedAt,
    );
  }

  Future<List<String>> fetchExpenseCategories() {
    return _apiService.fetchExpenseCategories();
  }

  Future<List<DeliveryExpense>> fetchExpenses({
    ListPagination? pagination,
    String? submittedBy,
  }) {
    return _apiService.fetchExpenses(
      pagination: pagination,
      submittedBy: submittedBy,
    );
  }

  Future<DeliveryExpense> createExpense(DeliveryExpenseRequest request) {
    return _apiService.createExpense(request);
  }

  Future<DeliveryExpense> updateExpense({
    required String expenseId,
    required DeliveryExpenseRequest request,
  }) {
    return _apiService.updateExpense(expenseId: expenseId, request: request);
  }

  Future<void> deleteExpense(String expenseId) {
    return _apiService.deleteExpense(expenseId);
  }

  Future<String?> uploadExpenseReceipt({
    required String expenseId,
    required Uint8List fileBytes,
    required String fileName,
  }) {
    return _apiService.uploadExpenseReceipt(
      expenseId: expenseId,
      fileBytes: fileBytes,
      fileName: fileName,
    );
  }

  Future<Map<String, dynamic>> fetchLeadById(String leadId) {
    return _apiService.fetchLeadById(leadId);
  }

  Future<Map<String, dynamic>> createLead({
    required Map<String, dynamic> request,
  }) {
    return _apiService.createLead(request: request);
  }

  Future<Map<String, dynamic>> updateLead({
    required String leadId,
    required Map<String, dynamic> request,
  }) {
    return _apiService.updateLead(leadId: leadId, request: request);
  }

  Future<Map<String, dynamic>> convertLeadToCustomer({
    required String leadId,
    required Map<String, dynamic> request,
  }) {
    return _apiService.convertLeadToCustomer(leadId: leadId, request: request);
  }

  Future<Map<String, dynamic>> createVisit({
    required Map<String, dynamic> request,
  }) {
    return _apiService.createVisit(request: request);
  }

  Future<Map<String, dynamic>> createFollowUp({
    required Map<String, dynamic> request,
  }) {
    return _apiService.createFollowUp(request: request);
  }

  Future<Map<String, dynamic>> createVisitFollowUp({
    required String visitId,
    required Map<String, dynamic> request,
  }) {
    return _apiService.createVisitFollowUp(visitId: visitId, request: request);
  }

  Future<List<Map<String, dynamic>>> fetchQuotations({
    ListPagination? pagination,
  }) {
    return _apiService.fetchQuotations(pagination: pagination);
  }

  Future<Map<String, dynamic>> createQuotation({
    required Map<String, dynamic> request,
  }) {
    return _apiService.createQuotation(request: request);
  }

  Future<Map<String, dynamic>> fetchQuotationById(String quotationId) {
    return _apiService.fetchQuotationById(quotationId);
  }

  Future<Map<String, dynamic>> updateQuotationStatus({
    required String quotationId,
    required String status,
  }) {
    return _apiService.updateQuotationStatus(
      quotationId: quotationId,
      status: status,
    );
  }

  Future<List<int>> downloadQuotationPdf(String quotationId) {
    return _apiService.downloadQuotationPdf(quotationId);
  }

  Future<List<Map<String, dynamic>>> fetchWarehouses({bool? isActive}) {
    return _apiService.fetchWarehouses(isActive: isActive);
  }

  Future<Map<String, dynamic>> convertQuotationToOrder({
    required String quotationId,
    required Map<String, dynamic> request,
  }) {
    return _apiService.convertQuotationToOrder(
      quotationId: quotationId,
      request: request,
    );
  }

  Future<void> deleteQuotation(String quotationId) {
    return _apiService.deleteQuotation(quotationId);
  }

  Future<List<Map<String, dynamic>>> fetchSuppliers({
    ListPagination? pagination,
    String? search,
    String? category,
    bool? isActive,
  }) {
    return _apiService.fetchSuppliers(
      pagination: pagination,
      search: search,
      category: category,
      isActive: isActive,
    );
  }

  Future<PaginatedResult<Map<String, dynamic>>> fetchPaginatedSuppliers({
    int page = 1,
    int pageSize = 10,
    String? search,
    String? category,
    bool? isActive,
  }) => _apiService.fetchPaginatedSuppliers(
    page: page,
    pageSize: pageSize,
    search: search,
    category: category,
    isActive: isActive,
  );

  Future<List<Map<String, dynamic>>> fetchCategories({
    ListPagination? pagination,
    String? search,
  }) {
    return _apiService.fetchCategories(pagination: pagination, search: search);
  }

  Future<List<Map<String, dynamic>>> fetchBrands({String? search}) {
    return _apiService.fetchBrands(search: search);
  }

  Future<Map<String, dynamic>> productForOrder(String id) =>
      _apiService.productForOrder(id);
  Future<List<Map<String, dynamic>>> fetchProducts({
    ListPagination? pagination,
    String? search,
    String? categoryId,
    bool? isActive,
    String? barcode,
  }) {
    return _apiService.fetchProducts(
      pagination: pagination,
      search: search,
      categoryId: categoryId,
      isActive: isActive,
      barcode: barcode,
    );
  }

  Future<PaginatedResult<Map<String, dynamic>>> fetchPaginatedProducts({
    int page = 1,
    int pageSize = 10,
    String? search,
    String? categoryId,
    bool? isActive,
    String? barcode,
  }) {
    return _apiService.fetchPaginatedProducts(
      page: page,
      pageSize: pageSize,
      search: search,
      categoryId: categoryId,
      isActive: isActive,
      barcode: barcode,
    );
  }

  Future<List<Map<String, dynamic>>> fetchStockBoard({
    ListPagination? pagination,
    String? search,
    String? categoryId,
    bool? isActive,
    String? warehouseId,
  }) {
    return _apiService.fetchStockBoard(
      pagination: pagination,
      search: search,
      categoryId: categoryId,
      isActive: isActive,
      warehouseId: warehouseId,
    );
  }

  Future<CustomerModel> fetchCustomerById(String customerId) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      return await _apiService.fetchCustomerById(customerId);
    } catch (error) {
      _errorMessage = error.toString();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<CustomerLedger> fetchCustomerLedger(String customerId) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      return await _apiService.fetchCustomerLedger(customerId);
    } catch (error) {
      _errorMessage = error.toString();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<List<CustomerOrderRecord>> fetchCustomerOrders(
    String customerId,
  ) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      return await _apiService.fetchCustomerOrders(customerId);
    } catch (error) {
      _errorMessage = error.toString();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<List<CustomerPaymentRecord>> fetchCustomerPayments(
    String customerId,
  ) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      return await _apiService.fetchCustomerPayments(customerId);
    } catch (error) {
      _errorMessage = error.toString();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<Map<String, dynamic>> fetchCustomerPendingPayments(
    String customerId, {
    int page = 1,
    int pageSize = 20,
    bool? overdue,
    String? paymentStatus,
    bool? excludeAwaitingApproval,
    String? search,
    String? sortBy,
    String? sortOrder,
  }) {
    return _apiService.fetchCustomerPendingPayments(
      customerId,
      page: page,
      pageSize: pageSize,
      overdue: overdue,
      paymentStatus: paymentStatus,
      excludeAwaitingApproval: excludeAwaitingApproval,
      search: search,
      sortBy: sortBy,
      sortOrder: sortOrder,
    );
  }

  Future<Map<String, dynamic>> fetchCustomerCollectedPayments(
    String customerId, {
    int page = 1,
    int pageSize = 20,
    String? paymentMode,
    String? paymentStatus,
    String? search,
    String? sortBy,
    String? sortOrder,
  }) {
    return _apiService.fetchCustomerCollectedPayments(
      customerId,
      page: page,
      pageSize: pageSize,
      paymentMode: paymentMode,
      paymentStatus: paymentStatus,
      search: search,
      sortBy: sortBy,
      sortOrder: sortOrder,
    );
  }

  Future<List<CustomerVisitRecord>> fetchCustomerVisits(String customerId) {
    return _apiService.fetchCustomerVisits(customerId);
  }

  Future<CustomerModel> createCustomer({
    required CustomerCreateRequest request,
  }) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      final customer = await _apiService.createCustomer(request: request);
      notifyListeners();
      return customer;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<UploadedFileReference> uploadGenericFile({
    required Uint8List fileBytes,
    required String fileName,
  }) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      final file = await _apiService.uploadGenericFile(
        fileBytes: fileBytes,
        fileName: fileName,
      );
      notifyListeners();
      return file;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<CustomerModel> updateCustomer({
    required String customerId,
    required CustomerUpdateRequest request,
  }) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      final customer = await _apiService.updateCustomer(
        customerId: customerId,
        request: request,
      );
      notifyListeners();
      return customer;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<CustomerDocument> uploadCustomerDocument({
    required String customerId,
    required String documentType,
    required Uint8List fileBytes,
    required String fileName,
  }) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      final document = await _apiService.uploadCustomerDocument(
        customerId: customerId,
        documentType: documentType,
        fileBytes: fileBytes,
        fileName: fileName,
      );
      notifyListeners();
      return document;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<List<CustomerDocument>> fetchCustomerDocuments(
    String customerId, {
    String? documentType,
  }) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      final documents = await _apiService.fetchCustomerDocuments(
        customerId,
        documentType: documentType,
      );
      notifyListeners();
      return documents;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<void> deleteCustomer(String customerId) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      await _apiService.deleteCustomer(customerId);
      notifyListeners();
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<AppUser> fetchUserById(String userId) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      final user = await _apiService.fetchUserById(userId);
      notifyListeners();
      return user;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<AppUser> updateUser({
    required String userId,
    required UpdateUserRequest request,
  }) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      final user = await _apiService.updateUser(
        userId: userId,
        request: request,
      );
      notifyListeners();
      return user;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<AppUser> updateUserStatus({
    required String userId,
    required UpdateUserStatusRequest request,
  }) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      final user = await _apiService.updateUserStatus(
        userId: userId,
        request: request,
      );
      notifyListeners();
      return user;
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<void> resetUserPassword({
    required String userId,
    required ResetUserPasswordRequest request,
  }) async {
    _setLoading(true);
    _errorMessage = null;

    try {
      await _apiService.resetUserPassword(userId: userId, request: request);
      notifyListeners();
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    } finally {
      _setLoading(false);
    }
  }

  Future<void> logout() async {
    _setLoading(true);
    _errorMessage = null;

    try {
      try {
        await PushNotificationService.instance
            .unregisterForSignedOutUser()
            .timeout(const Duration(seconds: 6));
      } catch (_) {
        // Failure to unregister push must not trap the user in a session.
      }
      try {
        await _apiService.logout();
      } catch (_) {
        // Remote revocation may be unavailable while offline.
      }
    } finally {
      _session = null;
      _currentUser = null;
      _confirmedShift = null;
      _authMe = null;
      _roles = null;
      try {
        await ApiService.clearLocalAuthState();
      } finally {
        _setLoading(false);
      }
    }
  }

  void _setLoading(bool value) {
    final wasLoading = isLoading;
    if (value) {
      _activeRequestCount++;
    } else if (_activeRequestCount > 0) {
      _activeRequestCount--;
    }
    if (wasLoading != isLoading) notifyListeners();
  }

  @override
  void dispose() {
    _apiService.close();
    super.dispose();
  }
}

class ApiProviderScope extends InheritedNotifier<ApiProvider> {
  const ApiProviderScope({
    super.key,
    required ApiProvider notifier,
    required super.child,
  }) : super(notifier: notifier);

  static ApiProvider read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ApiProviderScope>()!.notifier!;

  static ApiProvider of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<ApiProviderScope>();
    assert(scope != null, 'ApiProviderScope not found in widget tree.');
    return scope!.notifier!;
  }

  static ApiProvider? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<ApiProviderScope>()
        ?.notifier;
  }
}
