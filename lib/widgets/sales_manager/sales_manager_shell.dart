import 'package:flutter/material.dart';

import '../../screens/admin/leads/admin_leads_screen.dart';
import '../../screens/admin/orders/admin_orders_screen.dart';
import '../../screens/sales_manager/dashboard/sales_manager_dashboard_screen.dart';
import '../../screens/sales_manager/visits/sales_manager_visits_screen.dart';
import 'sales_manager_bottom_navigation.dart';

/// Shell that hosts all sales manager tab screens in an IndexedStack so the
/// bottom nav bar persists and switching tabs is instant (no page transition).
///
/// Tab nav-index → stack index mapping:
///   0 (Dashboard) → 0
///   1 (Leads)     → 1
///   3 (Orders)    → 2
///   4 (Visits)    → 3
class SalesManagerShell extends StatefulWidget {
  const SalesManagerShell({super.key});

  @override
  State<SalesManagerShell> createState() => _SalesManagerShellState();
}

class _SalesManagerShellState extends State<SalesManagerShell> {
  int _navIndex = 0;

  static const _navToStack = {0: 0, 1: 1, 3: 2, 4: 3};

  void _onTabSelected(int navIndex) {
    if (navIndex == _navIndex) return;
    setState(() => _navIndex = navIndex);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _navToStack[_navIndex] ?? 0,
        children: [
          SalesManagerDashboardScreen(insideShell: true),
          AdminLeadsScreen(useSalesManagerShell: true, insideShell: true),
          AdminOrdersScreen(useSalesManagerShell: true, insideShell: true),
          SalesManagerVisitsScreen(insideShell: true),
        ],
      ),
      bottomNavigationBar: SalesManagerBottomNavigation(
        currentIndex: _navIndex,
        onTabSelected: _onTabSelected,
      ),
    );
  }
}
