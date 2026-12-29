import '../../../services/api_service.dart';
import '../../../models/list_pagination.dart';
import '../../../widgets/live_screen.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../widgets/delivery/delivery_bottom_navigation.dart';

import '../../../constants/app_colors.dart';
import '../../../core/theme/app_sizes.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../models/delivery_schedule.dart';
import '../../../providers/api_provider.dart';
import '../../../models/delivery_attendance_record.dart';
import '../../../routes/app_router.dart';
import '../../../widgets/delivery/delivery_partner_sidebar.dart';
import '../../../widgets/delivery/delivery_top_bar.dart';
import '../../../widgets/app_skeleton.dart';
import 'delivery_company_orders_screen.dart';

class DeliveryDashboardScreen extends StatefulWidget {
  final bool active;
  final bool insideShell;
  const DeliveryDashboardScreen({
    super.key,
    this.active = true,
    this.insideShell = false,
  });

  @override
  State<DeliveryDashboardScreen> createState() =>
      _DeliveryDashboardScreenState();
}

class _DeliveryDashboardScreenState extends State<DeliveryDashboardScreen>
    with LiveScreen {
  @override
  bool get visible => widget.active && !_isCheckingIn;
  @override
  Future<void> reloadVisible() => _refresh();
  @override
  void didUpdateWidget(covariant DeliveryDashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || !widget.active) return;
        try {
          if (!_isCheckingIn) await _refresh();
        } catch (_) {
          /* The screen presents the request error. */
        }
      });
    }
  }

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late Future<_DashboardData> _dashboardFuture;
  bool _didStartLoad = false;
  bool _isCheckingIn = false;
  String _selectedPeriod = 'today';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didStartLoad) {
      _didStartLoad = true;
      _dashboardFuture = _savedThenFresh();
    }
  }

  /// Opens with the last saved figures and refreshes them right away.
  Future<_DashboardData> _savedThenFresh() async {
    final saved = await ApiService.peek(_loadDashboard);
    if (saved == null) return _loadDashboard();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh().then((_) {}, onError: (_) {});
    });
    return saved;
  }

  Future<_DashboardData> _getDashboardFuture({bool force = false}) =>
      _loadDashboard();

  Future<_DashboardData> _loadDashboard() async {
    final provider = ApiProviderScope.of(context);
    bool verified = true;
    Future<int?> orderCount() async {
      final page = ListPagination()..pageSize = 1;
      try {
        await provider.fetchDeliveryPartnerCompanyOrders(pagination: page);
        return page.total;
      } catch (_) {
        return null;
      } finally {
        page.dispose();
      }
    }

    final total = orderCount();
    final results = await Future.wait([
      provider.fetchDeliveryDashboard(period: _selectedPeriod),
      provider.fetchMyAttendance().catchError((_) {
        verified = false;
        return <Map<String, dynamic>>[];
      }),
    ]);

    final json = results[0] as Map<String, dynamic>;
    final attendanceList = results[1] as List<Map<String, dynamic>>;

    final deliveries = ((json['open_deliveries'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(_DeliveryItem.fromJson)
        .toList();
    final currentUser = provider.currentUser;
    final vehicle = (json['vehicle'] as Map?)?.cast<String, dynamic>();
    final summary = _DeliveryDashboardSummary.fromJson(
      (json['summary'] as Map?)?.cast<String, dynamic>() ?? const {},
    );

    final record = provider.currentShift(
      DeliveryAttendanceRecord.todayFrom(
        attendanceList.map(DeliveryAttendanceRecord.fromJson).toList(),
      ),
    );
    final todayAttendance = record == null
        ? null
        : _AttendanceRecord(
            date: record.date,
            checkIn: record.checkIn?.toLocal(),
            checkOut: record.checkOut?.toLocal(),
          );

    return _DashboardData(
      attendanceVerified: verified,
      companyCount: total,
      userName: currentUser?.name ?? 'Partner',
      profilePhoto: currentUser?.profilePhoto,
      summary: summary,
      deliveries: deliveries,
      openDeliveriesCount: _readInt(json, const ['open_deliveries_count']),
      vehicleStock: _VehicleStockSession.fromJson(vehicle),
      todayAttendance: todayAttendance,
    );
  }

  Future<void> _refresh() async {
    final nextFuture = _getDashboardFuture(force: true);
    setState(() {
      _dashboardFuture = nextFuture;
    });
    await nextFuture;
  }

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
                content: Text('Failed to log in. Please try again.'),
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
      ..showSnackBar(const SnackBar(content: Text('Logged in successfully.')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: AppColors.deliveryBackground,
      drawer: const DeliveryPartnerSidebar(
        currentRoute: AppRoutes.deliveryDashboard,
      ),
      bottomNavigationBar: widget.insideShell
          ? null
          : DeliveryBottomNavigation(
              currentIndex: 0,
              onCollectionCreated: _refresh,
            ),
      floatingActionButton: FutureBuilder<_DashboardData>(
        future: _dashboardFuture,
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

          return _FloatingCheckInButton(
            busy: _isCheckingIn,
            onPressed: _checkInNow,
          );
        },
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      body: SafeArea(
        bottom: false,
        child: FutureBuilder<_DashboardData>(
          future: _dashboardFuture,
          builder: (context, snapshot) {
            final isLoading =
                snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData;
            final data = snapshot.data;

            return RefreshIndicator(
              color: AppColors.deliveryGreen,
              onRefresh: _refresh,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  SliverToBoxAdapter(
                    child: DeliveryTopBar(
                      title: 'Dashboard',
                      subtitle: 'View delivery performance and assigned work',
                      leadingIcon: Icons.menu_rounded,
                      onLeadingTap: () =>
                          _scaffoldKey.currentState?.openDrawer(),
                      onNotificationTap: () => Navigator.of(
                        context,
                      ).pushNamed(AppRoutes.notifications),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Transform.translate(
                      offset: const Offset(0, -1),
                      child: _DashboardHeroSection(data: data),
                    ),
                  ),
                  if (data == null)
                    const SliverToBoxAdapter(
                      child: SizedBox(height: AppSpacing.md),
                    ),
                  SliverToBoxAdapter(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final horizontalPadding = constraints.maxWidth >= 600
                            ? AppSpacing.screen
                            : AppSpacing.screenSmall;

                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 820),
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                horizontalPadding,
                                0,
                                horizontalPadding,
                                AppSpacing.xl + 70,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (isLoading)
                                    const _LoadingPanel()
                                  else if (snapshot.hasError)
                                    _ErrorPanel(
                                      message: snapshot.error.toString(),
                                      onRetry: () {
                                        setState(() {
                                          _dashboardFuture =
                                              _getDashboardFuture(force: true);
                                        });
                                      },
                                    )
                                  else if (data != null)
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        _DeliveryPeriodSelector(
                                          selected: _selectedPeriod,
                                          onChanged: (period) {
                                            setState(() {
                                              _selectedPeriod = period;
                                              _dashboardFuture =
                                                  _getDashboardFuture(
                                                    force: true,
                                                  );
                                            });
                                          },
                                        ),
                                        const SizedBox(height: AppSpacing.md),
                                        _DashboardContent(
                                          data: data,
                                          onViewAllDeliveries: () =>
                                              Navigator.of(context).pushNamed(
                                                AppRoutes.deliveryDeliveries,
                                              ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _DashboardContent extends StatelessWidget {
  final _DashboardData data;
  final VoidCallback onViewAllDeliveries;

  const _DashboardContent({
    required this.data,
    required this.onViewAllDeliveries,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpacing.sm),
        _CollectionsCard(data: data),
        const SizedBox(height: AppSpacing.md),
        _DeliveriesPreviewCard(
          deliveries: data.deliveries.take(4).toList(),
          onViewAll: onViewAllDeliveries,
        ),
        const SizedBox(height: AppSpacing.xl),
      ],
    );
  }
}

class _DashboardHeroSection extends StatelessWidget {
  final _DashboardData? data;

  const _DashboardHeroSection({required this.data});

  static const double _statsOverlap = 44;

  @override
  Widget build(BuildContext context) {
    final dashboardData = data;
    if (dashboardData == null) {
      return _DashboardIdentityHeader(data: data);
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _DashboardIdentityHeader(
              data: dashboardData,
              bottomPadding: AppSpacing.xxl + _statsOverlap,
            ),
            SizedBox(height: _StatsGrid.gridHeight - _statsOverlap),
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
                child: _StatsGrid(data: dashboardData),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DashboardIdentityHeader extends StatelessWidget {
  final _DashboardData? data;
  final double bottomPadding;

  const _DashboardIdentityHeader({required this.data, this.bottomPadding = 18});

  @override
  Widget build(BuildContext context) {
    final name = data?.userName.trim();
    final displayName = name == null || name.isEmpty ? 'Partner' : name;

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
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _ProfileAvatar(
                    imageUrl: data?.profilePhoto,
                    size: compact ? 68 : 76,
                  ),
                  SizedBox(width: compact ? 10 : 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Hello, $displayName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.screenHeading.copyWith(
                            color: AppColors.surface,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'Delivery Person',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.small.copyWith(
                            color: AppColors.surface.withValues(alpha: 0.78),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  _DatePill(compact: compact),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ProfileAvatar extends StatelessWidget {
  final String? imageUrl;
  final double size;

  const _ProfileAvatar({required this.imageUrl, required this.size});

  @override
  Widget build(BuildContext context) {
    final photo = imageUrl?.trim();

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.deliveryProfileAvatarBg,
        shape: BoxShape.circle,
        border: Border.all(
          color: AppColors.deliveryProfileAvatarBorder,
          width: 1.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: photo == null || photo.isEmpty
          ? Icon(
              Icons.person_rounded,
              color: AppColors.deliveryDashboardHeaderEnd,
              size: size * 0.58,
            )
          : CachedNetworkImage(
              imageUrl: photo,
              fit: BoxFit.cover,
              errorWidget: (context, url, error) {
                return Icon(
                  Icons.person_rounded,
                  color: AppColors.deliveryDashboardHeaderEnd,
                  size: size * 0.58,
                );
              },
            ),
    );
  }
}

class _DatePill extends StatelessWidget {
  final bool compact;

  const _DatePill({this.compact = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 5 : 6,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppSizes.controlRadius),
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
            'Today ${_formatDateLong(DateTime.now())}',
            style: AppTextStyles.smallStrong.copyWith(
              color: AppColors.deliveryDashboardHeaderEnd,
            ),
          ),
        ],
      ),
    );
  }
}

class _FloatingCheckInButton extends StatelessWidget {
  final bool busy;
  final VoidCallback onPressed;

  const _FloatingCheckInButton({required this.busy, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return FloatingActionButton.extended(
      heroTag: 'delivery-dashboard-check-in',
      onPressed: busy ? null : onPressed,
      backgroundColor: AppColors.deliveryCheckInButton,
      foregroundColor: AppColors.surface,
      elevation: 8,
      icon: busy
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
        busy ? 'Logging in' : 'Login',
        style: AppTextStyles.bodyStrong.copyWith(color: AppColors.surface),
      ),
    );
  }
}

// ignore: unused_element
class _HeroSummaryCard extends StatelessWidget {
  final _DashboardData data;
  final VoidCallback onShareLocation;
  final VoidCallback onPendingDeliveries;
  final VoidCallback onEndDayReturn;

  const _HeroSummaryCard({
    required this.data,
    required this.onShareLocation,
    required this.onPendingDeliveries,
    required this.onEndDayReturn,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 168,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
        boxShadow: [
          BoxShadow(
            color: AppColors.deliveryHeroShadow.withValues(alpha: 0.20),
            blurRadius: 18,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      AppColors.deliveryHeroStart,
                      AppColors.deliveryHeroEnd,
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: Image.asset(
                'assets/delivery1.png',
                fit: BoxFit.cover,
                alignment: Alignment.centerRight,
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      AppColors.deliveryHeroStart.withValues(alpha: 0.96),
                      AppColors.deliveryHeroStart.withValues(alpha: 0.80),
                      AppColors.deliveryHeroEnd.withValues(alpha: 0.42),
                    ],
                    stops: const [0, 0.54, 1],
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: ColoredBox(
                color: AppColors.deliveryHeroEnd.withValues(alpha: 0.14),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.card),
              child: Column(
                children: [
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 7,
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: _HeroMetric(
                                      icon: Icons.verified_rounded,
                                      title: !data.attendanceVerified
                                          ? 'Attendance unavailable'
                                          : data.isCheckedIn
                                          ? (data.todayAttendance?.checkOut ==
                                                    null
                                                ? 'On Duty'
                                                : 'Logged out')
                                          : 'Not logged in',
                                      value: data.attendanceVerified
                                          ? data.checkInText
                                          : '—',
                                      color: AppColors.deliveryGreen,
                                    ),
                                  ),
                                  Container(
                                    width: 1,
                                    height: 44,
                                    color: AppColors.surface.withValues(
                                      alpha: 0.20,
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.sm),
                                  Expanded(
                                    child: _HeroMetric(
                                      title: "Today's Deliveries",
                                      value: data.deliveriesToday.toString(),
                                      color: AppColors.surface,
                                      isNumber: true,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: AppSpacing.md),
                              Row(
                                children: [
                                  Container(
                                    width: 28,
                                    height: 28,
                                    decoration: BoxDecoration(
                                      color: AppColors.surface.withValues(
                                        alpha: 0.14,
                                      ),
                                      borderRadius: BorderRadius.circular(
                                        AppSizes.controlRadius,
                                      ),
                                    ),
                                    child: const Icon(
                                      Icons.two_wheeler_rounded,
                                      size: 18,
                                      color: AppColors.deliveryHeroIcon,
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.sm),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Vehicle Number',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyles.fieldLabel
                                              .copyWith(
                                                color: AppColors.surface
                                                    .withValues(alpha: 0.78),
                                              ),
                                        ),
                                        const SizedBox(height: AppSpacing.xs),
                                        Text(
                                          data.vehicleNumberText,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyles.bodyStrong
                                              .copyWith(
                                                color: AppColors.surface,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const Spacer(flex: 3),
                      ],
                    ),
                  ),
                  Container(
                    height: AppSizes.buttonHeight,
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(
                        AppSizes.controlRadius,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.secondary.withValues(alpha: 0.08),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _HeroAction(
                            icon: Icons.my_location_rounded,
                            label: 'Share Location',
                            color: AppColors.deliveryBlue,
                            onTap: onShareLocation,
                          ),
                        ),
                        const _HeroActionDivider(),
                        Expanded(
                          child: _HeroAction(
                            icon: data.isCheckedIn
                                ? Icons.event_available_outlined
                                : Icons.login_rounded,
                            label: data.isCheckedIn ? 'Attendance' : 'Login',
                            color: AppColors.deliveryBlue,
                            onTap: onPendingDeliveries,
                          ),
                        ),
                        const _HeroActionDivider(),
                        Expanded(
                          child: _HeroAction(
                            icon: Icons.assignment_return_rounded,
                            label: 'End Day Return',
                            color: AppColors.deliveryRed,
                            onTap: onEndDayReturn,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroMetric extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String value;
  final Color color;
  final bool isNumber;

  const _HeroMetric({
    this.icon,
    required this.title,
    required this.value,
    required this.color,
    this.isNumber = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (icon != null) ...[
          Container(
            width: AppSizes.buttonHeightCompact,
            height: AppSizes.buttonHeightCompact,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(AppSizes.controlRadius),
            ),
            child: Icon(icon, color: color, size: AppSizes.iconMedium),
          ),
          const SizedBox(width: AppSpacing.sm),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.fieldLabel.copyWith(
                  color: AppColors.surface.withValues(alpha: 0.78),
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: isNumber
                    ? AppTextStyles.importantNumber.copyWith(
                        color: AppColors.surface,
                        fontSize: AppSizes.iconLarge,
                      )
                    : AppTextStyles.bodyStrong.copyWith(
                        color: AppColors.surface,
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _HeroAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _HeroAction({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppSizes.controlRadius),
      onTap: onTap,
      child: SizedBox(
        height: AppSizes.buttonHeight,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: AppSizes.iconSmall),
            ),
            const SizedBox(width: AppSpacing.sm),
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.left,
                style: AppTextStyles.bodyStrong.copyWith(
                  color: AppColors.deliveryInk,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroActionDivider extends StatelessWidget {
  const _HeroActionDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 24,
      color: AppColors.border.withValues(alpha: 0.9),
    );
  }
}

class _StatsGrid extends StatelessWidget {
  final _DashboardData data;

  const _StatsGrid({required this.data});

  static const double _tileHeight = 82;
  static const double _spacing = 8;
  static const double _crossSpacing = 6;
  static const double gridHeight = _tileHeight * 3 + _spacing * 2;

  @override
  Widget build(BuildContext context) {
    final stats = [
      _StatInfo(
        icon: Icons.receipt_long_outlined,
        value: data.companyCount,
        label: 'Total Orders (Company)',
        color: AppColors.deliveryKpiMintIcon,
        background: AppColors.deliveryKpiMintBg,
      ),
      _StatInfo(
        icon: Icons.fact_check_outlined,
        value: data.assignedOrders,
        label: 'My Assigned Deliveries',
        color: AppColors.deliveryKpiYellowIcon,
        background: AppColors.deliveryKpiYellowBg,
      ),
      _StatInfo(
        icon: Icons.check_box_outlined,
        value: data.acceptedOrders,
        label: 'Accepted Orders',
        color: AppColors.deliveryKpiGreenIcon,
        background: AppColors.deliveryKpiGreenBg,
      ),
      _StatInfo(
        icon: Icons.local_shipping_outlined,
        value: data.deliveredOrders,
        label: 'Delivered Orders',
        color: AppColors.deliveryKpiAquaIcon,
        background: AppColors.deliveryKpiAquaBg,
      ),
      _StatInfo(
        icon: Icons.pending_actions_outlined,
        value: data.pendingOrders,
        label: 'Pending Orders',
        color: AppColors.deliveryKpiRedIcon,
        background: AppColors.deliveryKpiRedBg,
      ),
      _StatInfo(
        icon: Icons.disabled_by_default_outlined,
        value: data.canceledOrders,
        label: 'Canceled Orders',
        color: AppColors.deliveryKpiRedIcon,
        background: AppColors.deliveryKpiRedBg,
      ),
    ];

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: stats.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisExtent: _tileHeight,
        crossAxisSpacing: _crossSpacing,
        mainAxisSpacing: _spacing,
      ),
      itemBuilder: (context, index) {
        final card = _StatCard(info: stats[index]);
        if (index == 0) {
          return _StatCardTapTarget(
            label: 'View total company orders',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => const DeliveryCompanyOrdersScreen(),
              ),
            ),
            child: card,
          );
        }
        if (index == 1) {
          return _StatCardTapTarget(
            label: 'View my assigned deliveries',
            onTap: () =>
                Navigator.of(context).pushNamed(AppRoutes.deliveryDeliveries),
            child: card,
          );
        }
        return card;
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
            borderRadius: BorderRadius.circular(AppSizes.cardRadius),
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

class _StatCard extends StatelessWidget {
  final _StatInfo info;

  const _StatCard({required this.info});

  @override
  Widget build(BuildContext context) {
    final label = Text(
      info.label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyles.small.copyWith(
        color: AppColors.deliveryDashboardText,
      ),
    );
    Widget number(String amount) => Text(
      amount,
      style: AppTextStyles.importantNumber.copyWith(
        fontSize: 18,
        color: AppColors.deliveryDashboardText,
      ),
    );

    final metric = info.value;
    final value = metric is Future<int?>
        ? FutureBuilder<int?>(
            future: metric,
            builder: (_, snap) => number(
              snap.data?.toString() ??
                  (snap.connectionState == ConnectionState.waiting ? '…' : '—'),
            ),
          )
        : number(metric?.toString() ?? '—');
    return _SurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: info.background,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(info.icon, color: info.color, size: 23),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [value, const SizedBox(height: 3), label],
            ),
          ),
        ],
      ),
    );
  }
}

class _CollectionsCard extends StatelessWidget {
  final _DashboardData data;

  const _CollectionsCard({required this.data});

  @override
  Widget build(BuildContext context) {
    final rows = [
      _CollectionInfo(
        icon: Icons.payments_outlined,
        label: 'Collected',
        value: data.formattedTotalCollected,
        color: AppColors.deliveryGreen,
        background: AppColors.deliveryGreenSoft,
      ),
      _CollectionInfo(
        icon: Icons.account_balance_wallet_outlined,
        label: 'Cash in Hand',
        value: data.formattedCashInHand,
        color: AppColors.deliveryOrange,
        background: AppColors.deliveryOrangeSoft,
      ),
      _CollectionInfo(
        icon: Icons.account_balance_outlined,
        label: 'Bank Transfer',
        value: data.formattedBankTransfer,
        color: AppColors.deliveryBlue,
        background: AppColors.deliveryBlueSoft,
      ),
      _CollectionInfo(
        icon: Icons.pending_actions_outlined,
        label: 'Pending Amount',
        value: data.formattedPendingAmount,
        color: AppColors.deliveryRed,
        background: AppColors.deliveryRedSoft,
      ),
    ];

    return _SurfaceCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionHeader(
            title: 'Collection',
            trailingIcon: Icons.receipt_long_outlined,
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.deliveryVioletSoft,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppColors.deliveryViolet.withValues(alpha: 0.14),
              ),
            ),
            child: Row(
              children: [
                _MiniIcon(
                  icon: Icons.currency_rupee_rounded,
                  color: AppColors.deliveryViolet,
                  background: AppColors.surface,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data.formattedTotalToCollect,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.importantNumber.copyWith(
                          fontSize: 18,
                          color: AppColors.deliveryInk,
                        ),
                      ),
                      const SizedBox(height: 3),
                      const Text(
                        'Total Amount to Collect',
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
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: rows.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              childAspectRatio: 2.7,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
            ),
            itemBuilder: (context, index) {
              return _CollectionMetricTile(info: rows[index]);
            },
          ),
        ],
      ),
    );
  }
}

class _CollectionMetricTile extends StatelessWidget {
  final _CollectionInfo info;

  const _CollectionMetricTile({required this.info});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: info.background,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: info.color.withValues(alpha: 0.12)),
      ),
      child: Row(
        children: [
          _MiniIcon(
            icon: info.icon,
            color: info.color,
            background: AppColors.surface,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  info.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.importantNumber.copyWith(
                    color: AppColors.deliveryInk,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  info.label,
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

// ignore: unused_element
class _PrioritiesCard extends StatelessWidget {
  final _DashboardData data;

  const _PrioritiesCard({required this.data});

  @override
  Widget build(BuildContext context) {
    final priorities = [
      _PriorityInfo(
        icon: Icons.priority_high_rounded,
        label: 'Needs your response',
        count: data.needsResponse,
        color: AppColors.deliveryRed,
        background: AppColors.deliveryRedSoft,
      ),
      _PriorityInfo(
        icon: Icons.outbox_rounded,
        label: 'Pending deliveries',
        count: data.pendingToday,
        color: AppColors.deliveryOrange,
        background: AppColors.deliveryOrangeBadge,
      ),
      _PriorityInfo(
        icon: Icons.warning_amber_rounded,
        label: 'Failed reattempts',
        count: data.failed,
        color: AppColors.deliveryYellow,
        background: AppColors.deliveryYellowSoft,
      ),
      _PriorityInfo(
        icon: Icons.currency_rupee_rounded,
        label: 'Payment pending',
        count: data.paymentPending,
        color: AppColors.deliveryViolet,
        background: AppColors.deliveryVioletBadge,
      ),
      _PriorityInfo(
        icon: Icons.inventory_2_outlined,
        label: 'Partial deliveries pending',
        count: data.partial,
        color: AppColors.deliveryBlue,
        background: AppColors.deliveryBlueBadge,
      ),
    ];

    return _SurfaceCard(
      padding: const EdgeInsets.fromLTRB(12, 12, 10, 8),
      child: Column(
        children: [
          const _SectionHeader(title: "Today's Priorities"),
          const SizedBox(height: 6),
          ...priorities.map((priority) => _PriorityRow(info: priority)),
        ],
      ),
    );
  }
}

class _PriorityRow extends StatelessWidget {
  final _PriorityInfo info;

  const _PriorityRow({required this.info});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: AppSizes.listTileHeight,
      child: Row(
        children: [
          _MiniIcon(
            icon: info.icon,
            color: info.color,
            background: info.background,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              info.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.bodyStrong.copyWith(
                color: AppColors.deliveryInk,
              ),
            ),
          ),
          Container(
            constraints: const BoxConstraints(minWidth: 28),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: info.background,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              info.count.toString(),
              textAlign: TextAlign.center,
              style: AppTextStyles.bodyStrong.copyWith(color: info.color),
            ),
          ),
          const SizedBox(width: 5),
          const Icon(
            Icons.chevron_right_rounded,
            size: 16,
            color: AppColors.textLightMuted,
          ),
        ],
      ),
    );
  }
}

// ignore: unused_element
class _VehicleLoadCard extends StatelessWidget {
  final _VehicleStockSession? session;
  final VoidCallback onViewAll;

  const _VehicleLoadCard({required this.session, required this.onViewAll});

  @override
  Widget build(BuildContext context) {
    final items = session?.items.take(3).toList() ?? const <_StockLine>[];

    return _SurfaceCard(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(
        children: [
          _SectionHeader(
            title: 'Current Vehicle Load',
            trailingIcon: Icons.refresh_rounded,
            trailingText: session?.vehicleNumber,
          ),
          const SizedBox(height: 8),
          if (items.isEmpty)
            SizedBox(
              height: 94,
              child: Center(
                child: Text(
                  'No active loading session',
                  style: AppTextStyles.bodyStrong.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
              ),
            )
          else
            ...items.map((item) => _StockLineRow(item: item)),
          _FooterLink(label: 'View All Items', onTap: onViewAll),
        ],
      ),
    );
  }
}

class _StockLineRow extends StatelessWidget {
  final _StockLine item;

  const _StockLineRow({required this.item});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 43,
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.productName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.bodyStrong.copyWith(
                    color: AppColors.deliveryInk,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  item.variantLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.body.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          Text(
            '${item.loadedQuantityText} Pcs',
            style: AppTextStyles.bodyStrong.copyWith(
              color: AppColors.deliveryInk,
            ),
          ),
        ],
      ),
    );
  }
}

// ignore: unused_element
class _DeliveryStatusCard extends StatelessWidget {
  final _DashboardData data;

  const _DeliveryStatusCard({required this.data});

  @override
  Widget build(BuildContext context) {
    final tiles = [
      _StatusInfo(
        'Awaiting Acceptance',
        data.needsResponse,
        AppColors.deliveryBlue,
      ),
      _StatusInfo('Ready', data.ready, AppColors.deliveryGreen),
      _StatusInfo('In Transit', data.inTransit, AppColors.deliveryOrange),
      _StatusInfo('Delivered', data.completedToday, AppColors.deliveryGreen),
      _StatusInfo('Failed', data.failed, AppColors.deliveryRed),
      _StatusInfo('Partial', data.partial, AppColors.deliveryViolet),
    ];

    return _SurfaceCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          const _SectionHeader(title: 'Delivery Status'),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: tiles.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              childAspectRatio: 2.25,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
            ),
            itemBuilder: (context, index) => _StatusTile(info: tiles[index]),
          ),
        ],
      ),
    );
  }
}

class _StatusTile extends StatelessWidget {
  final _StatusInfo info;

  const _StatusTile({required this.info});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: info.color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: info.color.withValues(alpha: 0.12)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            info.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: AppTextStyles.bodyStrong.copyWith(
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            info.count.toString(),
            style: AppTextStyles.importantNumber.copyWith(color: info.color),
          ),
        ],
      ),
    );
  }
}

class _DeliveriesPreviewCard extends StatelessWidget {
  final List<_DeliveryItem> deliveries;
  final VoidCallback onViewAll;

  const _DeliveriesPreviewCard({
    required this.deliveries,
    required this.onViewAll,
  });

  @override
  Widget build(BuildContext context) {
    return _SurfaceCard(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(
        children: [
          const _SectionHeader(title: 'My Deliveries'),
          const SizedBox(height: 8),
          if (deliveries.isEmpty)
            SizedBox(
              height: 96,
              child: Center(
                child: Text(
                  'No deliveries assigned today',
                  style: AppTextStyles.bodyStrong.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
              ),
            )
          else
            ...deliveries.map(
              (delivery) => _DeliveryPreviewTile(delivery: delivery),
            ),
          _FooterLink(label: 'View All Deliveries', onTap: onViewAll),
        ],
      ),
    );
  }
}

class _DeliveryPreviewTile extends StatelessWidget {
  final _DeliveryItem delivery;

  const _DeliveryPreviewTile({required this.delivery});

  @override
  Widget build(BuildContext context) {
    final color = _statusColor(delivery.status);

    return Container(
      height: 104,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.deliveryCardSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.deliveryCardBorder),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  delivery.customerName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.bodyStrong.copyWith(
                    color: AppColors.deliveryInk,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const Icon(
                Icons.visibility_outlined,
                size: 18,
                color: AppColors.deliveryBlue,
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  delivery.orderNumber,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.small.copyWith(
                    color: AppColors.deliveryInk,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                delivery.formattedAmount,
                style: AppTextStyles.importantNumber.copyWith(
                  fontSize: 18,
                  color: AppColors.deliveryInk,
                ),
              ),
            ],
          ),
          Row(
            children: [
              Text(delivery.formattedDate, style: AppTextStyles.small),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  delivery.statusLabel,
                  style: AppTextStyles.small.copyWith(color: color),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Color _statusColor(String status) {
    return switch (status) {
      'delivered' => AppColors.deliveryGreen,
      'failed' => AppColors.deliveryRed,
      'partially_delivered' => AppColors.deliveryViolet,
      'in_transit' => AppColors.deliveryOrange,
      'accepted' || 'loaded' => AppColors.deliveryBlue,
      _ => AppColors.textMuted,
    };
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final IconData? trailingIcon;
  final String? trailingText;

  const _SectionHeader({
    required this.title,
    this.trailingIcon,
    this.trailingText,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(title, style: AppTextStyles.sectionHeading),
        const Spacer(),
        if (trailingText != null && trailingText!.trim().isNotEmpty) ...[
          Flexible(
            child: Text(
              trailingText!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: AppTextStyles.bodyStrong.copyWith(
                color: AppColors.textMuted,
              ),
            ),
          ),
          const SizedBox(width: 6),
        ],
        if (trailingIcon != null)
          Icon(trailingIcon, size: 18, color: AppColors.deliveryBlue)
        else
          Text(
            'View All',
            style: AppTextStyles.bodyStrong.copyWith(
              color: AppColors.deliveryBlue,
            ),
          ),
      ],
    );
  }
}

class _FooterLink extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _FooterLink({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        height: 36,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: AppTextStyles.bodyStrong.copyWith(
                color: AppColors.deliveryBlue,
              ),
            ),
            const SizedBox(width: 4),
            const Icon(
              Icons.chevron_right_rounded,
              size: 16,
              color: AppColors.deliveryBlue,
            ),
          ],
        ),
      ),
    );
  }
}

class _SurfaceCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const _SurfaceCard({
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.card),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
        border: Border.all(color: AppColors.deliverySurfaceBorder),
        boxShadow: [
          BoxShadow(
            color: AppColors.secondary.withValues(alpha: 0.035),
            blurRadius: 14,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _MiniIcon extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color background;

  const _MiniIcon({
    required this.icon,
    required this.color,
    required this.background,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: AppSizes.buttonHeightCompact,
      height: AppSizes.buttonHeightCompact,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppSizes.controlRadius),
      ),
      child: Icon(icon, color: color, size: AppSizes.iconSmall),
    );
  }
}

class _LoadingPanel extends StatelessWidget {
  const _LoadingPanel();

  @override
  Widget build(BuildContext context) {
    return const _SurfaceCard(child: AppPageSkeleton(rows: 5));
  }
}

class _ErrorPanel extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorPanel({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return _SurfaceCard(
      child: Column(
        children: [
          const Icon(
            Icons.cloud_off_rounded,
            size: 38,
            color: AppColors.deliveryRed,
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Dashboard could not load',
            style: AppTextStyles.cardTitle.copyWith(
              color: AppColors.deliveryInk,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            message,
            textAlign: TextAlign.center,
            style: AppTextStyles.secondary,
          ),
          const SizedBox(height: AppSpacing.md),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.deliveryBlue,
              foregroundColor: AppColors.surface,
              minimumSize: const Size(130, AppSizes.buttonHeight),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppSizes.controlRadius),
              ),
            ),
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: AppSizes.iconMedium),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

class _DashboardData {
  final String userName;
  final String? profilePhoto;
  final _DeliveryDashboardSummary summary;
  final List<_DeliveryItem> deliveries;
  final int openDeliveriesCount;
  final _VehicleStockSession? vehicleStock;
  final _AttendanceRecord? todayAttendance;

  final bool attendanceVerified;
  const _DashboardData({
    this.attendanceVerified = false,
    this.companyCount,
    required this.userName,
    required this.profilePhoto,
    required this.summary,
    required this.deliveries,
    required this.openDeliveriesCount,
    required this.vehicleStock,
    required this.todayAttendance,
  });

  String get firstName {
    final parts = userName.trim().split(RegExp(r'\s+'));
    return parts.isEmpty || parts.first.isEmpty ? 'Partner' : parts.first;
  }

  DateTime get _today => DateTime.now();

  List<_DeliveryItem> get todaysDeliveries {
    return deliveries.where((delivery) {
      final scheduled = delivery.scheduledDate;
      if (scheduled == null) return true;
      return scheduled.year == _today.year &&
          scheduled.month == _today.month &&
          scheduled.day == _today.day;
    }).toList();
  }

  int get deliveriesToday => summary.deliveries;

  final Future<int?>? companyCount;

  int get assignedOrders => openDeliveriesCount;

  int get completedToday => summary.completed;

  int get deliveredOrders => summary.completed;

  int get acceptedOrders =>
      deliveries.where((d) => d.status == 'accepted').length;

  int get pendingToday => summary.pending;

  int get pendingOrders => summary.pending;

  int get canceledOrders => deliveries
      .where((d) => d.status == 'cancelled' || d.status == 'canceled')
      .length;

  int get paymentPending => summary.amountReceivable > 0 ? 1 : 0;

  double get totalAmountToCollect {
    return deliveries.fold<double>(
      0,
      (sum, delivery) => sum + delivery.amountToCollect,
    );
  }

  double get totalAmountCollected {
    return summary.amountCollected;
  }

  double get cashInHand {
    return deliveries
        .where((delivery) => delivery.paymentMode == 'cash')
        .fold<double>(0, (sum, delivery) => sum + delivery.amountCollected);
  }

  double get bankTransfer {
    return deliveries
        .where((delivery) => delivery.paymentMode == 'bank_transfer')
        .fold<double>(0, (sum, delivery) => sum + delivery.amountCollected);
  }

  double get pendingAmount {
    return summary.amountReceivable;
  }

  String get formattedTotalToCollect => _formatMoney(totalAmountToCollect);
  String get formattedTotalCollected => _formatMoney(totalAmountCollected);
  String get formattedCashInHand => _formatMoney(cashInHand);
  String get formattedBankTransfer => _formatMoney(bankTransfer);
  String get formattedPendingAmount => _formatMoney(pendingAmount);

  int get needsResponse =>
      deliveries.where((delivery) => delivery.status == 'planned').length;

  int get failed => summary.failed;

  int get partial => summary.partial;

  int get ready => deliveries
      .where(
        (delivery) =>
            delivery.status == 'accepted' || delivery.status == 'loaded',
      )
      .length;

  int get inTransit =>
      deliveries.where((delivery) => delivery.status == 'in_transit').length;

  bool get isCheckedIn =>
      todayAttendance?.checkIn != null || todayAttendance?.checkOut != null;

  String get checkInText {
    final checkIn = todayAttendance?.checkOut ?? todayAttendance?.checkIn;
    if (checkIn == null) return 'Pending';
    final hour = checkIn.hour > 12
        ? checkIn.hour - 12
        : checkIn.hour == 0
        ? 12
        : checkIn.hour;
    final minute = checkIn.minute.toString().padLeft(2, '0');
    final period = checkIn.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $period';
  }

  String get vehicleNumberText {
    final vehicleNumber = vehicleStock?.vehicleNumber.trim();
    return vehicleNumber == null || vehicleNumber.isEmpty
        ? 'Vehicle not assigned'
        : vehicleNumber;
  }
}

class _DeliveryDashboardSummary {
  final int deliveries;
  final int completed;
  final int pending;
  final int partial;
  final int failed;
  final double deliveryValue;
  final double amountCollected;
  final double amountReceivable;
  final int podCompleted;

  const _DeliveryDashboardSummary({
    required this.deliveries,
    required this.completed,
    required this.pending,
    required this.partial,
    required this.failed,
    required this.deliveryValue,
    required this.amountCollected,
    required this.amountReceivable,
    required this.podCompleted,
  });

  factory _DeliveryDashboardSummary.fromJson(Map<String, dynamic> json) {
    return _DeliveryDashboardSummary(
      deliveries: _readInt(json, const ['deliveries']),
      completed: _readInt(json, const ['completed']),
      pending: _readInt(json, const ['pending']),
      partial: _readInt(json, const ['partial']),
      failed: _readInt(json, const ['failed']),
      deliveryValue: _readDouble(json, const ['delivery_value']),
      amountCollected: _readDouble(json, const ['amount_collected']),
      amountReceivable: _readDouble(json, const ['amount_receivable']),
      podCompleted: _readInt(json, const ['pod_completed']),
    );
  }
}

class _DeliveryPeriodSelector extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onChanged;

  const _DeliveryPeriodSelector({
    required this.selected,
    required this.onChanged,
  });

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

class _DeliveryItem {
  final String id;
  final String orderNumber;
  final String customerName;
  final DateTime? scheduledDate;
  final String status;
  final double amountDue;
  final double amountCollected;
  final String paymentMode;

  const _DeliveryItem({
    required this.id,
    required this.orderNumber,
    required this.customerName,
    required this.scheduledDate,
    required this.status,
    required this.amountDue,
    required this.amountCollected,
    required this.paymentMode,
  });

  factory _DeliveryItem.fromJson(Map<String, dynamic> json) {
    final id = _readString(json, const ['id', 'delivery_id']) ?? '';
    final order = json['order'] is Map<String, dynamic>
        ? json['order'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final source = {...order, ...json};
    return _DeliveryItem(
      id: id,
      orderNumber:
          _readString(source, const [
            'orderNumber',
            'order_number',
            'orderNo',
          ]) ??
          'ORD-${id.isEmpty ? 'NEW' : id.toUpperCase()}',
      customerName:
          _readString(json, const ['customerName', 'customer_name']) ??
          _readNestedString(json, 'customer', const ['name']) ??
          'Customer',
      scheduledDate: deliveryScheduledDate(json),
      status: _normalizeStatus(
        _readString(json, const ['status', 'delivery_status']) ?? 'planned',
      ),
      amountDue: _readDouble(json, const ['amountDue', 'amount_due', 'due']),
      amountCollected: _readDouble(json, const [
        'amountCollected',
        'amount_collected',
        'collectedAmount',
        'collected_amount',
        'paidAmount',
        'paid_amount',
      ]),
      paymentMode: _normalizePaymentMode(
        _readString(json, const [
              'paymentMode',
              'payment_mode',
              'paymentMethod',
              'payment_method',
              'payment_type',
              'collectionMode',
              'collection_mode',
            ]) ??
            '',
      ),
    );
  }

  double get amountToCollect => amountDue;

  String get statusLabel {
    return status
        .split('_')
        .where((part) => part.isNotEmpty)
        .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
        .join(' ');
  }

  String get formattedDate {
    final value = scheduledDate;
    if (value == null) return 'Not scheduled';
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
    return '${value.day} ${months[value.month - 1]} ${value.year}';
  }

  String get formattedAmount {
    return _formatMoney(amountDue);
  }
}

class _VehicleStockSession {
  final String vehicleNumber;
  final List<_StockLine> items;

  const _VehicleStockSession({
    required this.vehicleNumber,
    required this.items,
  });

  factory _VehicleStockSession.fromJson(Map<String, dynamic>? json) {
    if (json == null || json.isEmpty) {
      return const _VehicleStockSession(vehicleNumber: '', items: []);
    }

    final rawItems = json['items'] ?? json['lines'] ?? json['loading_items'];
    return _VehicleStockSession(
      vehicleNumber:
          _readString(json, const [
            'vehicleNumber',
            'vehicle_number',
            'vehicleNo',
          ]) ??
          '',
      items: rawItems is List
          ? rawItems
                .whereType<Map<String, dynamic>>()
                .map(_StockLine.fromJson)
                .toList()
          : const [],
    );
  }
}

class _StockLine {
  final String productName;
  final String variantLabel;
  final double loadedQuantity;

  const _StockLine({
    required this.productName,
    required this.variantLabel,
    required this.loadedQuantity,
  });

  factory _StockLine.fromJson(Map<String, dynamic> json) {
    return _StockLine(
      productName:
          _readString(json, const ['productName', 'product_name', 'name']) ??
          'Product',
      variantLabel:
          _readString(json, const ['variantName', 'variant_name', 'variant']) ??
          _readNestedString(json, 'variant', const ['name', 'label']) ??
          'Loaded stock',
      loadedQuantity: _readDouble(json, const [
        'loadedQuantity',
        'loaded_quantity',
        'loaded_qty',
      ]),
    );
  }

  String get loadedQuantityText {
    if (loadedQuantity == loadedQuantity.roundToDouble()) {
      return loadedQuantity.round().toString();
    }
    return loadedQuantity.toStringAsFixed(1);
  }
}

class _AttendanceRecord {
  final DateTime? date;
  final DateTime? checkIn, checkOut;

  const _AttendanceRecord({
    required this.date,
    required this.checkIn,
    this.checkOut,
  });
}

class _StatInfo {
  final IconData icon;
  final Object? value;
  final String label;
  final Color color;
  final Color background;

  const _StatInfo({
    required this.icon,
    required this.value,
    required this.label,
    required this.color,
    required this.background,
  });
}

class _PriorityInfo {
  final IconData icon;
  final String label;
  final int count;
  final Color color;
  final Color background;

  const _PriorityInfo({
    required this.icon,
    required this.label,
    required this.count,
    required this.color,
    required this.background,
  });
}

class _CollectionInfo {
  final IconData icon;
  final String label;
  final String value;
  final Color color;
  final Color background;

  const _CollectionInfo({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
    required this.background,
  });
}

class _StatusInfo {
  final String label;
  final int count;
  final Color color;

  const _StatusInfo(this.label, this.count, this.color);
}

String? _readString(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value == null) continue;
    final text = value.toString().trim();
    if (text.isNotEmpty) return text;
  }
  return null;
}

String? _readNestedString(
  Map<String, dynamic> json,
  String parentKey,
  List<String> keys,
) {
  final parent = json[parentKey];
  if (parent is! Map<String, dynamic>) return null;
  return _readString(parent, keys);
}

double _readDouble(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is num) return value.toDouble();
    final parsed = double.tryParse(value?.toString() ?? '');
    if (parsed != null) return parsed;
  }
  return 0;
}

int _readInt(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is int) return value;
    if (value is num) return value.toInt();
    final parsed = int.tryParse(value?.toString() ?? '');
    if (parsed != null) return parsed;
  }
  return 0;
}

String _normalizeStatus(String value) {
  return value.trim().toLowerCase().replaceAll('-', '_').replaceAll(' ', '_');
}

String _normalizePaymentMode(String value) {
  final normalized = value
      .trim()
      .toLowerCase()
      .replaceAll('-', '_')
      .replaceAll(' ', '_');
  return switch (normalized) {
    'bank' ||
    'bank_transfer' ||
    'neft' ||
    'rtgs' ||
    'imps' ||
    'upi' ||
    'card' ||
    'online' => 'bank_transfer',
    'cash' || 'cod' => 'cash',
    _ => normalized,
  };
}

String _formatMoney(double value) {
  final rounded = value.round();
  final source = rounded.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < source.length; i++) {
    final remaining = source.length - i;
    buffer.write(source[i]);
    // Indian grouping: first separator after 3 digits, then every 2 digits
    if (remaining > 1 &&
        (remaining == 4 ? true : remaining > 4 && (remaining - 4) % 2 == 0)) {
      buffer.write(',');
    }
  }
  return '${rounded < 0 ? '-' : ''}Rs ${buffer.toString()}';
}

String _formatDateLong(DateTime value) {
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
  return '${value.day} ${months[value.month - 1]} ${value.year}';
}
