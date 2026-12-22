import 'package:flutter/material.dart';

import '../../../models/field_work.dart';

import '../../../constants/app_colors.dart';
import '../../../providers/api_provider.dart';
import '../../delivery/customers/delivery_customers_screen.dart';
import '../../admin/leads/admin_leads_screen.dart';
import '../../admin/orders/admin_orders_screen.dart';
import '../../admin/orders/create_order_screen.dart';
import '../../admin/quotations/admin_quotations_screen.dart';
import '../../../widgets/sales_manager/sales_manager_sidebar.dart';
import '../../../widgets/sales_manager/sales_manager_top_bar.dart';

import '../../delivery/attendance/delivery_attendance_screen.dart';
import '../dashboard/sales_manager_dashboard_screen.dart';
import '../follow_ups/sales_manager_follow_ups_screen.dart';
import '../stock/sales_manager_stock_screen.dart';
import '../visits/sales_manager_visits_screen.dart';

class SalesManagerPerformanceScreen extends StatefulWidget {
  const SalesManagerPerformanceScreen({super.key});

  @override
  State<SalesManagerPerformanceScreen> createState() =>
      _SalesManagerPerformanceScreenState();
}

class _SalesManagerPerformanceScreenState
    extends State<SalesManagerPerformanceScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  late Future<FieldRow> _summary;
  String _period = 'month';
  @override
  void initState() {
    super.initState();
    _summary = _fetch();
  }

  Future<FieldRow> _fetch() async {
    final data = await ApiProviderScope.read(context)
        .fetchSalesDashboard(period: _period);
    final summary = data['summary'];
    if (summary is! FieldRow) throw const FormatException();
    return summary;
  }

  void _change(String period) {
    setState(() {
      _period = period;
      _summary = _fetch();
    });
  }

  void _showSnack(String action) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$action is not wired yet'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _handleSidebarSelection(String action) {
    Navigator.of(context).maybePop();
    if (action == 'My Performance' ||
        action == 'Targets & Performance' ||
        action == 'Targets and Performance') {
      return;
    }
    if (action == 'Dashboard') {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const SalesManagerDashboardScreen()),
      );
      return;
    }
    if (action == 'Customers') {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const DeliveryCustomersScreen()),
      );
      return;
    }
    if (action == 'Leads') {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => const AdminLeadsScreen(useSalesManagerShell: true),
        ),
      );
      return;
    }
    if (action == 'Create Order') {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => const CreateOrderScreen(useSalesManagerShell: true),
        ),
      );
      return;
    }
    if (action == 'Quotations' || action == 'Quotation') {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) =>
              const AdminQuotationsScreen(useSalesManagerShell: true),
        ),
      );
      return;
    }
    if (action == 'Sales Orders') {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => const AdminOrdersScreen(useSalesManagerShell: true),
        ),
      );
      return;
    }
    if (action == 'Stock') {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const SalesManagerStockScreen()),
      );
      return;
    }
    if (action == 'Follow-Ups' || action == 'Follow-ups') {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const SalesManagerFollowUpsScreen()),
      );
      return;
    }
    if (action == 'Visits') {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const SalesManagerVisitsScreen()),
      );
      return;
    }
    if (action == 'Attendance') {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const DeliveryAttendanceScreen()),
      );
      return;
    }
    _showSnack(action);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: AppColors.deliveryBackground,
      drawer: SalesManagerSidebarDrawer(
        onSelect: _handleSidebarSelection,
        currentPage: 'My Performance',
      ),
      body: SafeArea(
        child: Column(
          children: [
            const SalesManagerTopBar(title: 'My Performance'),
            Wrap(
              spacing: 10,
              children: [
                for (final period in ['today', 'week', 'month'])
                  ChoiceChip(
                    label: Text(period[0].toUpperCase() + period.substring(1)),
                    selected: _period == period,
                    onSelected: (_) => _change(period),
                  ),
              ],
            ),
            Expanded(
              child: FutureBuilder<FieldRow>(
                future: _summary,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done)
                    return const Center(child: CircularProgressIndicator());
                  final row = snapshot.data;
                  if (snapshot.hasError || row == null)
                    return Center(
                      child: TextButton(
                        onPressed: () => _change(_period),
                        child: const Text('Sales figures unavailable. Retry'),
                      ),
                    );
                  return ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      for (final metric in const {
                        'sales_amount': 'Sales amount',
                        'orders': 'Orders',
                        'assigned_customers': 'Assigned customers',
                      }.entries)
                        Card(
                          child: ListTile(
                            title: Text(metric.value),
                            subtitle: Text(
                              metricValue(row, metric.key),
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                          ),
                        ),
                      const Text(
                        'Figures come from your sales dashboard. Targets are unavailable.',
                      ),
                      TextButton.icon(
                        onPressed: () => _change(_period),
                        icon: const Icon(Icons.refresh),
                        label: const Text('Refresh'),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
