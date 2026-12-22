import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'package:crm_saas/core/theme/app_text_styles.dart';

import '../../../constants/app_colors.dart';
import '../../../models/customer_model.dart';
import '../../../providers/api_provider.dart';
import '../../../services/api_service.dart';
import '../../../widgets/sales_manager/sales_manager_sidebar.dart';
import '../../../widgets/sales_manager/sales_manager_bottom_navigation.dart';
import '../../../widgets/sales_manager/sales_manager_top_bar.dart';
import '../../../widgets/app_skeleton.dart';
import '../../../routes/app_router.dart';
import '../../delivery/customers/delivery_customers_screen.dart';
import '../../admin/leads/admin_leads_screen.dart';
import '../../admin/orders/admin_orders_screen.dart';
import '../../admin/orders/create_order_screen.dart';
import '../../admin/quotations/admin_quotations_screen.dart';
import '../../admin/quotations/create_quotation_screen.dart';
import '../../delivery/attendance/delivery_attendance_screen.dart';
import '../follow_ups/sales_manager_follow_ups_screen.dart';
import '../performance/sales_manager_performance_screen.dart';
import '../stock/sales_manager_stock_screen.dart';
import '../visits/sales_manager_visits_screen.dart';

class SalesManagerDashboardScreen extends StatefulWidget {
  final bool insideShell;
  const SalesManagerDashboardScreen({super.key, this.insideShell = false});

  @override
  State<SalesManagerDashboardScreen> createState() =>
      _SalesManagerDashboardScreenState();
}

class _SalesManagerDashboardScreenState
    extends State<SalesManagerDashboardScreen> {
  static const Duration _dashboardCacheTtl = Duration(minutes: 5);
  static Future<_DashboardData>? _cachedDashboardFuture;
  static DateTime? _cachedDashboardAt;
  static String? _cachedSessionKey;
  static String? _cachedPeriod;

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  Future<_DashboardData>? _future;
  bool _didStartLoad = false;
  String _selectedPeriod = 'today';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didStartLoad) {
      _didStartLoad = true;
      _future = _getDashboardFuture();
    }
  }

  String get _sessionCacheKey => ApiService.accessToken ?? 'anonymous';

  Future<_DashboardData> _getDashboardFuture({bool force = false}) {
    final now = DateTime.now();
    final cacheIsValid =
        !force &&
        _cachedDashboardFuture != null &&
        _cachedDashboardAt != null &&
        _cachedSessionKey == _sessionCacheKey &&
        _cachedPeriod == _selectedPeriod &&
        now.difference(_cachedDashboardAt!) < _dashboardCacheTtl;

    if (cacheIsValid) return _cachedDashboardFuture!;

    final request = _loadDashboard();
    _cachedDashboardFuture = request;
    _cachedDashboardAt = now;
    _cachedSessionKey = _sessionCacheKey;
    _cachedPeriod = _selectedPeriod;
    return request;
  }

  Future<_DashboardData> _loadDashboard() async {
    final provider = ApiProviderScope.read(context);
    bool verified = true;
    final results = await Future.wait([
      provider.fetchSalesDashboard(period: _selectedPeriod),
      provider.fetchMyAttendance().catchError((_) {
        verified = false;
        return <Map<String, dynamic>>[];
      }),
    ]);

    final json = results[0] as Map<String, dynamic>;
    final attendanceList = results[1] as List<Map<String, dynamic>>;

    final recentOrders = (json['recent_orders'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(_DashboardOrder.fromJson)
        .toList();

    final user = provider.currentUser;

    final todayStr = _todayDateString();
    final todayRecord = attendanceList.where((record) {
      return (record['date']?.toString() ?? '') == todayStr;
    }).firstOrNull;

    _AttendanceRecord? attendance;
    if (todayRecord != null) {
      final checkInRaw =
          (todayRecord['office_check_in'] ?? todayRecord['check_in'])
              ?.toString();
      if (checkInRaw != null && DateTime.tryParse(checkInRaw) == null)
        verified = false;
      attendance = _AttendanceRecord(
        date: DateTime.parse(todayStr),
        checkIn: checkInRaw != null ? DateTime.tryParse(checkInRaw) : null,
      );
    }

    return _DashboardData(
      attendanceVerified: verified,
      counters: json['summary'] is Map<String, dynamic>
          ? json['summary'] as Map<String, dynamic>
          : const {},
      userName: user?.name.trim().isNotEmpty == true
          ? user!.name.trim()
          : 'User',
      profilePhoto: user?.profilePhoto,
      customers: const [],
      orders: recentOrders,
      quotations: const [],
      attendance: attendance,
      visits: const [],
      summary: _SalesDashboardSummary.fromJson(
        (json['summary'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
    );
  }

  String _todayDateString() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  bool _isCheckingIn = false;

  Future<void> _checkInNow() async {
    if (_isCheckingIn) return;
    setState(() => _isCheckingIn = true);
    try {
      await ApiProviderScope.of(context).checkInAttendance('office_check_in');
    } catch (e) {
      final msg = e.toString().toLowerCase();
      final alreadyCheckedIn =
          msg.contains('already') ||
          msg.contains('409') ||
          msg.contains('exists') ||
          msg.contains('duplicate');
      if (!alreadyCheckedIn) {
        if (mounted) {
          setState(() => _isCheckingIn = false);
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(
                content: Text('Failed to check in. Please try again.'),
              ),
            );
        }
        return;
      }
    }
    await _refresh();
    if (!mounted) return;
    setState(() => _isCheckingIn = false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Checked in successfully.')));
  }

  Future<void> _refresh() async {
    final request = _getDashboardFuture(force: true);
    setState(() {
      _future = request;
    });
    await request;
  }

  void _showSnack(String action) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$action is not wired yet'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  void _handleSidebarSelection(String action) {
    Navigator.of(context).pop();
    switch (action) {
      case 'Customers':
        _openCustomers();
        return;
      case 'Leads':
        _openLeads();
        return;
      case 'Create Order':
        _openCreateOrder();
        return;
      case 'Quotations':
      case 'Quotation':
        _openQuotations();
        return;
      case 'Sales Orders':
        _openSalesOrders();
        return;
      case 'Stock':
        _openStock();
        return;
      case 'Follow-Ups':
      case 'Follow-ups':
        _openFollowUps();
        return;
      case 'My Performance':
        _openPerformance();
        return;
      case 'Attendance':
        _openAttendance();
        return;
      case 'Visits':
        _openVisits();
        return;
      default:
        _showSnack(action);
    }
  }

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context)
        .clamp(minScaleFactor: 0.9, maxScaleFactor: 1.2);
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: textScaler),
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: AppColors.deliveryBackground,
        drawer: SalesManagerSidebarDrawer(
          onSelect: _handleSidebarSelection,
          currentPage: 'Dashboard',
        ),
        bottomNavigationBar: widget.insideShell
            ? null
            : const SalesManagerBottomNavigation(currentIndex: 0),
        floatingActionButton: FutureBuilder<_DashboardData>(
          future: _future,
          builder: (context, snapshot) {
            final data = snapshot.data;
            if (data != null && !data.attendanceVerified) {
              return FloatingActionButton.extended(
                heroTag: null,
                onPressed: () async {
                  try {
                    await _refresh();
                  } catch (_) {
                    /* Dashboard displays failure */
                  }
                },
                label: const Text('Retry attendance'),
                icon: const Icon(Icons.refresh),
              );
            }
            if (data == null || data.isCheckedIn) {
              return const SizedBox.shrink();
            }
            return FloatingActionButton.extended(
              heroTag: 'sales-dashboard-check-in',
              onPressed: _isCheckingIn ? null : _checkInNow,
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.surface,
              elevation: 8,
              icon: _isCheckingIn
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: AppColors.surface,
                      ),
                    )
                  : const Icon(Icons.login_rounded, size: 20),
              label: Text(
                _isCheckingIn ? 'Checking in' : 'Check In',
                style: AppTextStyles.bodyStrong.copyWith(
                  color: AppColors.surface,
                ),
              ),
            );
          },
        ),
        floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              SalesManagerTopBar(
                title: 'Dashboard',
                titleFontWeight: FontWeight.w400,
                titleFontSize: 20,
                onNotificationTap: () =>
                    Navigator.of(context).pushNamed(AppRoutes.notifications),
              ),
              Expanded(
                child: FutureBuilder<_DashboardData>(
                  future: _future,
                  builder: (context, snapshot) {
                    final isLoading =
                        snapshot.connectionState == ConnectionState.waiting &&
                        !snapshot.hasData;
                    if (isLoading) return const _LoadingState();
                    if (snapshot.hasError) {
                      return _ErrorState(
                        message: _cleanError(snapshot.error),
                        onRetry: _refresh,
                      );
                    }

                    final data = snapshot.data ?? _DashboardData.empty();
                    return RefreshIndicator(
                      color: AppColors.primary,
                      onRefresh: _refresh,
                      child: SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        child: Column(
                          children: [
                            _SalesDashboardHero(
                              data: data,
                              onCustomersTap: _openCustomers,
                              onVisitsTap: _openVisits,
                              onFollowUpsTap: _openFollowUps,
                              onOrdersTap: _openSalesOrders,
                            ),
                            Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 980,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    10,
                                    12,
                                    18,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      _SalesPeriodSelector(
                                        selected: _selectedPeriod,
                                        onChanged: (period) {
                                          setState(() {
                                            _selectedPeriod = period;
                                            _future = _getDashboardFuture(
                                              force: true,
                                            );
                                          });
                                        },
                                      ),
                                      const SizedBox(height: 10),
                                      _SalesTargetCard(data: data),
                                      const SizedBox(height: 10),
                                      _PrioritiesCard(
                                        data: data,
                                        onFollowUps: _openFollowUps,
                                        onVisits: _openVisits,
                                        onQuotations: _openQuotations,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openCustomers() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const DeliveryCustomersScreen()));
  }

  void _openLeads() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const AdminLeadsScreen(useSalesManagerShell: true),
      ),
    );
  }

  Future<void> _openCreateOrder() async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const CreateOrderScreen(useSalesManagerShell: true),
      ),
    );
    if (created == true && mounted) {
      await _refresh();
    }
  }

  void _openSalesOrders() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const AdminOrdersScreen(useSalesManagerShell: true),
      ),
    );
  }

  // ignore: unused_element
  void _openCreateQuotation() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const NewQuotationScreen(useSalesManagerShell: true),
      ),
    );
  }

  void _openQuotations() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const AdminQuotationsScreen(useSalesManagerShell: true),
      ),
    );
  }

  void _openStock() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const SalesManagerStockScreen()));
  }

  void _openVisits() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const SalesManagerVisitsScreen()));
  }

  void _openFollowUps() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SalesManagerFollowUpsScreen()),
    );
  }

  void _openPerformance() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SalesManagerPerformanceScreen()),
    );
  }

  void _openAttendance() {
    Navigator.of(context)
        .push(
          MaterialPageRoute(builder: (_) => const DeliveryAttendanceScreen()),
        )
        .then((_) {
          if (mounted)
            setState(() {
              _future = _getDashboardFuture(force: true);
            });
        });
  }
}

class _SalesDashboardHero extends StatelessWidget {
  final _DashboardData data;
  final VoidCallback onCustomersTap;
  final VoidCallback onVisitsTap;
  final VoidCallback onFollowUpsTap;
  final VoidCallback onOrdersTap;

  const _SalesDashboardHero({
    required this.data,
    required this.onCustomersTap,
    required this.onVisitsTap,
    required this.onFollowUpsTap,
    required this.onOrdersTap,
  });

  static const double _statsOverlap = 44;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SalesIdentityHeader(data: data, bottomPadding: 32 + _statsOverlap),
            const SizedBox(height: _StatsGrid.gridHeight - _statsOverlap),
          ],
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: _StatsGrid(
                  data: data,
                  onCustomersTap: onCustomersTap,
                  onVisitsTap: onVisitsTap,
                  onFollowUpsTap: onFollowUpsTap,
                  onOrdersTap: onOrdersTap,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SalesIdentityHeader extends StatelessWidget {
  final _DashboardData data;
  final double bottomPadding;

  const _SalesIdentityHeader({required this.data, required this.bottomPadding});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(16, 8, 16, bottomPadding),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [
            AppColors.deliveryDashboardHeaderStart,
            AppColors.deliveryDashboardHeaderMid,
            AppColors.deliveryDashboardHeaderEnd,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.deliveryHeroShadow.withValues(alpha: 0.18),
            blurRadius: 14,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 360;
              return Row(
                children: [
                  Container(
                    width: compact ? 68 : 76,
                    height: compact ? 68 : 76,
                    decoration: BoxDecoration(
                      color: AppColors.deliveryProfileAvatarBg,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.deliveryProfileAvatarBorder,
                        width: 1.5,
                      ),
                    ),
                    child: _ProfilePhoto(
                      url: data.profilePhoto,
                      fallbackIconSize: compact ? 39 : 44,
                    ),
                  ),
                  SizedBox(width: compact ? 10 : 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Hello, ${data.userName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.cardTitle.copyWith(
                            color: AppColors.surface,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Sales Person',
                          style: AppTextStyles.small.copyWith(
                            color: AppColors.surface.withValues(alpha: 0.78),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _SalesDatePill(compact: compact),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SalesDatePill extends StatelessWidget {
  final bool compact;

  const _SalesDatePill({required this.compact});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 5 : 6,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        boxShadow: [
          BoxShadow(
            color: AppColors.secondary.withValues(alpha: 0.10),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Today ${now.day} ${months[now.month - 1]} ${now.year}',
            style: AppTextStyles.smallStrong.copyWith(
              color: AppColors.deliveryDashboardHeaderEnd,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatsGrid extends StatelessWidget {
  final _DashboardData data;
  final VoidCallback onCustomersTap;
  final VoidCallback onVisitsTap;
  final VoidCallback onFollowUpsTap;
  final VoidCallback onOrdersTap;

  const _StatsGrid({
    required this.data,
    required this.onCustomersTap,
    required this.onVisitsTap,
    required this.onFollowUpsTap,
    required this.onOrdersTap,
  });

  static const double _tileHeight = 78;
  static const double _spacing = 8;
  static const double gridHeight = _tileHeight * 2 + _spacing;

  @override
  Widget build(BuildContext context) {
    final stats = [
      _StatCardData(
        'Assigned Customers',
        data.activeCustomers.toString(),
        Icons.groups_2_outlined,
        AppColors.primary,
        AppColors.deliveryKpiMintBg,
      ),
      _StatCardData(
        'Visits Today',
        data.countOf('visits_today')?.toString() ?? '—',
        Icons.calendar_month_outlined,
        const Color(0xFF2563EB),
        AppColors.deliveryKpiAquaBg,
      ),
      _StatCardData(
        'Pending Follow-ups',
        data.countOf('pending_follow_ups')?.toString() ?? '—',
        Icons.history_rounded,
        const Color(0xFFF97316),
        AppColors.deliveryKpiYellowBg,
      ),
      _StatCardData(
        'Orders',
        data.summary.orders.toString(),
        Icons.bar_chart_rounded,
        const Color(0xFF16A34A),
        AppColors.deliveryKpiGreenBg,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: stats.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisExtent: _tileHeight,
            crossAxisSpacing: 6,
            mainAxisSpacing: _spacing,
          ),
          itemBuilder: (context, index) {
            final taps = [
              onCustomersTap,
              onVisitsTap,
              onFollowUpsTap,
              onOrdersTap,
            ];
            return _StatCardTapTarget(
              label: 'Open ${stats[index].title}',
              onTap: taps[index],
              child: _StatCard(data: stats[index]),
            );
          },
        );
      },
    );
  }
}

class _StatCardTapTarget extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final Widget child;

  const _StatCardTapTarget({
    required this.label,
    required this.onTap,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Semantics(
              button: true,
              label: label,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ],
    );
  }
}

class _SalesTargetCard extends StatelessWidget {
  final _DashboardData data;

  const _SalesTargetCard({required this.data});

  @override
  Widget build(BuildContext context) {
    final statuses = [
      _SalesSummaryData(
        label: 'Total Orders',
        value: data.summary.orders.toString(),
        icon: Icons.receipt_long_outlined,
        color: const Color(0xFF2563EB),
        background: const Color(0xFFEAF2FF),
      ),
      _SalesSummaryData(
        label: 'Confirmed',
        value: data.confirmedOrders.toString(),
        icon: Icons.fact_check_outlined,
        color: const Color(0xFFD38B16),
        background: const Color(0xFFFFF9E8),
      ),
      _SalesSummaryData(
        label: 'Completed',
        value: data.completedOrders.toString(),
        icon: Icons.check_circle_outline_rounded,
        color: AppColors.primary,
        background: AppColors.deliveryKpiGreenBg,
      ),
      _SalesSummaryData(
        label: 'Cancelled',
        value: data.cancelledOrders.toString(),
        icon: Icons.cancel_outlined,
        color: AppColors.deliveryRed,
        background: AppColors.deliveryKpiRedBg,
      ),
    ];

    return _Panel(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Sales summary',
                  style: AppTextStyles.bodyStrong.copyWith(
                    color: AppColors.deliveryDashboardText,
                  ),
                ),
              ),
              Icon(
                Icons.track_changes_rounded,
                color: AppColors.deliveryDashboardText,
                size: 18,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5FB),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE4EAF3)),
            ),
            child: Row(
              children: [
                const _TintIcon(
                  icon: Icons.currency_rupee_rounded,
                  color: AppColors.primary,
                  size: 34,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _currency(data.monthlySales),
                        style: AppTextStyles.importantNumber.copyWith(
                          color: AppColors.deliveryDashboardText,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Sales for selected period',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.small,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: statuses.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisExtent: 62,
              crossAxisSpacing: 6,
              mainAxisSpacing: 6,
            ),
            itemBuilder: (context, index) =>
                _SalesSummaryTile(data: statuses[index]),
          ),
        ],
      ),
    );
  }
}

class _SalesSummaryTile extends StatelessWidget {
  final _SalesSummaryData data;

  const _SalesSummaryTile({required this.data});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
      decoration: BoxDecoration(
        color: data.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: data.color.withValues(alpha: 0.10)),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: AppColors.surface.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(data.icon, color: data.color, size: 17),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  data.value,
                  style: AppTextStyles.bodyStrong.copyWith(
                    color: AppColors.deliveryDashboardText,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  data.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.small,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SalesSummaryData {
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final Color background;

  const _SalesSummaryData({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
    required this.background,
  });
}

class _PrioritiesCard extends StatelessWidget {
  final _DashboardData data;
  final VoidCallback onFollowUps;
  final VoidCallback onVisits;
  final VoidCallback onQuotations;

  const _PrioritiesCard({
    required this.data,
    required this.onFollowUps,
    required this.onVisits,
    required this.onQuotations,
  });

  @override
  Widget build(BuildContext context) {
    final rows = [
      _PriorityRowData(
        'Pending Follow-ups',
        'Customers need attention',
        data.countOf('pending_follow_ups'),
        Icons.error_outline_rounded,
        AppColors.deliveryRed,
        onFollowUps,
      ),
      _PriorityRowData(
        'Visits Today',
        'Planned for today',
        data.countOf('visits_today'),
        Icons.calendar_month_outlined,
        const Color(0xFF2563EB),
        onVisits,
      ),
      _PriorityRowData(
        'Quotations Awaiting Response',
        'Awaiting customer reply',
        data.countOf('quotations_awaiting'),
        Icons.description_outlined,
        const Color(0xFFF97316),
        onQuotations,
      ),
      _PriorityRowData(
        'Deliveries Today',
        'Scheduled deliveries',
        data.countOf('deliveries_today'),
        Icons.local_shipping_outlined,
        AppColors.primary,
        null,
      ),
    ];

    return _Panel(
      child: Column(
        children: [
          _SectionTitle(title: "Today's Priorities"),
          const SizedBox(height: 6),
          for (final row in rows) _PriorityRow(row: row),
        ],
      ),
    );
  }
}

// ignore: unused_element
class _OrderStatusCard extends StatelessWidget {
  final _DashboardData data;
  final VoidCallback onViewAll;

  const _OrderStatusCard({required this.data, required this.onViewAll});

  @override
  Widget build(BuildContext context) {
    final statuses = [
      _StatusTileData(
        'Draft',
        data.draftOrders,
        Icons.description_outlined,
        const Color(0xFF7C3AED),
      ),
      _StatusTileData(
        'Confirmed',
        data.confirmedOrders,
        Icons.fact_check_outlined,
        const Color(0xFF2563EB),
      ),
      _StatusTileData(
        'Completed',
        data.completedOrders,
        Icons.check_circle_outline_rounded,
        AppColors.primary,
      ),
      _StatusTileData(
        'Cancelled',
        data.cancelledOrders,
        Icons.cancel_outlined,
        AppColors.deliveryRed,
      ),
    ];

    return _Panel(
      child: Column(
        children: [
          _SectionTitle(
            title: 'Order Status',
            action: 'View all orders',
            onAction: onViewAll,
          ),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 700 ? 4 : 2;
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: statuses.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                  childAspectRatio: 3.25,
                ),
                itemBuilder: (context, index) =>
                    _StatusTile(data: statuses[index]),
              );
            },
          ),
        ],
      ),
    );
  }
}

// ignore: unused_element
class _VisitsCard extends StatelessWidget {
  final List<_VisitRecord> visits;
  final VoidCallback onViewAll;

  const _VisitsCard({required this.visits, required this.onViewAll});

  @override
  Widget build(BuildContext context) {
    return _Panel(
      child: Column(
        children: [
          _SectionTitle(
            title: 'My Visits',
            action: 'View all visits',
            onAction: onViewAll,
          ),
          const SizedBox(height: 6),
          if (visits.isEmpty)
            const _EmptyInline('No visits scheduled.')
          else
            for (final visit in visits) _VisitRow(visit: visit),
          const SizedBox(height: 2),
          const _FooterNote('No more visits'),
        ],
      ),
    );
  }
}

// ignore: unused_element
class _RecentOrdersCard extends StatelessWidget {
  final List<_DashboardOrder> orders;
  final VoidCallback onViewAll;

  const _RecentOrdersCard({required this.orders, required this.onViewAll});

  @override
  Widget build(BuildContext context) {
    return _Panel(
      child: Column(
        children: [
          _SectionTitle(
            title: 'Recent Orders',
            action: 'View all orders',
            onAction: onViewAll,
          ),
          const SizedBox(height: 8),
          if (orders.isEmpty)
            const _EmptyInline('No orders yet.')
          else
            for (final order in orders) _OrderRow(order: order),
          const SizedBox(height: 2),
          const _FooterNote('No more orders'),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final _StatCardData data;

  const _StatCard({required this.data});

  @override
  Widget build(BuildContext context) {
    return _Panel(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: data.background,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(data.icon, color: data.color, size: 23),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  data.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.importantNumber.copyWith(
                    color: AppColors.deliveryDashboardText,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  data.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.small.copyWith(
                    color: AppColors.deliveryDashboardText,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PriorityRow extends StatelessWidget {
  final _PriorityRowData row;

  const _PriorityRow({required this.row});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: row.onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.borderLight)),
          ),
          child: Row(
            children: [
              _TintIcon(icon: row.icon, color: row.color, size: 34),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.bodyStrong,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      row.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.bodyStrong.copyWith(
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                row.count?.toString() ?? '—',
                style: AppTextStyles.importantNumber.copyWith(color: row.color),
              ),
              const SizedBox(width: 5),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.textMuted,
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusTile extends StatelessWidget {
  final _StatusTileData data;

  const _StatusTile({required this.data});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Row(
        children: [
          _TintIcon(icon: data.icon, color: data.color, size: 30),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(data.count.toString(), style: AppTextStyles.bodyStrong),
                const SizedBox(height: 2),
                Text(
                  data.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.fieldLabel.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VisitRow extends StatelessWidget {
  final _VisitRecord visit;

  const _VisitRow({required this.visit});

  @override
  Widget build(BuildContext context) {
    final color = _visitStatusColor(visit.status);
    return _ListRow(
      leading: _InitialsAvatar(name: visit.customer),
      title: visit.customer,
      subtitle: visit.purpose,
      middle: '${_formatShortDate(visit.dateTime)}\n${visit.time}',
      trailing: _Pill(label: visit.status, color: color),
    );
  }
}

class _OrderRow extends StatelessWidget {
  final _DashboardOrder order;

  const _OrderRow({required this.order});

  @override
  Widget build(BuildContext context) {
    final color = _orderStatusColor(order.status);
    return _ListRow(
      leading: _TintIcon(
        icon: Icons.description_outlined,
        color: AppColors.primary,
      ),
      title: order.number,
      subtitle: order.customer,
      middle: '${_currency(order.total)}\n${_formatShortDate(order.date)}',
      trailing: _Pill(label: _orderStatusLabel(order.status), color: color),
    );
  }
}

class _ListRow extends StatelessWidget {
  final Widget leading;
  final String title;
  final String subtitle;
  final String middle;
  final Widget trailing;

  const _ListRow({
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.middle,
    required this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.borderLight)),
      ),
      child: Row(
        children: [
          leading,
          const SizedBox(width: 9),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.bodyStrong,
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.bodyStrong.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: Text(
              middle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: AppTextStyles.bodyStrong.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(child: trailing),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String title;
  final String? action;
  final VoidCallback? onAction;

  const _SectionTitle({required this.title, this.action, this.onAction});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.sectionHeading,
          ),
        ),
        if (action != null && onAction != null)
          TextButton.icon(
            onPressed: onAction!,
            label: Text(action!),
            icon: const Icon(Icons.chevron_right_rounded, size: 16),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.primary,
              padding: EdgeInsets.zero,
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: AppTextStyles.bodyStrong,
            ),
          ),
      ],
    );
  }
}

class _TintIcon extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;

  const _TintIcon({required this.icon, required this.color, this.size = 36});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(size / 3.5),
      ),
      child: Icon(icon, color: color, size: size * 0.52),
    );
  }
}

class _InitialsAvatar extends StatelessWidget {
  final String name;

  const _InitialsAvatar({required this.name});

  @override
  Widget build(BuildContext context) {
    final initials = name
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part[0].toUpperCase())
        .join();
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: const Color(0xFFE8F1FF),
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xFFD6E6FF)),
      ),
      alignment: Alignment.center,
      child: Text(
        initials.isEmpty ? 'SM' : initials,
        style: AppTextStyles.bodyStrong.copyWith(
          color: const Color(0xFF2563EB),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final Color color;

  const _Pill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyles.smallStrong.copyWith(color: color),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const _Panel({required this.child, this.padding = const EdgeInsets.all(11)});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.72)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.045),
            blurRadius: 10,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _EmptyInline extends StatelessWidget {
  final String message;

  const _EmptyInline(this.message);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: AppTextStyles.body.copyWith(color: AppColors.textMuted),
      ),
    );
  }
}

class _FooterNote extends StatelessWidget {
  final String text;

  const _FooterNote(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: AppTextStyles.body.copyWith(color: AppColors.textMuted),
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState();

  @override
  Widget build(BuildContext context) {
    return const SingleChildScrollView(child: AppPageSkeleton(rows: 5));
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final Future<void> Function() onRetry;

  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: _Panel(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                color: AppColors.deliveryRed,
                size: 36,
              ),
              const SizedBox(height: 10),
              const Text(
                'Dashboard could not load',
                style: AppTextStyles.cardTitle,
              ),
              const SizedBox(height: 5),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textMuted),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfilePhoto extends StatelessWidget {
  final String? url;
  final double fallbackIconSize;

  const _ProfilePhoto({required this.url, required this.fallbackIconSize});

  @override
  Widget build(BuildContext context) {
    final photoUrl = url?.trim();
    if (photoUrl == null || photoUrl.isEmpty) {
      return _fallback();
    }

    return ClipOval(
      child: CachedNetworkImage(
        imageUrl: photoUrl,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        errorWidget: (context, url, error) => _fallback(),
      ),
    );
  }

  Widget _fallback() {
    return Icon(
      Icons.person_rounded,
      color: AppColors.deliveryDashboardHeaderEnd,
      size: fallbackIconSize,
    );
  }
}

class _SalesDashboardSummary {
  final double salesAmount;
  final int orders;
  final double todaySalesAmount;
  final int assignedCustomers;

  const _SalesDashboardSummary({
    required this.salesAmount,
    required this.orders,
    required this.todaySalesAmount,
    required this.assignedCustomers,
  });

  const _SalesDashboardSummary.zero()
    : salesAmount = 0,
      orders = 0,
      todaySalesAmount = 0,
      assignedCustomers = 0;

  factory _SalesDashboardSummary.fromJson(Map<String, dynamic> json) {
    return _SalesDashboardSummary(
      salesAmount: _readDouble(json, const ['sales_amount', 'salesAmount']),
      orders: _readInt(json, const ['orders']),
      todaySalesAmount: _readDouble(json, const [
        'today_sales_amount',
        'todaySalesAmount',
      ]),
      assignedCustomers: _readInt(json, const [
        'assigned_customers',
        'assignedCustomers',
      ]),
    );
  }
}

class _SalesPeriodSelector extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onChanged;

  const _SalesPeriodSelector({required this.selected, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: ['today', 'week', 'month'].map((period) {
        final label = period[0].toUpperCase() + period.substring(1);
        return ChoiceChip(
          label: Text(label),
          selected: period == selected,
          checkmarkColor: Colors.white,
          onSelected: (_) => onChanged(period),
        );
      }).toList(),
    );
  }
}

class _DashboardData {
  final String userName;
  final String? profilePhoto;
  final List<CustomerModel> customers;
  final List<_DashboardOrder> orders;
  final List<_DashboardQuotation> quotations;
  final _AttendanceRecord? attendance;
  final List<_VisitRecord> visits;
  final _SalesDashboardSummary summary;

  final Map<String, dynamic> counters;
  int? countOf(String key) => int.tryParse('${counters[key]}');
  final bool attendanceVerified;
  const _DashboardData({
    this.counters = const {},
    this.attendanceVerified = false,
    required this.userName,
    required this.profilePhoto,
    required this.customers,
    required this.orders,
    required this.quotations,
    required this.attendance,
    required this.visits,
    required this.summary,
  });

  factory _DashboardData.empty() {
    return const _DashboardData(
      userName: 'User',
      profilePhoto: null,
      customers: [],
      orders: [],
      quotations: [],
      attendance: null,
      visits: [],
      summary: _SalesDashboardSummary.zero(),
    );
  }

  List<_DashboardOrder> get ordersThisMonth {
    return orders;
  }

  List<_DashboardOrder> get recentOrders {
    final sorted = [...orders]..sort((a, b) => b.date.compareTo(a.date));
    return sorted.take(3).toList();
  }

  List<_VisitRecord> get recentVisits {
    final sorted = [...visits]
      ..sort((a, b) => a.dateTime.compareTo(b.dateTime));
    return sorted.take(3).toList();
  }

  double get monthlySales {
    return summary.salesAmount;
  }

  int get activeCustomers {
    return summary.assignedCustomers;
  }

  int get visitsToday {
    return visits
        .where((visit) => _isSameDay(visit.dateTime, DateTime.now()))
        .length;
  }

  int get pendingFollowUps {
    return visits
        .where((visit) => visit.status.toLowerCase() == 'follow-up required')
        .length;
  }

  int get quotationsAwaiting {
    return quotations.where((quotation) => quotation.status == 'sent').length;
  }

  int get deliveriesToday {
    return orders.where((order) {
      final deliveryDate = order.deliveryDate;
      return deliveryDate != null &&
          !_isCancelled(order.status) &&
          _isSameDay(deliveryDate, DateTime.now());
    }).length;
  }

  int get draftOrders {
    return orders.where((order) {
      final status = order.status;
      return status == 'draft' || status == 'placed';
    }).length;
  }

  int get confirmedOrders {
    return orders.where((order) => order.status == 'confirmed').length;
  }

  int get completedOrders {
    return orders.where((order) {
      final status = order.status;
      return status == 'completed' || status == 'delivered';
    }).length;
  }

  int get cancelledOrders {
    return orders.where((order) => _isCancelled(order.status)).length;
  }

  bool get isCheckedIn => attendance?.checkIn != null;
}

class _DashboardOrder {
  final String id;
  final String number;
  final String customer;
  final double total;
  final String status;
  final DateTime date;
  final DateTime? deliveryDate;

  const _DashboardOrder({
    required this.id,
    required this.number,
    required this.customer,
    required this.total,
    required this.status,
    required this.date,
    required this.deliveryDate,
  });

  factory _DashboardOrder.fromJson(Map<String, dynamic> json) {
    final order = _readMap(json, const ['order']);
    final source = order.isEmpty ? json : <String, dynamic>{...json, ...order};
    final customer = _readMap(source, const ['customer']);
    return _DashboardOrder(
      id: _readString(source, const ['id', '_id', 'order_id', 'orderId']),
      number: _readString(
        source,
        const ['order_number', 'orderNumber', 'number', 'invoice_number'],
        fallback: 'ORD-${_readString(source, const ['id', '_id']).takeLast(4)}',
      ),
      customer: _firstNonEmpty([
        _readString(source, const ['customer_name', 'customerName']),
        _readString(customer, const ['name', 'full_name', 'business_name']),
        'Customer',
      ]),
      total: _readDouble(source, const [
        'total',
        'grand_total',
        'grandTotal',
        'amount',
        'total_amount',
        'totalAmount',
      ]),
      status: _normalize(
        _readString(source, const ['status'], fallback: 'draft'),
      ),
      date: _readDate(
        _readString(source, const [
          'order_date',
          'orderDate',
          'date',
          'created_at',
          'createdAt',
        ]),
      ),
      deliveryDate: _readNullableDate(
        _readString(source, const [
          'delivery_date',
          'deliveryDate',
          'scheduled_delivery_date',
          'scheduledDeliveryDate',
        ]),
      ),
    );
  }
}

class _DashboardQuotation {
  final String status;

  const _DashboardQuotation({required this.status});
}

class _AttendanceRecord {
  final DateTime date;
  final DateTime? checkIn;

  const _AttendanceRecord({required this.date, required this.checkIn});
}

class _VisitRecord {
  final String customer;
  final String purpose;
  final String date;
  final String time;
  final String status;

  const _VisitRecord({
    required this.customer,
    required this.purpose,
    required this.date,
    required this.time,
    required this.status,
  });

  DateTime get dateTime => _readDate(date);
}

class _StatCardData {
  final String title;
  final String value;
  final IconData icon;
  final Color color;
  final Color background;

  const _StatCardData(
    this.title,
    this.value,
    this.icon,
    this.color,
    this.background,
  );
}

class _PriorityRowData {
  final String title;
  final String subtitle;
  final int? count;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;

  const _PriorityRowData(
    this.title,
    this.subtitle,
    this.count,
    this.icon,
    this.color,
    this.onTap,
  );
}

class _StatusTileData {
  final String label;
  final int count;
  final IconData icon;
  final Color color;

  const _StatusTileData(this.label, this.count, this.icon, this.color);
}

extension _StringTail on String {
  String takeLast(int count) {
    if (length <= count) return this;
    return substring(length - count);
  }
}

// ignore: unused_element
String _greeting() {
  final hour = DateTime.now().hour;
  if (hour < 12) return 'Good Morning';
  if (hour < 17) return 'Good Afternoon';
  return 'Good Evening';
}

bool _isSameDay(DateTime a, DateTime b) {
  return a.year == b.year && a.month == b.month && a.day == b.day;
}

bool _isCancelled(String status) {
  return status == 'cancelled' || status == 'canceled';
}

String _normalize(String value) {
  return value.trim().toLowerCase().replaceAll('-', '_').replaceAll(' ', '_');
}

String _orderStatusLabel(String status) {
  if (status == 'placed' || status == 'draft') return 'Draft';
  return status
      .replaceAll('_', ' ')
      .split(' ')
      .where((part) => part.isNotEmpty)
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join(' ');
}

Color _orderStatusColor(String status) {
  if (status == 'confirmed') return const Color(0xFF2563EB);
  if (status == 'completed' || status == 'delivered') return AppColors.primary;
  if (_isCancelled(status)) return AppColors.deliveryRed;
  return const Color(0xFF7C3AED);
}

Color _visitStatusColor(String status) {
  final normalized = status.toLowerCase();
  if (normalized == 'completed') return AppColors.primary;
  if (normalized == 'scheduled') return const Color(0xFF2563EB);
  if (normalized == 'follow-up required') return const Color(0xFFF97316);
  if (normalized == 'missed') return AppColors.deliveryRed;
  return AppColors.textMuted;
}

String _currency(double value) {
  final rounded = value.round();
  final text = rounded.toString();
  if (text.length <= 3) return 'Rs. $text';

  final lastThree = text.substring(text.length - 3);
  var leading = text.substring(0, text.length - 3);
  final groups = <String>[];
  while (leading.length > 2) {
    groups.insert(0, leading.substring(leading.length - 2));
    leading = leading.substring(0, leading.length - 2);
  }
  if (leading.isNotEmpty) groups.insert(0, leading);
  return 'Rs. ${groups.join(',')},$lastThree';
}

String _formatShortDate(DateTime value) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${value.day.toString().padLeft(2, '0')} ${months[value.month - 1]} ${value.year}';
}

// ignore: unused_element
String _formatTime(DateTime value) {
  final local = value.toLocal();
  final hour = local.hour == 0
      ? 12
      : local.hour > 12
      ? local.hour - 12
      : local.hour;
  final minute = local.minute.toString().padLeft(2, '0');
  final period = local.hour >= 12 ? 'PM' : 'AM';
  return '${hour.toString().padLeft(2, '0')}:$minute $period';
}

String _cleanError(Object? error) {
  final text = error?.toString().trim() ?? '';
  if (text.isEmpty) return 'Something went wrong.';
  return text.replaceFirst('ApiException: ', '');
}

Map<String, dynamic> _readMap(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
  }
  return const {};
}

String _readString(
  Map<String, dynamic> json,
  List<String> keys, {
  String fallback = '',
}) {
  for (final key in keys) {
    final value = json[key];
    if (value == null) continue;
    final text = value.toString().trim();
    if (text.isNotEmpty) return text;
  }
  return fallback;
}

String _firstNonEmpty(List<String> values) {
  for (final value in values) {
    final text = value.trim();
    if (text.isNotEmpty) return text;
  }
  return '';
}

double _readDouble(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is num) return value.toDouble();
    if (value is String) {
      final parsed = double.tryParse(
        value.replaceAll(',', '').replaceAll('Rs.', '').trim(),
      );
      if (parsed != null) return parsed;
    }
  }
  return 0;
}

int _readInt(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is num) return value.toInt();
    final parsed = int.tryParse(value?.toString() ?? '');
    if (parsed != null) return parsed;
  }
  return 0;
}

DateTime _readDate(String value) {
  return _readNullableDate(value) ?? DateTime.fromMillisecondsSinceEpoch(0);
}

DateTime? _readNullableDate(String value) {
  final text = value.trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text)?.toLocal();
}
