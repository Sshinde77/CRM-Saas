import '../../../widgets/app_image.dart';
import '../../../models/list_pagination.dart';
import '../../../widgets/list_pagination_bar.dart';
import 'package:flutter/material.dart';
import '../../../widgets/app_skeleton.dart';

import 'package:crm_saas/core/theme/app_text_styles.dart';

import '../../../constants/app_colors.dart';
import '../../../constants/api_constants.dart';
import '../../../models/end_of_day_return_models.dart';
import '../../delivery/end_of_day/end_of_day_return_screen.dart';
import '../../../core/theme/app_sizes.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../providers/api_provider.dart';
import '../../../routes/app_router.dart';
import '../../../services/api_service.dart';
import '../../delivery/vehicle_stock/delivery_vehicle_loading_screen.dart';
import '../../../utils/product_image_url.dart';
import '../../../widgets/admin/admin_top_bar.dart';
import '../../../widgets/admin/app_drawer.dart';
import '../../../widgets/sidebar_logout_button.dart';
import '../../../widgets/delivery/delivery_bottom_navigation.dart';
import '../../../widgets/delivery/delivery_partner_sidebar.dart';
import '../../../widgets/delivery/delivery_top_bar.dart';

enum VehicleStockMode { admin, delivery }

class VehicleStockScreen extends StatefulWidget {
  final VehicleStockMode mode;

  const VehicleStockScreen({super.key, this.mode = VehicleStockMode.admin});

  const VehicleStockScreen.delivery({super.key})
    : mode = VehicleStockMode.delivery;

  @override
  State<VehicleStockScreen> createState() => _VehicleStockScreenState();
}

class _VehicleStockScreenState extends State<VehicleStockScreen> {
  final _pagination = ListPagination();
  Future<void> _changeListPage() async {
    if (_pagination.isLoading) return;
    setState(() => _pagination.isLoading = true);
    try {
      await _refresh();
    } finally {
      if (mounted) setState(() => _pagination.isLoading = false);
    }
  }

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _historySearchController =
      TextEditingController();
  Future<List<_VehicleStockSession>>? _future;
  bool _didStartLoad = false;
  String _selectedPartner = 'All Delivery Partners';
  String _historyStatus = 'All';

  bool get _isDelivery => widget.mode == VehicleStockMode.delivery;

  /// Loads from earlier days that are still open, or waiting for approval.
  /// Fetched apart from the paged history so none are hidden on a later page.
  List<_VehicleStockSession> _unclosed = const [];

  Future<void> _loadUnclosed(
    ApiProvider provider,
    Map<String, String> productImages, {
    String? deliveryPartnerId,
  }) async {
    try {
      // `open` is active plus waiting for approval. A server without it
      // answers with nothing (or an error), so ask for `active` then.
      var rows = const <Map<String, dynamic>>[];
      try {
        rows = await _allSessions(provider, 'open', deliveryPartnerId);
      } catch (_) {}
      if (rows.isEmpty) {
        rows = await _allSessions(provider, 'active', deliveryPartnerId);
      }
      _unclosed =
          rows
              .map(
                (row) => _VehicleStockSession.fromJson(
                  row,
                  productImages: productImages,
                ),
              )
              .where(
                (session) =>
                    _needsClosing(session) &&
                    (deliveryPartnerId == null ||
                        session.partnerId.isEmpty ||
                        session.partnerId == deliveryPartnerId),
              )
              .toList()
            ..sort((a, b) => _sessionTime(a).compareTo(_sessionTime(b)));
    } catch (_) {
      _unclosed = const [];
    }
  }

  Future<List<Map<String, dynamic>>> _allSessions(
    ApiProvider provider,
    String status,
    String? deliveryPartnerId,
  ) async {
    final pagination = ListPagination()..pageSize = 100;
    final rows = <Map<String, dynamic>>[];
    try {
      for (var page = 1; page <= 20; page++) {
        pagination.page = page;
        rows.addAll(
          await provider.fetchVehicleStockSessions(
            deliveryPartnerId: deliveryPartnerId,
            status: status,
            pagination: pagination,
          ),
        );
        if (page >= pagination.totalPages) break;
      }
    } finally {
      pagination.dispose();
    }
    return rows;
  }

  Future<void> _closePreviousLoad() async {
    final open = _unclosed
        .where((session) => !session.isPendingApproval)
        .toList();
    if (open.isEmpty) return;
    var session = open.first;
    if (open.length > 1) {
      final picked = await showModalBottomSheet<_VehicleStockSession>(
        context: context,
        builder: (sheet) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final item in open)
                ListTile(
                  title: Text(
                    _formatDate(item.sessionDate ?? item.startedAt),
                  ),
                  subtitle: Text(item.vehicleNumber),
                  onTap: () => Navigator.of(sheet).pop(item),
                ),
            ],
          ),
        ),
      );
      if (picked == null) return;
      session = picked;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EndOfDayReturnScreen(sessionData: session.raw),
      ),
    );
    if (mounted) await _refresh();
  }

  @override
  void dispose() {
    _pagination.dispose();
    _historySearchController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didStartLoad) {
      _future = _load();
      _didStartLoad = true;
    }
  }

  Future<List<_VehicleStockSession>> _load() async {
    final provider = ApiProviderScope.of(context);
    Map<String, String> productImages = const {};
    try {
      productImages = _productImageLookup(
        await provider.fetchProducts(isActive: true),
      );
    } catch (_) {
      // Vehicle stock remains usable if the optional catalogue lookup fails.
    }
    if (_isDelivery) {
      final authMe = await provider.fetchAuthMe();
      final currentUser = provider.currentUser ?? authMe?.user;
      final deliveryPartnerId = currentUser?.id?.trim();
      if (deliveryPartnerId == null || deliveryPartnerId.isEmpty) {
        throw const _VehicleStockException('Delivery partner id is missing.');
      }
      await _loadUnclosed(
        provider,
        productImages,
        deliveryPartnerId: deliveryPartnerId,
      );
      final currentJson = await provider.fetchCurrentVehicleStock(
        deliveryPartnerId,
      );
      List<Map<String, dynamic>> historyRows;
      try {
        historyRows = await provider.fetchVehicleStockSessions(
          deliveryPartnerId: deliveryPartnerId,
          pagination: _pagination,
        );
      } catch (_) {
        historyRows = const [];
      }
      final current = currentJson == null
          ? null
          : _VehicleStockSession.fromJson(
              currentJson,
              isCurrent: true,
              productImages: productImages,
            );
      final history =
          historyRows
              .map(
                (row) => _VehicleStockSession.fromJson(
                  row,
                  productImages: productImages,
                ),
              )
              .where(
                (session) =>
                    session.partnerId == deliveryPartnerId ||
                    (session.partnerId.isEmpty &&
                        (current == null ||
                            current.partnerName.isEmpty ||
                            session.partnerName.isEmpty ||
                            session.partnerName == current.partnerName)),
              )
              .where(
                (session) =>
                    current == null ||
                    session.id.isEmpty ||
                    session.id != current.id,
              )
              .toList()
            ..sort((a, b) => _sessionTime(b).compareTo(_sessionTime(a)));
      return [?current, ...history];
    }

    await _loadUnclosed(provider, productImages);
    final rows = await provider.fetchVehicleStockSessions(
      pagination: _pagination,
    );
    return rows
        .map(
          (row) =>
              _VehicleStockSession.fromJson(row, productImages: productImages),
        )
        .toList();
  }

  Future<void> _refresh() async {
    final request = _load();
    setState(() { _future = request; });
    await request;
  }

  Future<void> _openDetails(_VehicleStockSession session) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _VehicleStockDetailScreen(
          session: session,
          isDelivery: _isDelivery,
        ),
      ),
    );
    if (changed == true && mounted) await _refresh();
  }

  Future<void> _openVehicleLoading({
    String? deliveryPartnerId,
    String? deliveryPartnerName,
  }) async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => DeliveryVehicleLoadingScreen(
          deliveryPartnerId: deliveryPartnerId,
          deliveryPartnerName: deliveryPartnerName,
        ),
      ),
    );
    if (created == true && mounted) {
      await _refresh();
    }
  }

  List<String> _partners(List<_VehicleStockSession> sessions) {
    final names =
        sessions
            .map((session) => session.partnerName)
            .where((name) => name.trim().isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    return ['All Delivery Partners', ...names];
  }

  List<_VehicleStockSession> _filtered(List<_VehicleStockSession> sessions) {
    if (_isDelivery || _selectedPartner == 'All Delivery Partners') {
      return sessions;
    }
    return sessions
        .where((session) => session.partnerName == _selectedPartner)
        .toList();
  }

  List<_VehicleStockSession> _deliveryHistory(
    List<_VehicleStockSession> sessions,
    _VehicleStockSession? current,
  ) {
    final query = _historySearchController.text.trim().toLowerCase();
    return sessions.where((session) {
      if (identical(session, current)) return false;
      final matchesStatus =
          _historyStatus == 'All' ||
          _stockStatusGroup(session.status) == _historyStatus;
      final searchable = [
        session.vehicleNumber,
        session.vehicleType,
        session.partnerName,
        _formatDate(session.sessionDate ?? session.startedAt),
      ].join(' ').toLowerCase();
      return matchesStatus && (query.isEmpty || searchable.contains(query));
    }).toList();
  }

  _VehicleStockSession? _currentStockSession(
    List<_VehicleStockSession> sessions,
  ) {
    for (final session in sessions) {
      if ((session.isCurrent || _isActiveStockStatus(session.status)) &&
          _isTodaysLoading(session)) {
        return session;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    _pagination.filters = {
      'search': _historySearchController.text,
      if (_historyStatus != 'All') 'status': _historyStatus.toLowerCase(),
    };
    if (_pagination.observe(
      [
        _historySearchController.text,
        _historyStatus,
        _selectedPartner,
      ].join('|'),
    )) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refresh();
      });
    }

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: _isDelivery
          ? const Color(0xFFF8FAF9)
          : AppColors.background,
      drawer: _isDelivery
          ? const DeliveryPartnerSidebar(
              currentRoute: AppRoutes.deliveryVehicleStock,
            )
          : const AppDrawer(activeItem: 'Vehicle Stock'),
      bottomNavigationBar: _isDelivery
          ? const DeliveryBottomNavigation(currentIndex: -1)
          : null,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (_isDelivery)
              DeliveryTopBar(
                title: 'Vehicle Stock',
                subtitle: 'Track loaded, delivered and remaining items',
                leadingIcon: Icons.menu_rounded,
                onLeadingTap: () => _scaffoldKey.currentState?.openDrawer(),
                actions: [
                  DeliveryTopBarAction(
                    icon: Icons.add_box_outlined,
                    tooltip: 'Record opening load',
                    onTap: () => _openVehicleLoading(),
                  ),
                ],
              )
            else
              AdminTopBar(
                title: 'Vehicle Stock',
                leadingIcon: Icons.menu_rounded,
                onLeadingTap: () => _scaffoldKey.currentState?.openDrawer(),
              ),
            Expanded(
              child: FutureBuilder<List<_VehicleStockSession>>(
                future: _future,
                builder: (context, snapshot) {
                  final sessions =
                      snapshot.data ?? const <_VehicleStockSession>[];
                  final filtered = _filtered(sessions);
                  final current = _isDelivery
                      ? _currentStockSession(filtered)
                      : null;
                  final history = _isDelivery
                      ? _deliveryHistory(filtered, current)
                      : const <_VehicleStockSession>[];
                  final isLoading =
                      snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData;

                  return RefreshIndicator(
                    color: AppColors.deliveryGreen,
                    onRefresh: _refresh,
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: EdgeInsets.fromLTRB(12, 12, 12, 24),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 920),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (!_isDelivery)
                                _AdminListFilter(
                                  partners: _partners(sessions),
                                  selectedPartner: _selectedPartner,
                                  onPartnerChanged: (value) {
                                    if (value != null) {
                                      setState(() => _selectedPartner = value);
                                    }
                                  },
                                ),
                              if (_isDelivery &&
                                  !isLoading &&
                                  !snapshot.hasError)
                                _DeliveryStockOverview(
                                  session: current,
                                  onLoadStock: () => _openVehicleLoading(
                                    deliveryPartnerId: current?.partnerId,
                                    deliveryPartnerName: current?.partnerName,
                                  ),
                                ),
                              if (_isDelivery &&
                                  _unclosed.any(
                                    (session) => !session.isPendingApproval,
                                  )) ...[
                                const SizedBox(height: 12),
                                SizedBox(
                                  width: double.infinity,
                                  child: FilledButton.icon(
                                    onPressed: _closePreviousLoad,
                                    icon: const Icon(Icons.history_rounded),
                                    label: const Text('Close Previous Load'),
                                  ),
                                ),
                              ],
                              if (!_isDelivery && _unclosed.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                Text(
                                  'Pending from previous days',
                                  style: AppTextStyles.sectionHeading,
                                ),
                                const SizedBox(height: 8),
                                for (final session in _filtered(_unclosed))
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: _VehicleListCard(
                                      session: session,
                                      showPartner: true,
                                      historyStyle: false,
                                      onTap: () => _openDetails(session),
                                    ),
                                  ),
                                const Divider(),
                              ],
                              if (_isDelivery) ...[
                                const SizedBox(height: 16),
                                Text(
                                  'History',
                                  style: AppTextStyles.sectionHeading.copyWith(
                                    color: AppColors.deliveryInk,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                _DeliveryHistoryToolbar(
                                  controller: _historySearchController,
                                  selectedStatus: _historyStatus,
                                  onSearchChanged: (_) => setState(() {}),
                                  onStatusChanged: (value) =>
                                      setState(() => _historyStatus = value),
                                ),
                              ],
                              const SizedBox(height: 12),
                              if (isLoading)
                                const _LoadingState()
                              else if (snapshot.hasError)
                                _ErrorState(
                                  message: _cleanError(snapshot.error),
                                  onRetry: _refresh,
                                )
                              else if (_isDelivery && history.isEmpty)
                                const _InlineEmpty(
                                  message: 'No previous stock sessions found.',
                                )
                              else if (filtered.isEmpty)
                                _EmptyState(isDelivery: _isDelivery)
                              else
                                ...(_isDelivery ? history : filtered).map(
                                  (session) => Padding(
                                    padding: const EdgeInsets.only(bottom: 12),
                                    child: _VehicleListCard(
                                      session: session,
                                      showPartner: !_isDelivery,
                                      historyStyle: _isDelivery,
                                      onTap: () => _openDetails(session),
                                    ),
                                  ),
                                ),
                              if (!isLoading)
                                ListPaginationBar(
                                  pagination: _pagination,
                                  onChanged: _changeListPage,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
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

class _AdminListFilter extends StatelessWidget {
  final List<String> partners;
  final String selectedPartner;
  final ValueChanged<String?> onPartnerChanged;

  const _AdminListFilter({
    required this.partners,
    required this.selectedPartner,
    required this.onPartnerChanged,
  });

  @override
  Widget build(BuildContext context) {
    return _SurfaceCard(
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Filter by delivery partner',
              style: AppTextStyles.bodyStrong.copyWith(
                color: AppColors.deliveryInk,
              ),
            ),
          ),
          const SizedBox(width: 10),
          _PartnerFilter(
            partners: partners,
            value: partners.contains(selectedPartner)
                ? selectedPartner
                : 'All Delivery Partners',
            onChanged: onPartnerChanged,
          ),
        ],
      ),
    );
  }
}

class _PartnerFilter extends StatelessWidget {
  final List<String> partners;
  final String value;
  final ValueChanged<String?> onChanged;

  const _PartnerFilter({
    required this.partners,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 210),
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F9FC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E7F0)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isExpanded: true,
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
          style: AppTextStyles.body.copyWith(color: AppColors.deliveryInk),
          items: partners
              .map(
                (partner) => DropdownMenuItem(
                  value: partner,
                  child: Text(partner, overflow: TextOverflow.ellipsis),
                ),
              )
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }
}

class _DeliveryHistoryToolbar extends StatelessWidget {
  const _DeliveryHistoryToolbar({
    required this.controller,
    required this.selectedStatus,
    required this.onSearchChanged,
    required this.onStatusChanged,
  });

  final TextEditingController controller;
  final String selectedStatus;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<String> onStatusChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 44,
            child: TextField(
              controller: controller,
              onChanged: onSearchChanged,
              textInputAction: TextInputAction.search,
              style: AppTextStyles.secondary,
              decoration: InputDecoration(
                hintText: 'Search history',
                hintStyle: AppTextStyles.inputHint,
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: controller.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          controller.clear();
                          onSearchChanged('');
                        },
                      ),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(
                    color: AppColors.deliverySurfaceBorder,
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(
                    color: AppColors.deliverySurfaceBorder,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        PopupMenuButton<String>(
          tooltip: 'Filter stock history',
          initialValue: selectedStatus,
          onSelected: onStatusChanged,
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'All', child: Text('All sessions')),
            PopupMenuItem(value: 'Active', child: Text('Active')),
            PopupMenuItem(value: 'Closed', child: Text('Closed')),
          ],
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: selectedStatus == 'All'
                  ? Colors.white
                  : AppColors.deliveryGreenSoft,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.deliverySurfaceBorder),
            ),
            child: Icon(
              Icons.tune_rounded,
              size: 20,
              color: selectedStatus == 'All'
                  ? AppColors.deliveryInk
                  : AppColors.deliveryGreen,
            ),
          ),
        ),
      ],
    );
  }
}

class _DeliveryStockOverview extends StatelessWidget {
  /// Today's loading session, or null when there is none (Draft: 0 / 0 / 0).
  final _VehicleStockSession? session;

  final VoidCallback onLoadStock;

  const _DeliveryStockOverview({
    required this.session,
    required this.onLoadStock,
  });

  @override
  Widget build(BuildContext context) {
    final session = this.session;
    final String status = session == null
        ? 'draft'
        : session.loadStatus == 'draft' || session.loadStatus == 'pending'
        ? session.loadStatus
        : (session.status.isEmpty ? 'active' : session.status);
    return _SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const _TintIcon(
                icon: Icons.local_shipping_outlined,
                color: AppColors.deliveryGreen,
                background: AppColors.deliveryGreenSoft,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Today's Loading",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.cardTitle.copyWith(
                        color: AppColors.deliveryInk,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      session == null
                          ? 'Nothing loaded for today'
                          : session.isPendingApproval
                          ? 'Waiting for approval'
                          : session.carriedOver && session.sessionDate != null
                          ? 'Carried over from ${_formatDate(session.sessionDate)}'
                          : session.vehicleNumber.isEmpty
                          ? '${session.items.length} products loaded'
                          : '${session.vehicleNumber}  •  ${session.items.length} products',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.smallStrong,
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                // Submitted for closing: no further loading until reviewed.
                onPressed: session?.isPendingApproval == true
                    ? null
                    : onLoadStock,
                icon: const Icon(Icons.add_box_outlined, size: 18),
                label: const Text('Load'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.deliveryGreen,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: AppTextStyles.bodyStrong,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _StatusPill(status),
              const Spacer(),
              Text(
                'Current stock',
                style: AppTextStyles.smallStrong.copyWith(
                  color: AppColors.deliveryGreen.withValues(alpha: 0.9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _OverviewMetric(
                  label: 'Loaded',
                  value: _qty(session?.totalLoaded ?? 0),
                  color: AppColors.deliveryBlue,
                  background: AppColors.deliveryBlueSoft,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _OverviewMetric(
                  label: 'Delivered',
                  value: _qty(session?.totalDelivered ?? 0),
                  color: AppColors.deliveryOrange,
                  background: AppColors.deliveryOrangeSoft,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _OverviewMetric(
                  label: 'Remaining',
                  value: _qty(session?.totalRemaining ?? 0),
                  color: AppColors.deliveryGreen,
                  background: AppColors.deliveryGreenSoft,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OverviewMetric extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final Color background;

  const _OverviewMetric({
    required this.label,
    required this.value,
    required this.color,
    required this.background,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.bodyStrong.copyWith(color: color),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.smallStrong,
          ),
        ],
      ),
    );
  }
}

class _VehicleListCard extends StatelessWidget {
  final _VehicleStockSession session;
  final bool showPartner;
  final VoidCallback onTap;
  final bool historyStyle;

  const _VehicleListCard({
    required this.session,
    required this.showPartner,
    required this.onTap,
    this.historyStyle = false,
  });

  @override
  Widget build(BuildContext context) {
    final subtitle = [
      if (session.vehicleType.isNotEmpty) session.vehicleType,
      if (showPartner && session.partnerName.isNotEmpty)
        'Driver: ${session.partnerName}',
    ].join(' / ');

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(AppSizes.cardRadius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppSizes.cardRadius),
            border: Border.all(color: AppColors.deliverySurfaceBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            children: [
              Row(
                children: [
                  const _TintIcon(
                    icon: Icons.local_shipping_rounded,
                    color: Color(0xFF2563EB),
                    background: Color(0xFFEAF3FF),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          historyStyle
                              ? _formatDate(
                                  session.sessionDate ?? session.startedAt,
                                )
                              : session.vehicleNumber.isEmpty
                              ? 'Vehicle not assigned'
                              : session.vehicleNumber,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.cardTitle.copyWith(
                            color: AppColors.deliveryInk,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          historyStyle
                              ? session.vehicleNumber.isEmpty
                                    ? 'Stock session'
                                    : session.vehicleNumber
                              : subtitle.isEmpty
                              ? 'Stock session'
                              : subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.smallStrong,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _StatusPill(session.status),
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.textMuted,
                    size: 20,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _MiniStockStat(
                      label: 'Loaded',
                      value: _qty(session.totalLoaded),
                      color: AppColors.deliveryBlue,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _MiniStockStat(
                      label: 'Delivered',
                      value: _qty(session.totalDelivered),
                      color: AppColors.deliveryOrange,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _MiniStockStat(
                      label: historyStyle ? 'Returned' : 'Remaining',
                      value: _qty(
                        historyStyle
                            ? session.totalReturned
                            : session.totalRemaining,
                      ),
                      color: AppColors.deliveryGreen,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniStockStat extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _MiniStockStat({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F9FC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.deliverySurfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.secondaryStrong.copyWith(color: color),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.smallStrong,
          ),
        ],
      ),
    );
  }
}

/// Close, approve or reject, depending on where the load stands.
/// Loads waiting for approval, for an Accountant: review, approve or reject.
class ClosureApprovalsScreen extends StatefulWidget {
  const ClosureApprovalsScreen({super.key});

  @override
  State<ClosureApprovalsScreen> createState() => _ClosureApprovalsScreenState();
}

class _ClosureApprovalsScreenState extends State<ClosureApprovalsScreen> {
  Future<List<_VehicleStockSession>>? _future;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  Future<List<_VehicleStockSession>> _load() async {
    final rows = await ApiProviderScope.read(
      context,
    ).service.fetchPendingClosures();
    return rows.map(_VehicleStockSession.fromJson).toList();
  }

  Future<void> _refresh() async {
    final request = _load();
    setState(() { _future = request; });
    try {
      await request;
    } catch (_) {
      // Shown by the FutureBuilder.
    }
  }

  Future<void> _open(_VehicleStockSession session) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            _VehicleStockDetailScreen(session: session, isDelivery: false),
      ),
    );
    if (changed == true && mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Closure Approvals')),
      drawer: const Drawer(
        child: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [SidebarLogoutButton()],
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: FutureBuilder<List<_VehicleStockSession>>(
          future: _future,
          builder: (context, snapshot) {
            final sessions = snapshot.data;
            return ListView(
              padding: const EdgeInsets.all(12),
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                if (snapshot.connectionState == ConnectionState.waiting)
                  const LinearProgressIndicator(),
                if (snapshot.hasError) ...[
                  Text(_cleanError(snapshot.error)),
                  TextButton(onPressed: _refresh, child: const Text('Retry')),
                ] else if (sessions != null && sessions.isEmpty)
                  const Center(child: Text('No loads waiting for approval'))
                else
                  for (final session in sessions ?? const [])
                    Card(
                      child: ListTile(
                        title: Text(
                          session.partnerName.isEmpty
                              ? 'Delivery Partner'
                              : session.partnerName,
                        ),
                        subtitle: Text(
                          '${_formatDate(session.sessionDate ?? session.startedAt)}'
                          '  •  ${session.vehicleNumber}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _open(session),
                      ),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ClosureActions extends StatefulWidget {
  final _VehicleStockSession session;
  final bool isDelivery;

  const _ClosureActions({required this.session, required this.isDelivery});

  @override
  State<_ClosureActions> createState() => _ClosureActionsState();
}

class _ClosureActionsState extends State<_ClosureActions> {
  bool _busy = false;

  Future<void> _close() async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            EndOfDayReturnScreen(sessionData: widget.session.raw),
      ),
    );
    if (done == true && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _review({required bool approve}) async {
    var reason = '';
    final leftBehind = ClosureLine.fromSession(
      widget.session.raw,
    ).any((line) => (line.leftOnVehicle ?? 0) > 0);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(approve ? 'Approve closure?' : 'Reject closure?'),
        content: approve
            ? Text(
                'The load will close and returned stock goes back to '
                'inventory.'
                '${leftBehind ? '\n\nSome stock stays on the vehicle. '
                          'Check "Left on vehicle" first.' : ''}',
              )
            : TextField(
                autofocus: true,
                maxLength: 500,
                maxLines: null,
                decoration: const InputDecoration(labelText: 'Reason'),
                onChanged: (value) => reason = value,
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(approve ? 'Approve' : 'Reject'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (!approve && reason.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a reason to reject the closure.')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await ApiProviderScope.of(context).reviewVehicleStockClosure(
        sessionId: widget.session.id,
        rejectReason: approve ? null : reason.trim(),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_cleanError(error))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final Widget child;
    if (session.isPendingApproval) {
      child = widget.isDelivery
          ? const Text('Pending Approval', textAlign: TextAlign.center)
          : Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy ? null : () => _review(approve: false),
                    child: const Text('Reject'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _busy ? null : () => _review(approve: true),
                    child: const Text('Approve'),
                  ),
                ),
              ],
            );
    } else if (_needsClosing(session)) {
      child = FilledButton(
        onPressed: _close,
        child: const Text('Close Load'),
      );
    } else {
      return const SizedBox.shrink();
    }
    return SafeArea(
      child: Padding(padding: const EdgeInsets.all(12), child: child),
    );
  }
}

class _VehicleStockDetailScreen extends StatelessWidget {
  final _VehicleStockSession session;
  final bool isDelivery;

  const _VehicleStockDetailScreen({
    required this.session,
    required this.isDelivery,
  });

  @override
  Widget build(BuildContext context) {
    final closureLines =
        session.isPendingApproval || session.approvalStatus == 'rejected'
        ? ClosureLine.fromSession(session.raw)
        : const <ClosureLine>[];
    return Scaffold(
      bottomNavigationBar: _ClosureActions(
        session: session,
        isDelivery: isDelivery,
      ),
      backgroundColor: isDelivery
          ? const Color(0xFFF8FAF9)
          : AppColors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (isDelivery)
              DeliveryTopBar(
                title: 'Vehicle Loading',
                subtitle: 'Review loaded stock for your vehicle',
                leadingIcon: Icons.arrow_back_rounded,
                onLeadingTap: () => Navigator.of(context).maybePop(),
              )
            else
              AdminTopBar(
                title: 'Vehicle Stock',
                leadingIcon: Icons.arrow_back_rounded,
                onLeadingTap: () => Navigator.of(context).maybePop(),
              ),
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 920),
                    child: isDelivery
                        ? Column(
                            children: [
                              _DeliveryStockSummary(session: session),
                              const SizedBox(height: 12),
                              _DeliveryLoadingDetails(session: session),
                              const SizedBox(height: 12),
                              _DeliveryStockProducts(session: session),
                              if (closureLines.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                _ClosureFigures(closureLines),
                              ],
                            ],
                          )
                        : Column(
                            children: [
                              _SessionInfoCard(session: session),
                              const SizedBox(height: 12),
                              _StockItemsTable(session: session),
                              if (closureLines.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                _ClosureFigures(closureLines),
                              ],
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What was submitted for closing, line by line.
class _ClosureFigures extends StatelessWidget {
  final List<ClosureLine> lines;

  const _ClosureFigures(this.lines);

  static String _number(double? value) => value == null
      ? '—'
      : value.toStringAsFixed(value == value.roundToDouble() ? 0 : 2);

  @override
  Widget build(BuildContext context) {
    return _SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Closure request', style: AppTextStyles.sectionHeading),
          for (final line in lines) ...[
            const Divider(),
            Text(line.productName, style: AppTextStyles.bodyStrong),
            Text(
              'Returned ${_number(line.returned)}  •  '
              'Expected ${_number(line.expected)}\n'
              'Remaining ${_number(line.remaining)}  •  '
              'Held for orders ${_number(line.held)}',
              style: AppTextStyles.smallStrong,
            ),
            Text(
              'Left on vehicle ${_number(line.leftOnVehicle)}',
              style: (line.leftOnVehicle ?? 0) > 0
                  ? AppTextStyles.bodyStrong.copyWith(
                      color: const Color(0xFFB45309),
                    )
                  : AppTextStyles.smallStrong,
            ),
          ],
        ],
      ),
    );
  }
}

class _DeliveryStockSummary extends StatelessWidget {
  final _VehicleStockSession session;

  const _DeliveryStockSummary({required this.session});

  @override
  Widget build(BuildContext context) {
    return _SurfaceCard(
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Stock summary',
                  style: AppTextStyles.sectionHeading.copyWith(
                    color: AppColors.deliveryInk,
                  ),
                ),
              ),
              _StatusPill(session.status),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = 8.0;
              final columns = constraints.maxWidth >= 600 ? 4 : 2;
              final width =
                  (constraints.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  _DeliverySummaryMetric(
                    width: width,
                    icon: Icons.inventory_2_outlined,
                    label: 'Loaded',
                    value: session.totalLoaded,
                    color: AppColors.deliveryBlue,
                    background: AppColors.deliveryBlueSoft,
                  ),
                  _DeliverySummaryMetric(
                    width: width,
                    icon: Icons.local_shipping_outlined,
                    label: 'Delivered',
                    value: session.totalDelivered,
                    color: AppColors.deliveryOrange,
                    background: AppColors.deliveryOrangeSoft,
                  ),
                  _DeliverySummaryMetric(
                    width: width,
                    icon: Icons.inventory_outlined,
                    label: 'Remaining',
                    value: session.totalRemaining,
                    color: AppColors.deliveryGreen,
                    background: AppColors.deliveryGreenSoft,
                  ),
                  _DeliverySummaryMetric(
                    width: width,
                    icon: Icons.keyboard_return_rounded,
                    label: 'Returned',
                    value: session.totalReturned,
                    color: AppColors.deliveryViolet,
                    background: AppColors.deliveryViolet.withValues(
                      alpha: 0.08,
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _DeliverySummaryMetric extends StatelessWidget {
  final double width;
  final IconData icon;
  final String label;
  final double value;
  final Color color;
  final Color background;

  const _DeliverySummaryMetric({
    required this.width,
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
    required this.background,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.14)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _qty(value),
                  style: AppTextStyles.bodyStrong.copyWith(color: color),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.smallStrong,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DeliveryLoadingDetails extends StatelessWidget {
  final _VehicleStockSession session;

  const _DeliveryLoadingDetails({required this.session});

  @override
  Widget build(BuildContext context) {
    return _SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const _TintIcon(
                icon: Icons.calendar_month_outlined,
                color: AppColors.deliveryGreen,
                background: AppColors.deliveryGreenSoft,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Loading Details',
                  style: AppTextStyles.sectionHeading.copyWith(
                    color: AppColors.deliveryInk,
                  ),
                ),
              ),
              _StatusPill(session.status),
            ],
          ),
          const SizedBox(height: 14),
          _DeliveryDetailField(
            icon: Icons.calendar_today_outlined,
            label: 'Loading Date',
            value: _formatDate(session.sessionDate),
          ),
          const SizedBox(height: 8),
          _DeliveryDetailField(
            icon: Icons.person_outline_rounded,
            label: 'Delivery Partner',
            value: session.partnerName,
          ),
          const SizedBox(height: 8),
          _DeliveryDetailField(
            icon: Icons.local_shipping_outlined,
            label: 'Vehicle Number',
            value: session.vehicleNumber,
          ),
          if (session.vehicleType.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            _DeliveryDetailField(
              icon: Icons.category_outlined,
              label: 'Vehicle Type',
              value: session.vehicleType,
            ),
          ],
        ],
      ),
    );
  }
}

class _DeliveryDetailField extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _DeliveryDetailField({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTextStyles.smallStrong),
        const SizedBox(height: 4),
        Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF9FBFA),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.deliverySurfaceBorder),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: AppColors.deliveryGreen),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  value.trim().isEmpty ? '-' : value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.secondaryStrong.copyWith(
                    color: AppColors.deliveryInk,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DeliveryStockProducts extends StatefulWidget {
  final _VehicleStockSession session;

  const _DeliveryStockProducts({required this.session});

  @override
  State<_DeliveryStockProducts> createState() => _DeliveryStockProductsState();
}

class _DeliveryStockProductsState extends State<_DeliveryStockProducts> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final products = widget.session.items.where((item) {
      final query = _query.trim().toLowerCase();
      if (query.isEmpty) return true;
      return item.productName.toLowerCase().contains(query) ||
          item.variantId.toLowerCase().contains(query);
    }).toList();

    return _SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Products',
            style: AppTextStyles.sectionHeading.copyWith(
              color: AppColors.deliveryInk,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            onChanged: (value) => setState(() => _query = value),
            style: AppTextStyles.secondary,
            decoration: InputDecoration(
              hintText: 'Search products by name or SKU',
              hintStyle: AppTextStyles.inputHint,
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              filled: true,
              fillColor: const Color(0xFFF9FBFA),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(
                  color: AppColors.deliverySurfaceBorder,
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(
                  color: AppColors.deliverySurfaceBorder,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (widget.session.items.isEmpty)
            const _InlineEmpty(message: 'No stock items found in this session.')
          else if (products.isEmpty)
            const _InlineEmpty(message: 'No products match your search.')
          else
            ...products.indexed.map(
              (entry) => Column(
                children: [
                  _DeliveryProductRow(item: entry.$2),
                  if (entry.$1 != products.length - 1)
                    const Divider(
                      height: 20,
                      color: AppColors.deliverySurfaceBorder,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _DeliveryProductRow extends StatelessWidget {
  final _VehicleStockItem item;

  const _DeliveryProductRow({required this.item});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 52,
          height: 52,
          child: _ProductImage(imageUrl: item.imageUrl),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.productName.isEmpty ? 'Unnamed product' : item.productName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.secondaryStrong.copyWith(
                  color: AppColors.deliveryInk,
                ),
              ),
              if (item.variantId.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  'SKU: ${item.variantId}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.small,
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  _DeliveryProductQuantity(
                    label: 'Loaded',
                    value: item.loaded,
                    color: AppColors.deliveryBlue,
                  ),
                  _DeliveryProductQuantity(
                    label: 'Delivered',
                    value: item.delivered,
                    color: AppColors.deliveryGreen,
                  ),
                  _DeliveryProductQuantity(
                    label: 'Remaining',
                    value: item.remaining,
                    color: AppColors.deliveryOrange,
                  ),
                  _DeliveryProductQuantity(
                    label: 'Returned',
                    value: item.returned,
                    color: AppColors.deliveryRed,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DeliveryProductQuantity extends StatelessWidget {
  final String label;
  final double value;
  final Color color;

  const _DeliveryProductQuantity({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppTextStyles.smallStrong),
        const SizedBox(height: 2),
        Text(
          _qty(value),
          style: AppTextStyles.smallStrong.copyWith(color: color),
        ),
      ],
    );
  }
}

class _SessionInfoCard extends StatelessWidget {
  final _VehicleStockSession session;

  const _SessionInfoCard({required this.session});

  @override
  Widget build(BuildContext context) {
    return _SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _TintIcon(
                icon: Icons.delivery_dining_rounded,
                color: Color(0xFF0D7A24),
                background: Color(0xFFE9F7EA),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Active Session',
                  style: AppTextStyles.sectionHeading.copyWith(
                    color: const Color(0xFF065F1B),
                  ),
                ),
              ),
              _StatusPill(session.status),
            ],
          ),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 560;
              final itemWidth = wide
                  ? (constraints.maxWidth - 12) / 2
                  : constraints.maxWidth;
              return Wrap(
                spacing: 12,
                runSpacing: 14,
                children: [
                  _InfoField(
                    width: itemWidth,
                    icon: Icons.local_shipping_outlined,
                    label: 'Vehicle Number',
                    value: session.vehicleNumber,
                  ),
                  _InfoField(
                    width: itemWidth,
                    icon: Icons.local_shipping_outlined,
                    label: 'Vehicle Type',
                    value: session.vehicleType,
                  ),
                  _InfoField(
                    width: itemWidth,
                    icon: Icons.person_outline_rounded,
                    label: 'Delivery Partner',
                    value: session.partnerName,
                  ),
                  _InfoField(
                    width: itemWidth,
                    icon: Icons.calendar_month_outlined,
                    label: 'Session Date',
                    value: _formatDate(session.sessionDate),
                  ),
                  _InfoField(
                    width: itemWidth,
                    icon: Icons.event_outlined,
                    label: 'Session Started',
                    value: _formatDateTime(session.startedAt),
                  ),
                  _InfoField(
                    width: itemWidth,
                    icon: Icons.schedule_rounded,
                    label: 'Last Updated',
                    value: _formatDateTime(session.updatedAt),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _InfoField extends StatelessWidget {
  final double width;
  final IconData icon;
  final String label;
  final String value;

  const _InfoField({
    required this.width,
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: const Color(0xFF4A546B), size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.fieldLabel.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value.trim().isEmpty ? '-' : value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.bodyStrong.copyWith(
                    color: AppColors.deliveryInk,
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

class _StockItemsTable extends StatelessWidget {
  final _VehicleStockSession session;

  const _StockItemsTable({required this.session});

  @override
  Widget build(BuildContext context) {
    return _SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.inventory_2_outlined,
                color: Color(0xFF0D7A24),
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Vehicle Stock Items',
                  style: AppTextStyles.sectionHeading.copyWith(
                    color: AppColors.deliveryInk,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (session.items.isEmpty)
            const _InlineEmpty(message: 'No stock items found in this session.')
          else ...[
            for (final item in session.items) ...[
              _StockProductCard(item: item),
              const SizedBox(height: 10),
            ],
            const SizedBox(height: 10),
            _RemainingSummary(total: session.totalRemaining),
          ],
        ],
      ),
    );
  }
}

class _StockProductCard extends StatelessWidget {
  final _VehicleStockItem item;

  const _StockProductCard({required this.item});

  @override
  Widget build(BuildContext context) {
    final remainingColor = item.remaining <= 0
        ? AppColors.deliveryRed
        : AppColors.deliveryGreen;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.deliverySurfaceBorder),
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ProductImage(imageUrl: item.imageUrl),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.productName.isEmpty
                          ? 'Unnamed product'
                          : item.productName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.bodyStrong.copyWith(
                        color: AppColors.deliveryInk,
                      ),
                    ),
                    if (item.variantId.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Variant: ${item.variantId}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.smallStrong,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _QuantityBadge(
                label: 'Left',
                value: item.remaining,
                color: remainingColor,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _StockMetricChip(
                  label: 'Loaded',
                  value: item.loaded,
                  color: AppColors.deliveryBlue,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _StockMetricChip(
                  label: 'Delivered',
                  value: item.delivered,
                  color: AppColors.deliveryOrange,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _StockMetricChip(
                  label: 'Returned',
                  value: item.returned,
                  color: AppColors.deliveryViolet,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _QuantityBadge extends StatelessWidget {
  final String label;
  final double value;
  final Color color;

  const _QuantityBadge({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 56),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Column(
        children: [
          Text(
            _qty(value),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.importantNumber.copyWith(color: color),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.smallStrong.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

class _StockMetricChip extends StatelessWidget {
  final String label;
  final double value;
  final Color color;

  const _StockMetricChip({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F9FC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.deliverySurfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _qty(value),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.secondaryStrong.copyWith(color: color),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.smallStrong,
          ),
        ],
      ),
    );
  }
}

class _ProductImage extends StatelessWidget {
  final String imageUrl;

  const _ProductImage({required this.imageUrl});

  @override
  Widget build(BuildContext context) {
    final url = imageUrl.trim();
    final bytes = productImageBytes(url);
    const fallback = Icon(
      Icons.inventory_2_outlined,
      color: AppColors.deliveryGreen,
      size: 30,
    );
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        color: const Color(0xFFF7F9FC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E7F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: url.isEmpty
          ? fallback
          : bytes != null
          ? Image.memory(
              bytes,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => fallback,
            )
          : Image(image: appImage(url, headers: _productImageHeaders(url)),
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

Map<String, String>? _productImageHeaders(String imageUrl) {
  final imageUri = Uri.tryParse(imageUrl);
  final apiUri = Uri.tryParse(ApiConstants.baseUrl);
  final token = ApiService.accessToken?.trim() ?? '';
  if (imageUri == null ||
      apiUri == null ||
      token.isEmpty ||
      imageUri.scheme != apiUri.scheme ||
      imageUri.host != apiUri.host ||
      imageUri.port != apiUri.port) {
    return null;
  }
  return {
    ApiConstants.authorizationHeader: '${ApiConstants.bearerPrefix} $token',
  };
}

class _RemainingSummary extends StatelessWidget {
  final double total;

  const _RemainingSummary({required this.total});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF3FBF4),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFD8EEDD)),
      ),
      child: Row(
        children: [
          const _TintIcon(
            icon: Icons.inventory_2_outlined,
            color: Color(0xFF0D7A24),
            background: Color(0xFFE9F7EA),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Remaining Vehicle Stock',
                  style: AppTextStyles.bodyStrong.copyWith(
                    color: const Color(0xFF065F1B),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Total remaining units across all products',
                  style: AppTextStyles.fieldLabel.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                _qty(total),
                style: AppTextStyles.importantNumber.copyWith(
                  color: const Color(0xFF065F1B),
                ),
              ),
              Text(
                'Units',
                style: AppTextStyles.bodyStrong.copyWith(
                  color: const Color(0xFF065F1B),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String status;

  const _StatusPill(this.status);

  @override
  Widget build(BuildContext context) {
    final normalized = status.trim().toLowerCase();
    final active =
        normalized.isEmpty ||
        normalized == 'active' ||
        normalized == 'loaded' ||
        normalized == 'in_progress';
    final Color color = switch (normalized) {
      'draft' => const Color(0xFF64748B),
      'pending' => const Color(0xFFD97706),
      'confirmed' => const Color(0xFF0D8C28),
      _ => active ? const Color(0xFF0D8C28) : AppColors.textMuted,
    };
    final label = status.trim().isEmpty ? 'Active' : _titleCase(status);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppSizes.pillRadius),
        border: Border.all(color: color.withValues(alpha: 0.18)),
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

class _TintIcon extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color background;

  const _TintIcon({
    required this.icon,
    required this.color,
    required this.background,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.12)),
      ),
      child: Icon(icon, color: color, size: 22),
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState();

  @override
  Widget build(BuildContext context) {
    return const _SurfaceCard(child: AppPageSkeleton(rows: 5));
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final Future<void> Function() onRetry;

  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return _SurfaceCard(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 26),
        child: Column(
          children: [
            const Icon(
              Icons.error_outline_rounded,
              color: AppColors.deliveryRed,
              size: 34,
            ),
            const SizedBox(height: 8),
            const Text(
              'Vehicle stock could not load',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.deliveryInk,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              message,
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, color: AppColors.textMuted),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final bool isDelivery;

  const _EmptyState({required this.isDelivery});

  @override
  Widget build(BuildContext context) {
    return _SurfaceCard(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 34),
        child: Column(
          children: [
            const Icon(
              Icons.inventory_2_outlined,
              color: AppColors.textMuted,
              size: 36,
            ),
            const SizedBox(height: 10),
            Text(
              isDelivery
                  ? 'No active vehicle stock session'
                  : 'No vehicle stock sessions found',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.deliveryInk,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Loaded stock details will appear here.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineEmpty extends StatelessWidget {
  final String message;

  const _InlineEmpty({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F9FC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E7F0)),
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: AppColors.textMuted,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _SurfaceCard extends StatelessWidget {
  final Widget child;

  const _SurfaceCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.card),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
        border: Border.all(color: AppColors.deliverySurfaceBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _VehicleStockSession {
  final String id;
  final String partnerId;
  final String vehicleNumber;
  final String vehicleType;
  final String partnerName;
  final String status;

  /// `draft | pending | confirmed` from the server; empty on older backends.
  final String loadStatus;

  /// True when this run is still active from an earlier business day.
  final bool carriedOver;
  final DateTime? sessionDate;

  /// The server row, handed to the closing screen.
  final Map<String, dynamic> raw;
  final String approvalStatus;

  bool get isPendingApproval => approvalStatus == 'pending';
  final DateTime? startedAt;
  final DateTime? updatedAt;
  final List<_VehicleStockItem> items;
  final bool isCurrent;

  const _VehicleStockSession({
    required this.id,
    required this.partnerId,
    required this.vehicleNumber,
    required this.vehicleType,
    required this.partnerName,
    required this.status,
    required this.sessionDate,
    required this.startedAt,
    required this.updatedAt,
    required this.items,
    this.isCurrent = false,
    this.loadStatus = '',
    this.carriedOver = false,
    this.raw = const {},
    this.approvalStatus = '',
  });

  factory _VehicleStockSession.fromJson(
    Map<String, dynamic> json, {
    bool isCurrent = false,
    Map<String, String> productImages = const {},
  }) {
    final nested = _readMap(json, const [
      'session',
      'vehicle_stock',
      'vehicleStock',
    ]);
    final source = nested.isEmpty
        ? json
        : <String, dynamic>{...json, ...nested};
    final vehicle = _readMap(source, const ['vehicle']);
    final partner = _readMap(source, const [
      'delivery_partner',
      'deliveryPartner',
      'partner',
      'driver',
      'user',
    ]);
    final itemRows = _readList(source, const [
      'items',
      'stock_items',
      'stockItems',
      'loaded_items',
      'loadedItems',
      'products',
    ]);

    return _VehicleStockSession(
      id: _readString(source, const ['id', '_id', 'session_id', 'sessionId']),
      partnerId: _firstNonEmpty([
        _readString(source, const [
          'delivery_partner_id',
          'deliveryPartnerId',
          'partner_id',
          'partnerId',
          'driver_id',
          'driverId',
        ]),
        _readString(partner, const ['id', '_id']),
      ]),
      vehicleNumber: _firstNonEmpty([
        _readString(source, const ['vehicle_number', 'vehicleNumber']),
        _readString(vehicle, const [
          'number',
          'vehicle_number',
          'vehicleNumber',
        ]),
      ]),
      vehicleType: _firstNonEmpty([
        _readString(source, const ['vehicle_type', 'vehicleType']),
        _readString(vehicle, const ['type', 'model', 'vehicle_type']),
      ]),
      partnerName: _firstNonEmpty([
        _readString(source, const [
          'delivery_partner_name',
          'deliveryPartnerName',
          'driver_name',
          'driverName',
        ]),
        _readString(partner, const ['name', 'full_name', 'fullName']),
      ]),
      status: _readString(source, const [
        'status',
        'session_status',
        'sessionStatus',
      ]),
      sessionDate: _parseDateTime(
        _readString(source, const [
          'session_date',
          'sessionDate',
          'date',
          'loading_date',
          'loadingDate',
        ]),
      ),
      startedAt: _parseDateTime(
        _readString(source, const [
          'session_started',
          'sessionStarted',
          'started_at',
          'startedAt',
          'created_at',
          'createdAt',
        ]),
      ),
      updatedAt: _parseDateTime(
        _readString(source, const [
          'last_updated',
          'lastUpdated',
          'updated_at',
          'updatedAt',
        ]),
      ),
      items: itemRows
          .map((item) => _VehicleStockItem.fromJson(item, productImages))
          .toList(),
      isCurrent: isCurrent,
      loadStatus: _readString(source, const [
        'load_status',
        'loadStatus',
      ]).toLowerCase(),
      carriedOver:
          source['carried_over'] == true || source['carriedOver'] == true,
      raw: source,
      approvalStatus: closureApprovalStatus(source),
    );
  }

  double get totalLoaded => items.fold(0, (sum, item) => sum + item.loaded);
  double get totalDelivered =>
      items.fold(0, (sum, item) => sum + item.delivered);
  double get totalReturned => items.fold(0, (sum, item) => sum + item.returned);
  double get totalRemaining =>
      items.fold(0, (sum, item) => sum + item.remaining);
}

class _VehicleStockItem {
  final String productName;
  final String variantId;
  final double loaded;
  final double delivered;
  final double returned;
  final double remaining;
  final String imageUrl;

  const _VehicleStockItem({
    required this.productName,
    required this.variantId,
    required this.loaded,
    required this.delivered,
    required this.returned,
    required this.remaining,
    required this.imageUrl,
  });

  factory _VehicleStockItem.fromJson(
    Map<String, dynamic> json,
    Map<String, String> productImages,
  ) {
    final product = _readMap(json, const ['product']);
    final productId = _firstNonEmpty([
      _readString(json, const ['product_id', 'productId']),
      _readString(product, const ['id', '_id', 'product_id', 'productId']),
    ]);
    final productName = _firstNonEmpty([
      _readString(json, const ['product_name', 'productName', 'name']),
      _readString(product, const ['name', 'product_name', 'productName']),
    ]);
    final loaded = _readDouble(json, const [
      'loaded_quantity',
      'loadedQuantity',
      'loaded_qty',
      'loaded',
      'quantity',
    ]);
    final delivered = _readDouble(json, const [
      'delivered_quantity',
      'deliveredQuantity',
      'delivered_qty',
      'delivered',
    ]);
    final returned = _readDouble(json, const [
      'returned_quantity',
      'returnedQuantity',
      'returned_qty',
      'returned',
    ]);
    final explicitRemaining = _readNullableDouble(json, const [
      'remaining_quantity',
      'remainingQuantity',
      'remaining_qty',
      'remaining',
      'current_quantity',
      'currentQuantity',
    ]);

    return _VehicleStockItem(
      productName: productName,
      variantId: _firstNonEmpty([
        _readString(json, const ['variant_id', 'variantId', 'variant']),
        _readString(product, const ['variant_id', 'variantId']),
      ]),
      loaded: loaded,
      delivered: delivered,
      returned: returned,
      remaining: explicitRemaining ?? (loaded - delivered - returned),
      imageUrl:
          productImageUrlFromJson(json) ??
          productImages['id:$productId'] ??
          productImages['name:${productName.toLowerCase()}'] ??
          '',
    );
  }
}

Map<String, String> _productImageLookup(List<Map<String, dynamic>> products) {
  final result = <String, String>{};
  for (final row in products) {
    final product = _readMap(row, const ['product']);
    final source = product.isEmpty
        ? row
        : <String, dynamic>{...row, ...product};
    final imageUrl = productImageUrlFromJson(source);
    if (imageUrl == null || imageUrl.isEmpty) continue;
    final id = _readString(source, const [
      'id',
      '_id',
      'product_id',
      'productId',
    ]);
    final name = _readString(source, const [
      'name',
      'product_name',
      'productName',
      'title',
    ]).toLowerCase();
    if (id.isNotEmpty) result['id:$id'] = imageUrl;
    if (name.isNotEmpty) result['name:$name'] = imageUrl;
  }
  return result;
}

class _VehicleStockException implements Exception {
  final String message;

  const _VehicleStockException(this.message);

  @override
  String toString() => message;
}

Map<String, dynamic> _readMap(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is Map<String, dynamic>) return value;
  }
  return const {};
}

List<Map<String, dynamic>> _readList(
  Map<String, dynamic> json,
  List<String> keys,
) {
  for (final key in keys) {
    final value = json[key];
    if (value is List) return value.whereType<Map<String, dynamic>>().toList();
  }
  return const [];
}

String _readString(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value == null) continue;
    final text = value.toString().trim();
    if (text.isNotEmpty) return text;
  }
  return '';
}

String _firstNonEmpty(List<String> values) {
  for (final value in values) {
    final text = value.trim();
    if (text.isNotEmpty) return text;
  }
  return '';
}

double _readDouble(Map<String, dynamic> json, List<String> keys) {
  return _readNullableDouble(json, keys) ?? 0;
}

double? _readNullableDouble(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is num) return value.toDouble();
    if (value is String) {
      final parsed = double.tryParse(value.replaceAll(',', '').trim());
      if (parsed != null) return parsed;
    }
  }
  return null;
}

DateTime? _parseDateTime(String value) {
  final text = value.trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text);
}

String _formatDate(DateTime? value) {
  if (value == null) return '-';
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
  final local = value.toLocal();
  return '${local.day.toString().padLeft(2, '0')} ${months[local.month - 1]} ${local.year}';
}

String _formatDateTime(DateTime? value) {
  if (value == null) return '-';
  return '${_formatDate(value)}, ${_formatTime(value)}';
}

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

String _qty(double value) {
  if (value == value.roundToDouble()) return value.round().toString();
  return value.toStringAsFixed(1);
}

String _titleCase(String value) {
  return value
      .replaceAll('_', ' ')
      .split(' ')
      .where((part) => part.trim().isNotEmpty)
      .map((part) {
        final text = part.trim().toLowerCase();
        return '${text[0].toUpperCase()}${text.substring(1)}';
      })
      .join(' ');
}

DateTime _sessionTime(_VehicleStockSession session) {
  return session.sessionDate ??
      session.startedAt ??
      session.updatedAt ??
      DateTime.fromMillisecondsSinceEpoch(0);
}

String _normalizedStatus(String value) {
  return value.trim().toLowerCase().replaceAll(' ', '_');
}

bool _isActiveStockStatus(String value) {
  return const {
    'active',
    'open',
    'in_progress',
    'loaded',
    'confirmed',
    'pending',
  }.contains(_normalizedStatus(value));
}

/// A loading session only counts as "today's" when it belongs to today, or it
/// is an older, still-open session that has stock left to carry forward.
/// Future-dated sessions and fully delivered/closed past sessions are stale
/// and must show as Draft (0 / 0 / 0) instead of old numbers.
/// An open or unapproved load from before today.
bool _needsClosing(_VehicleStockSession session) {
  if (session.isPendingApproval) return true;
  if (_stockStatusGroup(session.status) == 'Closed') return false;
  final date = (session.sessionDate ?? session.startedAt)?.toLocal();
  if (date == null) return false;
  final now = DateTime.now();
  return date.isBefore(DateTime(now.year, now.month, now.day));
}

bool _isTodaysLoading(_VehicleStockSession session) {
  if (_stockStatusGroup(session.status) == 'Closed') return false;
  final date = session.sessionDate ?? session.startedAt;
  if (date == null) return true;
  final local = date.toLocal();
  final now = DateTime.now();
  final day = DateTime(local.year, local.month, local.day);
  final today = DateTime(now.year, now.month, now.day);
  if (day.isAfter(today)) return false;
  if (day.isAtSameMomentAs(today)) return true;
  return session.totalRemaining > 0;
}

String _stockStatusGroup(String value) {
  final normalized = _normalizedStatus(value);
  if (_isActiveStockStatus(normalized)) return 'Active';
  if (const {
    'closed',
    'completed',
    'reconciled',
    'returned',
  }.contains(normalized)) {
    return 'Closed';
  }
  return _titleCase(value);
}

String _cleanError(Object? error) {
  final text = error?.toString().trim() ?? '';
  if (text.isEmpty) return 'Something went wrong.';
  return text.replaceFirst('ApiException: ', '');
}
