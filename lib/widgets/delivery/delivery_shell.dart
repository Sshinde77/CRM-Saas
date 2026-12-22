import 'package:flutter/material.dart';

import '../../screens/delivery/attendance/delivery_attendance_screen.dart';
import '../../screens/delivery/collections/delivery_collection_list_screen.dart';
import '../../screens/delivery/dashboard/delivery_dashboard_screen.dart';
import '../../screens/delivery/deliveries/assigned_deliveries_screen.dart';
import 'delivery_bottom_navigation.dart';

/// Shell that hosts all delivery tab screens in an IndexedStack so the bottom
/// nav bar persists and switching tabs is instant (no page transition).
///
/// Tab nav-index → stack index mapping:
///   0 (Dashboard)   → 0
///   1 (Orders)      → 1
///   3 (Attendance)  → 2
///   4 (Collections) → 3
class DeliveryShell extends StatefulWidget {
  const DeliveryShell({super.key});

  @override
  State<DeliveryShell> createState() => _DeliveryShellState();
}

class _DeliveryShellState extends State<DeliveryShell> {
  // Current tab expressed as the nav index (0, 1, 3, or 4).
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
          DeliveryDashboardScreen(insideShell: true, active: _navIndex == 0),
          AssignedDeliveriesScreen(insideShell: true, active: _navIndex == 1),
          DeliveryAttendanceScreen(insideShell: true, active: _navIndex == 3),
          DeliveryCollectionListScreen(
            insideShell: true,
            active: _navIndex == 4,
          ),
        ],
      ),
      bottomNavigationBar: DeliveryBottomNavigation(
        currentIndex: _navIndex,
        onTabSelected: _onTabSelected,
      ),
    );
  }
}
