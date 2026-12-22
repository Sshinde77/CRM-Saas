import 'package:flutter/material.dart';

import '../providers/api_provider.dart';
import '../core/roles/mobile_access.dart';
import '../screens/admin/reports/reports_screen.dart';
import '../screens/admin/notifications/notifications_screen.dart';
import '../screens/admin/audit_logs/audit_logs_screen.dart';
import '../screens/admin/vehicles/vehicle_stock_screen.dart';
import '../screens/delivery/attendance/delivery_attendance_screen.dart';
import '../screens/delivery/collections/delivery_collection_list_screen.dart';
import '../screens/delivery/customers/delivery_customers_screen.dart';
import '../screens/delivery/dashboard/delivery_dashboard_screen.dart';
import '../screens/delivery/deliveries/assigned_deliveries_screen.dart';
import '../screens/delivery/deliveries/delivery_detail_screen.dart';
import '../screens/delivery/end_of_day/end_of_day_return_screen.dart';
import '../screens/delivery/expenses/delivery_expenses_screen.dart';
import '../screens/delivery/leaves/delivery_leaves_screen.dart';
import '../screens/delivery/vehicle_stock/delivery_vehicle_loading_screen.dart';
import '../screens/delivery/vehicle_stock/delivery_vehicle_stock_screen.dart';
import '../screens/shared/role_home_screen.dart';
import '../screens/shared/profile_screen.dart';

class AppRoutes {
  const AppRoutes._();

  static const String login = '/';
  static const String home = '/home';
  static const String reports = '/reports';
  static const String notifications = '/notifications';
  static const String auditLogs = '/audit-logs';
  static const String adminVehicleStock = '/admin/vehicle-stock';
  static const String deliveryDashboard = '/delivery/dashboard';
  static const String deliveryDeliveries = '/delivery/deliveries';
  static const String deliveryCollections = '/delivery/collections';
  static const String deliveryCustomers = '/delivery/customers';
  static const String deliveryVehicleStock = '/delivery/vehicle-stock';
  static const String deliveryAttendance = '/delivery/attendance';
  static const String deliveryLeaves = '/delivery/leaves';
  static const String deliveryExpenses = '/delivery/expenses';
  static const String deliveryEndOfDay = '/delivery/end-of-day';
  static const String deliveryVehicleLoading = '/delivery/vehicle-loading';
  static const String deliveryProfile = '/delivery/profile';

  static String deliveryDetail(String deliveryId) =>
      '$deliveryDeliveries/$deliveryId';
}

class AppRouter {
  const AppRouter._();

  static Map<String, WidgetBuilder> get routes {
    return {
      AppRoutes.home: (_) => const RoleHomeScreen(),
      AppRoutes.reports: (_) => const ReportsScreen(),
      AppRoutes.notifications: (_) => const NotificationsScreen(),
      AppRoutes.auditLogs: (_) => const AuditLogsScreen(),
      AppRoutes.adminVehicleStock: (context) =>
          verifiedOwner(ApiProviderScope.of(context).authMe)
            ? const VehicleStockScreen() : const RoleHomeScreen(),
      AppRoutes.deliveryDashboard: (_) => const DeliveryDashboardScreen(),
      AppRoutes.deliveryDeliveries: (_) => const AssignedDeliveriesScreen(),
      AppRoutes.deliveryCustomers: (_) => const DeliveryCustomersScreen(),
      AppRoutes.deliveryCollections: (_) =>
          const DeliveryCollectionListScreen(),
      AppRoutes.deliveryAttendance: (_) => const DeliveryAttendanceScreen(),
      AppRoutes.deliveryLeaves: (_) => const DeliveryLeavesScreen(),
      AppRoutes.deliveryVehicleStock: (_) => const DeliveryVehicleStockScreen(),
      AppRoutes.deliveryVehicleLoading: (_) =>
          const DeliveryVehicleLoadingScreen(),
      AppRoutes.deliveryEndOfDay: (_) => const EndOfDayReturnScreen(),
      AppRoutes.deliveryExpenses: (_) => const DeliveryExpensesScreen(),
      AppRoutes.deliveryProfile: (_) => const ProfileScreen(),
    };
  }

  static Route<dynamic>? onGenerateRoute(RouteSettings settings) {
    final routeName = settings.name ?? '';
    const detailPrefix = '${AppRoutes.deliveryDeliveries}/';
    if (routeName.startsWith(detailPrefix)) {
      final deliveryId = routeName.substring(detailPrefix.length).trim();
      if (deliveryId.isNotEmpty) {
        return MaterialPageRoute(
          settings: settings,
          builder: (_) => DeliveryDetailScreen(deliveryId: deliveryId),
        );
      }
    }
    return null;
  }
}
