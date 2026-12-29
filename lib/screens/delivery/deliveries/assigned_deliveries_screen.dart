import '../../../widgets/app_image.dart';
import '../../../widgets/live_screen.dart';
import '../../../models/list_pagination.dart';
import '../../../widgets/list_pagination_bar.dart';

import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../widgets/app_skeleton.dart';

import 'package:url_launcher/url_launcher.dart';

import '../../../constants/app_colors.dart';
import '../../../core/theme/app_sizes.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../models/delivery_schedule.dart';
import '../../../providers/api_provider.dart';
import '../../../routes/app_router.dart';
import '../../../services/api_service.dart';
import '../../../utils/product_image_url.dart';
import '../../../widgets/delivery/delivery_bottom_navigation.dart';
import '../../../widgets/delivery/delivery_partner_sidebar.dart';
import '../../../widgets/delivery/delivery_top_bar.dart';
import '../../../widgets/sales_manager/sales_manager_shared_shell.dart';

class AssignedDeliveriesScreen extends StatefulWidget {
  final bool active;
  final bool insideShell;
  const AssignedDeliveriesScreen({
    super.key,
    this.active = true,
    this.insideShell = false,
  });

  @override
  State<AssignedDeliveriesScreen> createState() =>
      _AssignedDeliveriesScreenState();
}

class _AssignedDeliveriesScreenState extends State<AssignedDeliveriesScreen>
    with LiveScreen {
  @override
  bool get visible =>
      widget.active &&
      !_isLoading &&
      !_isLoadingMore &&
      _busyDeliveryIds.isEmpty;
  @override
  Future<void> reloadVisible() => _loadDeliveries();
  @override
  void didUpdateWidget(covariant AssignedDeliveriesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || !widget.active) return;
        try {
          if (!_isLoading) await _loadDeliveries();
        } catch (_) {
          /* The screen presents the request error. */
        }
      });
    }
  }

  final _pagination = ListPagination();
  final _tabPaginations = <String, ListPagination>{};
  int _listRequest = 0;

  ListPagination _paginationFor(String tab) =>
      _tabPaginations.putIfAbsent(tab, ListPagination.new);

  ListPagination get _activePagination => _paginationFor(_statusFilter);

  void _changeListPage() => setState(() {});

  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _busyDeliveryIds = <String>{};
  List<_AssignedDelivery> _deliveries = const [];
  bool _isLoading = true;
  // More pages or photos are still coming.
  bool _isLoadingMore = false;
  // _deliveries holds every page, so it is safe to keep on screen.
  bool _hasFullList = false;
  bool _didStartLoad = false;
  String? _error;
  String _statusFilter = 'all';
  _DeliverySort _sort = _DeliverySort.scheduledDate;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() => setState(() {}));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didStartLoad) {
      _didStartLoad = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadDeliveries();
      });
    }
  }

  @override
  void dispose() {
    _pagination.dispose();
    for (final p in _tabPaginations.values) {
      p.dispose();
    }
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadDeliveries() async {
    final listRequest = ++_listRequest;
    setState(() {
      // A reload keeps the list on screen; the spinner is for the first load.
      _isLoading = !_hasFullList;
      _isLoadingMore = true;
      _error = null;
    });

    try {
      final provider = ApiProviderScope.of(context);
      final cachedId = provider.currentUser?.id?.trim();
      final deliveryPartnerId = (cachedId != null && cachedId.isNotEmpty)
          ? cachedId
          : (await provider.fetchAuthMe())?.user?.id?.trim();

      if (deliveryPartnerId == null || deliveryPartnerId.isEmpty) {
        throw const _DeliveryListException('Delivery partner id is missing.');
      }

      if (!_hasFullList) {
        // Show what was saved on this device while asking the server.
        final saved = await ApiService.peek(() async {
          final page = ListPagination()..pageSize = 100;
          try {
            final rows = await provider.fetchDeliveryPartnerDeliveries(
              pagination: page,
              deliveryPartnerId: deliveryPartnerId,
            );
            return rows.length >= page.total ? rows : null;
          } finally {
            page.dispose();
          }
        });
        if (!mounted || listRequest != _listRequest) return;
        if (saved != null && saved.isNotEmpty) {
          setState(() {
            _deliveries = saved.map(_AssignedDelivery.fromJson).toList();
            _hasFullList = true;
            _isLoading = false;
          });
        }
      }

      // Backend caps page_size at 100; fetch all pages to get every delivery.
      final fetchPagination = ListPagination()..pageSize = 100;
      final allRows = <Map<String, dynamic>>[];
      try {
        do {
          final rows = await provider.fetchDeliveryPartnerDeliveries(
            pagination: fetchPagination,
            deliveryPartnerId: deliveryPartnerId,
          );
          if (!mounted || listRequest != _listRequest) return;
          if (rows.isEmpty && allRows.length < fetchPagination.total)
            throw const _DeliveryListException(
              'Incomplete deliveries. Refresh the list.',
            );
          allRows.addAll(rows);
          fetchPagination.page += 1;
          // First load: show each page as it arrives.
          if (!_hasFullList && allRows.length < fetchPagination.total) {
            setState(() {
              _deliveries = allRows.map(_AssignedDelivery.fromJson).toList();
              _isLoading = false;
            });
          }
        } while (allRows.length < fetchPagination.total &&
            fetchPagination.total > 0);
      } finally {
        fetchPagination.dispose();
      }

      final rows = allRows;
      var deliveries = rows.map(_AssignedDelivery.fromJson).toList();
      // Keep photos already found, so a reload does not flash initials.
      final knownPhotos = {
        for (final d in _deliveries) d.id: d.customerProfileImageUrl,
      };
      setState(() {
        _deliveries = [
          for (final d in deliveries)
            d.customerProfileImageUrl.isEmpty &&
                    (knownPhotos[d.id] ?? '').isNotEmpty
                ? d.copyWith(customerProfileImageUrl: knownPhotos[d.id])
                : d,
        ];
        _hasFullList = true;
        _isLoading = false;
      });
      deliveries = await _hydrateDeliveryCustomerPhotos(
        provider: provider,
        deliveryPartnerId: deliveryPartnerId,
        deliveries: _deliveries,
      );
      if (!mounted || listRequest != _listRequest) return;
      setState(() {
        _deliveries = deliveries;
        _isLoadingMore = false;
      });
    } catch (error) {
      if (!mounted || listRequest != _listRequest) return;
      setState(() {
        _isLoading = false;
        _isLoadingMore = false;
        if (!_hasFullList) {
          _deliveries = const [];
          _error = _cleanError(error);
        }
      });
      if (_hasFullList) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Could not refresh. Showing saved data.'),
            ),
          );
      }
    }
  }

  Future<List<_AssignedDelivery>> _hydrateDeliveryCustomerPhotos({
    required ApiProvider provider,
    required String deliveryPartnerId,
    required List<_AssignedDelivery> deliveries,
  }) async {
    if (deliveries.every(
      (delivery) => delivery.customerProfileImageUrl.isNotEmpty,
    )) {
      return deliveries;
    }

    final List<Map<String, dynamic>> orders;
    try {
      orders = await provider.fetchOrders(
        assignedDeliveryPartnerId: deliveryPartnerId,
      );
    } catch (_) {
      return deliveries;
    }
    final photosByOrderNumber = <String, String>{};
    final photosByCustomerName = <String, String>{};

    for (final order in orders) {
      final nestedOrder = _readMap(order, const [
        'order',
        'order_details',
        'orderDetails',
      ]);
      final orderMap = <String, dynamic>{...order};
      if (nestedOrder != null && nestedOrder.isNotEmpty) {
        orderMap.addAll(nestedOrder);
      }
      final customer = _readMap(orderMap, const [
        'customer',
        'customer_details',
        'customerDetails',
      ]);
      final photoUrl = _customerPhotoUrlFromMaps(orderMap, customer);
      if (photoUrl.isEmpty) continue;

      final orderNumber = _readString(orderMap, const [
        'orderNumber',
        'order_number',
        'orderNo',
        'number',
        'sales_order_number',
      ]);
      if (orderNumber != null && orderNumber.isNotEmpty) {
        photosByOrderNumber[orderNumber.toLowerCase()] = photoUrl;
      }

      final customerName = _firstNonEmpty([
        _readString(orderMap, const ['customerName', 'customer_name']),
        _readString(customer, const [
          'business_name',
          'businessName',
          'name',
          'full_name',
          'fullName',
        ]),
      ]);
      if (customerName.isNotEmpty) {
        photosByCustomerName[customerName.toLowerCase()] = photoUrl;
      }
    }

    return deliveries.map((delivery) {
      if (delivery.customerProfileImageUrl.isNotEmpty) return delivery;
      final photoUrl =
          photosByOrderNumber[delivery.orderNumber.toLowerCase()] ??
          photosByCustomerName[delivery.customerName.toLowerCase()] ??
          '';
      if (photoUrl.isEmpty) return delivery;
      return delivery.copyWith(customerProfileImageUrl: photoUrl);
    }).toList();
  }

  Future<void> _accept(_AssignedDelivery delivery) async {
    if (_busyDeliveryIds.contains(delivery.id)) return;
    setState(() => _busyDeliveryIds.add(delivery.id));

    try {
      final provider = ApiProviderScope.of(context);
      final updated = await provider.acceptDelivery(delivery.id);
      final nextDelivery = _AssignedDelivery.fromJson(updated);
      if (!mounted) return;
      setState(() {
        _deliveries = _deliveries
            .map((item) => item.id == delivery.id ? nextDelivery : item)
            .toList();
      });
      _showSnack(
        title: 'Delivery accepted',
        message: '${delivery.orderNumber} is ready to load.',
        isError: false,
      );
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        title: 'Unable to accept',
        message: _cleanError(error),
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _busyDeliveryIds.remove(delivery.id));
      }
    }
  }

  Future<void> _runDeliveryAction({
    required _AssignedDelivery delivery,
    required Future<bool> Function(ApiProvider provider) perform,
    required String successTitle,
    required String successMessage,
  }) async {
    if (_busyDeliveryIds.contains(delivery.id)) return;
    setState(() => _busyDeliveryIds.add(delivery.id));

    try {
      final provider = ApiProviderScope.of(context);
      final changed = await perform(provider);
      if (!changed || !mounted) return;
      await _loadDeliveries();
      if (!mounted) return;
      _showSnack(title: successTitle, message: successMessage, isError: false);
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        title: 'Unable to update delivery',
        message: _cleanError(error),
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _busyDeliveryIds.remove(delivery.id));
      }
    }
  }

  Future<bool> _confirmAction(String title, String message) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _prepareDelivery(_AssignedDelivery delivery) {
    return _runDeliveryAction(
      delivery: delivery,
      perform: (provider) async {
        final detail = await provider.fetchDeliveryById(delivery.id);
        if (!mounted) return false;
        final remaining = detail.items
            .where((item) => item.planned > item.picked)
            .toList();
        if (remaining.any((item) => item.id.isEmpty)) {
          throw const _DeliveryListException(
            'Delivery items are missing IDs. Please refresh and retry.',
          );
        }
        final confirmed = await _confirmAction(
          'Prepare Delivery',
          remaining.isEmpty
              ? 'All items are picked. Mark this delivery ready for loading?'
              : 'Confirm that the remaining planned items have been picked. This will record their quantities and mark the delivery ready for loading.',
        );
        if (!confirmed) return false;
        if (remaining.isNotEmpty) {
          await provider.pickDelivery(
            deliveryId: delivery.id,
            items: [
              for (final item in remaining)
                {
                  'delivery_item_id': item.id,
                  'picked_quantity': item.planned - item.picked,
                },
            ],
          );
        }
        await provider.markDeliveryReady(delivery.id);
        return true;
      },
      successTitle: 'Delivery ready',
      successMessage: '${delivery.orderNumber} is ready to load.',
    );
  }

  Future<void> _loadVehicle(_AssignedDelivery delivery) {
    return _runDeliveryAction(
      delivery: delivery,
      perform: (provider) async {
        final confirmed = await _confirmAction(
          'Load Vehicle',
          'Confirm that the planned goods are on the vehicle. This will load stock out of the warehouse without starting the trip.',
        );
        if (!confirmed) return false;
        await provider.loadDelivery(delivery.id);
        return true;
      },
      successTitle: 'Vehicle loaded',
      successMessage: 'Start delivery when you leave for the customer.',
    );
  }

  Future<void> _startDelivery(_AssignedDelivery delivery) {
    return _runDeliveryAction(
      delivery: delivery,
      perform: (provider) async {
        await provider.dispatchDelivery(delivery.id);
        return true;
      },
      successTitle: 'Delivery started',
      successMessage: '${delivery.orderNumber} is now in transit.',
    );
  }

  void _markDelivered(_AssignedDelivery delivery) => _viewDetails(delivery);

  Future<void> _callCustomer(_AssignedDelivery delivery) async {
    final phone = delivery.customerPhone.trim();
    if (phone.isEmpty) {
      _showSnack(
        title: 'Phone unavailable',
        message: 'Customer phone number is missing for this delivery.',
        isError: true,
      );
      return;
    }

    final uri = Uri(scheme: 'tel', path: phone);
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      _showSnack(
        title: 'Unable to call',
        message: 'Could not open the phone dialer.',
        isError: true,
      );
    }
  }

  Future<void> _navigateToCustomer(_AssignedDelivery delivery) async {
    final uri = delivery.directionsUri;
    if (uri == null) {
      _showSnack(
        title: 'Location unavailable',
        message: 'Customer location is missing for this delivery.',
        isError: true,
      );
      return;
    }

    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      _showSnack(
        title: 'Unable to open maps',
        message: 'Could not open navigation for this delivery.',
        isError: true,
      );
    }
  }

  Future<void> _reject(_AssignedDelivery delivery) async {
    final reasonController = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return _RejectDeliverySheet(
          delivery: delivery,
          controller: reasonController,
          formKey: formKey,
        );
      },
    );

    if (confirmed != true) {
      reasonController.dispose();
      return;
    }

    final reason = reasonController.text.trim();
    reasonController.dispose();
    if (reason.isEmpty) {
      _showSnack(
        title: 'Reason required',
        message: 'Enter a reason for rejecting this delivery.',
        isError: true,
      );
      return;
    }
    if (!mounted) return;

    setState(() => _busyDeliveryIds.add(delivery.id));
    try {
      final provider = ApiProviderScope.of(context);
      await provider.rejectDelivery(deliveryId: delivery.id, reason: reason);
      if (!mounted) return;
      setState(() {
        _deliveries = _deliveries
            .where((item) => item.id != delivery.id)
            .toList();
      });
      _showSnack(
        title: 'Delivery rejected',
        message: 'The admin has been notified to reassign this delivery.',
        isError: false,
      );
    } catch (error) {
      if (!mounted) return;
      _showSnack(
        title: 'Unable to reject',
        message: _cleanError(error),
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _busyDeliveryIds.remove(delivery.id));
      }
    }
  }

  Future<void> _viewDetails(_AssignedDelivery delivery) async {
    await Navigator.of(
      context,
    ).pushNamed(AppRoutes.deliveryDetail(delivery.id));
    if (mounted) await _loadDeliveries();
  }

  void _showSnack({
    required String title,
    required String message,
    required bool isError,
  }) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: isError
              ? AppColors.deliveryRed
              : AppColors.deliveryGreen,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppTextStyles.bodyStrong),
              const SizedBox(height: 2),
              Text(message),
            ],
          ),
        ),
      );
  }

  List<_AssignedDelivery> get _visibleDeliveries {
    final query = _searchController.text.trim().toLowerCase();
    final filtered = _deliveries.where((delivery) {
      final matchesStatus =
          _statusFilter == 'all' || delivery.status == _statusFilter;
      if (!matchesStatus) return false;
      if (query.isEmpty) return true;
      return delivery.orderNumber.toLowerCase().contains(query) ||
          delivery.deliveryNumber.toLowerCase().contains(query) ||
          delivery.customerName.toLowerCase().contains(query) ||
          delivery.statusLabel.toLowerCase().contains(query);
    }).toList();

    filtered.sort((a, b) {
      return switch (_sort) {
        _DeliverySort.scheduledDate => a.scheduledDateSort.compareTo(
          b.scheduledDateSort,
        ),
        _DeliverySort.amountDue => b.amountDue.compareTo(a.amountDue),
        _DeliverySort.status => a.statusLabel.compareTo(b.statusLabel),
      };
    });
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    _pagination.filters = {'search': _searchController.text};
    if (_pagination.observe(_searchController.text)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadDeliveries();
      });
    }

    final useSalesManagerShell = isSalesManagerSession(context);
    final allFilteredDeliveries = _visibleDeliveries;
    final visibleDeliveries = _activePagination.local(allFilteredDeliveries);

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: const Color(0xFFF7F9FC),
      drawer: useSalesManagerShell
          ? buildSalesManagerDrawer(context: context, currentPage: 'Deliveries')
          : const DeliveryPartnerSidebar(
              currentRoute: AppRoutes.deliveryDeliveries,
            ),
      bottomNavigationBar: (useSalesManagerShell || widget.insideShell)
          ? null
          : DeliveryBottomNavigation(
              currentIndex: 1,
              onCollectionCreated: _loadDeliveries,
            ),
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: AppColors.deliveryGreen,
          onRefresh: _loadDeliveries,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            slivers: [
              SliverToBoxAdapter(
                child: DeliveryTopBar(
                  title: 'Assigned Deliveries',
                  subtitle: 'View and manage assigned deliveries',
                  leadingIcon: Icons.menu_rounded,
                  onLeadingTap: () => _scaffoldKey.currentState?.openDrawer(),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                sliver: SliverToBoxAdapter(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 820),
                      child: Column(
                        children: [
                          _SearchAndFilterBar(
                            controller: _searchController,
                            statusFilter: _statusFilter,
                            onStatusChanged: (value) {
                              setState(() {
                                _statusFilter = value;
                                _paginationFor(value).reset();
                              });
                            },
                          ),
                          const SizedBox(height: 10),
                          _SummaryCard(
                            total: _deliveries.length,
                            sort: _sort,
                            onSortChanged: (value) {
                              setState(() => _sort = value);
                            },
                          ),
                          const SizedBox(height: AppSpacing.md),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (_isLoading)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: _LoadingState(),
                )
              else if (_error != null)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _ErrorState(
                    message: _error!,
                    onRetry: _loadDeliveries,
                  ),
                )
              else if (visibleDeliveries.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _EmptyState(
                    hasFilters:
                        _searchController.text.trim().isNotEmpty ||
                        _statusFilter != 'all',
                    onReset: () {
                      _searchController.clear();
                      setState(() => _statusFilter = 'all');
                    },
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
                  sliver: SliverList.separated(
                    itemCount: visibleDeliveries.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final delivery = visibleDeliveries[index];
                      return Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 820),
                          child: _DeliveryCard(
                            delivery: delivery,
                            isBusy: _busyDeliveryIds.contains(delivery.id),
                            onAccept: delivery.canRespond
                                ? () => _accept(delivery)
                                : null,
                            onReject: delivery.canRespond
                                ? () => _reject(delivery)
                                : null,
                            onPrepareDelivery: delivery.canPrepareDelivery
                                ? () => _prepareDelivery(delivery)
                                : null,
                            onLoadDelivery: delivery.canStartDelivery
                                ? () => _startDelivery(delivery)
                                : delivery.canLoadDelivery
                                ? () => _loadVehicle(delivery)
                                : null,
                            onMarkDelivered: delivery.canMarkDelivered
                                ? () => _markDelivered(delivery)
                                : null,
                            onCallCustomer: delivery.canContactCustomer
                                ? () => _callCustomer(delivery)
                                : null,
                            onNavigateCustomer: delivery.canContactCustomer
                                ? () => _navigateToCustomer(delivery)
                                : null,
                            onViewDetails: () => _viewDetails(delivery),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              SliverToBoxAdapter(
                child: ListPaginationBar(
                  pagination: _activePagination,
                  loading: _isLoading,
                  onChanged: _changeListPage,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchAndFilterBar extends StatelessWidget {
  final TextEditingController controller;
  final String statusFilter;
  final ValueChanged<String> onStatusChanged;

  const _SearchAndFilterBar({
    required this.controller,
    required this.statusFilter,
    required this.onStatusChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SizedBox(
          height: 40,
          child: TextField(
            controller: controller,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              filled: true,
              fillColor: AppColors.surface,
              hintText: 'Search by order, customer or status...',
              hintStyle: AppTextStyles.inputHint,
              prefixIcon: const Icon(
                Icons.search_rounded,
                color: AppColors.textSecondary,
                size: 18,
              ),
              suffixIcon: controller.text.trim().isEmpty
                  ? null
                  : IconButton(
                      onPressed: controller.clear,
                      icon: const Icon(Icons.close_rounded),
                    ),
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
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: AppColors.deliveryGreen),
              ),
              contentPadding: const EdgeInsets.symmetric(
                vertical: AppSpacing.md,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            final scale = (constraints.maxWidth / 390)
                .clamp(0.82, 1.0)
                .toDouble();
            final gap = 6.0 * scale;
            final tabHeight = 44.0 * scale;

            return SizedBox(
              height: tabHeight,
              child: Row(
                children: [
                  for (
                    var index = 0;
                    index < _statusFilterTabs.length;
                    index++
                  ) ...[
                    if (index > 0) SizedBox(width: gap),
                    Expanded(
                      child: _FilterTab(
                        tab: _statusFilterTabs[index],
                        selected:
                            _statusFilterTabs[index].value == statusFilter,
                        scale: scale,
                        onTap: () =>
                            onStatusChanged(_statusFilterTabs[index].value),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _FilterTab extends StatelessWidget {
  final _StatusFilterInfo tab;
  final bool selected;
  final double scale;
  final VoidCallback onTap;

  const _FilterTab({
    required this.tab,
    required this.selected,
    required this.scale,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        alignment: Alignment.center,
        constraints: BoxConstraints(minHeight: 40 * scale),
        padding: EdgeInsets.symmetric(horizontal: 5 * scale),
        decoration: BoxDecoration(
          color: selected ? AppColors.deliveryGreen : AppColors.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? AppColors.deliveryGreen
                : AppColors.deliverySurfaceBorder,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: AppColors.deliveryGreen.withValues(alpha: 0.18),
                    blurRadius: 10,
                    offset: const Offset(0, 5),
                  ),
                ]
              : null,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            tab.label,
            maxLines: 1,
            softWrap: false,
            style: AppTextStyles.smallStrong.copyWith(
              color: selected ? AppColors.surface : AppColors.textSecondary,
              fontSize: 12 * scale,
              height: 1.05,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final int total;
  final _DeliverySort sort;
  final ValueChanged<_DeliverySort> onSortChanged;

  const _SummaryCard({
    required this.total,
    required this.sort,
    required this.onSortChanged,
  });

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 420;

    return Container(
      padding: EdgeInsets.all(compact ? 10 : 12),
      decoration: _surfaceDecoration(radius: 10),
      child: Row(
        children: [
          Container(
            width: compact ? 34 : 38,
            height: compact ? 34 : 38,
            decoration: BoxDecoration(
              color: const Color(0xFFE5F6E7),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.inventory_2_outlined,
              color: AppColors.deliveryGreen,
              size: compact ? 18 : 21,
            ),
          ),
          SizedBox(width: compact ? 8 : 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'My Deliveries',
                  style:
                      (compact
                              ? AppTextStyles.bodyStrong
                              : AppTextStyles.cardTitle)
                          .copyWith(color: AppColors.deliveryInk, height: 1.15),
                ),
                const SizedBox(height: 4),
                Text(
                  '$total Deliveries',
                  style: AppTextStyles.smallStrong.copyWith(
                    color: const Color(0xFF4F5870),
                  ),
                ),
              ],
            ),
          ),
          PopupMenuButton<_DeliverySort>(
            initialValue: sort,
            onSelected: onSortChanged,
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: _DeliverySort.scheduledDate,
                child: Text('Scheduled Date'),
              ),
              PopupMenuItem(
                value: _DeliverySort.amountDue,
                child: Text('Amount Due'),
              ),
              PopupMenuItem(value: _DeliverySort.status, child: Text('Status')),
            ],
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  compact ? sort.shortLabel : 'Sort by: ${sort.label}',
                  style: AppTextStyles.smallStrong.copyWith(
                    color: const Color(0xFF31394D),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                const Icon(Icons.expand_more_rounded, size: 18),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DeliveryCard extends StatelessWidget {
  final _AssignedDelivery delivery;
  final bool isBusy;
  final bool showActions;
  final VoidCallback? onAccept;
  final VoidCallback? onReject;
  final VoidCallback? onPrepareDelivery;
  final VoidCallback? onLoadDelivery;
  final VoidCallback? onMarkDelivered;
  final VoidCallback? onCallCustomer;
  final VoidCallback? onNavigateCustomer;
  final VoidCallback onViewDetails;

  const _DeliveryCard({
    required this.delivery,
    required this.isBusy,
    this.showActions = true,
    required this.onAccept,
    required this.onReject,
    required this.onPrepareDelivery,
    required this.onLoadDelivery,
    required this.onMarkDelivered,
    required this.onCallCustomer,
    required this.onNavigateCustomer,
    required this.onViewDetails,
  });

  @override
  Widget build(BuildContext context) {
    final statusTone = _StatusTone.forStatus(
      delivery.canStartDelivery
          ? 'loaded'
          : delivery.canLoadDelivery
          ? 'ready'
          : delivery.status,
    );
    final compact = MediaQuery.sizeOf(context).width < 360;
    final action = showActions
        ? _DeliveryCardAction.forDelivery(
            delivery,
            onAccept: onAccept,
            onPrepareDelivery: onPrepareDelivery,
            onLoadDelivery: onLoadDelivery,
            onMarkDelivered: onMarkDelivered,
          )
        : null;

    return InkWell(
      onTap: onViewDetails,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        clipBehavior: Clip.antiAlias,
        decoration: _surfaceDecoration(radius: 12),
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: ColoredBox(
                color: statusTone.foreground,
                child: const SizedBox(width: 3),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 10 : 12,
                10,
                compact ? 10 : 12,
                9,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _CustomerAvatar(
                        imageUrl: delivery.customerProfileImageUrl,
                        fallbackIcon: delivery.canLoadDelivery
                            ? Icons.local_shipping_outlined
                            : Icons.person_outline_rounded,
                        foreground: statusTone.foreground,
                        background: statusTone.background,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    delivery.orderNumber,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.secondaryStrong
                                        .copyWith(color: AppColors.deliveryInk),
                                  ),
                                ),
                                const SizedBox(width: 5),
                                _StatusPill(
                                  delivery: delivery,
                                  tone: statusTone,
                                  compact: compact,
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                const Icon(
                                  Icons.calendar_today_outlined,
                                  color: AppColors.textMuted,
                                  size: 11,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    delivery.formattedDate,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.small.copyWith(
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 7),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      _DeliveryCardLabel(
                                        'Customer',
                                        compact: compact,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        delivery.customerName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyles.smallStrong
                                            .copyWith(
                                              color: AppColors.deliveryInk,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  width: 1,
                                  height: 25,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                  ),
                                  color: const Color(0xFFE2E7F0),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      _DeliveryCardLabel(
                                        'Payment',
                                        compact: compact,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        delivery.paymentLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyles.smallStrong
                                            .copyWith(
                                              color: AppColors.deliveryInk,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  color: AppColors.deliveryInk,
                                  size: 17,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        // Scales down so both amounts stay readable beside the
                        // action buttons on narrow phones.
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            children: [
                              Text(
                                delivery.formattedCardAmount,
                                style: AppTextStyles.importantNumber.copyWith(
                                  color: AppColors.deliveryGreen,
                                  height: 1,
                                ),
                              ),
                              if (delivery.formattedPendingAmount != null) ...[
                                const SizedBox(width: 12),
                                Text(
                                  delivery.formattedPendingAmount!,
                                  style: AppTextStyles.importantNumber.copyWith(
                                    color: AppColors.deliveryRed,
                                    height: 1,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (action != null) const SizedBox(width: 8),
                      if (action != null)
                        _DeliveryCardActions(
                          primaryAction: action,
                          busy: isBusy,
                          compact: compact,
                          onCallCustomer: delivery.canContactCustomer
                              ? onCallCustomer
                              : null,
                          onNavigateCustomer: delivery.canContactCustomer
                              ? onNavigateCustomer
                              : null,
                        ),
                    ],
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

class _DeliveryCardActions extends StatelessWidget {
  final _DeliveryCardAction primaryAction;
  final bool busy;
  final bool compact;
  final VoidCallback? onCallCustomer;
  final VoidCallback? onNavigateCustomer;

  const _DeliveryCardActions({
    required this.primaryAction,
    required this.busy,
    required this.compact,
    required this.onCallCustomer,
    required this.onNavigateCustomer,
  });

  @override
  Widget build(BuildContext context) {
    final iconActions = <Widget>[
      if (onCallCustomer != null)
        _DeliveryIconActionButton(
          icon: Icons.call_rounded,
          tooltip: 'Call customer',
          onPressed: onCallCustomer,
          compact: compact,
          background: AppColors.deliveryGreenSoft,
          foreground: AppColors.deliveryGreen,
        ),
      if (onNavigateCustomer != null)
        _DeliveryIconActionButton(
          icon: Icons.navigation_rounded,
          tooltip: 'Navigate',
          onPressed: onNavigateCustomer,
          compact: compact,
          background: AppColors.deliveryGreenSoft,
          foreground: AppColors.deliveryGreen,
        ),
    ];

    if (iconActions.isEmpty) {
      return _DeliveryActionButton(
        action: primaryAction,
        busy: busy,
        compact: compact,
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ...iconActions.expand(
          (button) => [button, SizedBox(width: compact ? 5 : 6)],
        ),
        _DeliveryActionButton(
          action: primaryAction,
          busy: busy,
          compact: compact,
        ),
      ],
    );
  }
}

class _DeliveryIconActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool compact;
  final Color background;
  final Color foreground;

  const _DeliveryIconActionButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    required this.compact,
    required this.background,
    required this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    final size = compact ? 30.0 : 32.0;
    return Tooltip(
      message: tooltip,
      child: SizedBox.square(
        dimension: size,
        child: Material(
          color: background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: foreground.withValues(alpha: 0.24)),
          ),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(10),
            child: Center(
              child: Icon(icon, color: foreground, size: compact ? 19 : 20),
            ),
          ),
        ),
      ),
    );
  }
}

class _DeliveryActionButton extends StatelessWidget {
  final _DeliveryCardAction action;
  final bool busy;
  final bool compact;

  const _DeliveryActionButton({
    required this.action,
    required this.busy,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: busy ? null : action.onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: action.background,
        foregroundColor: action.foreground,
        minimumSize: Size(0, compact ? 30 : 32),
        padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 11),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      child: SizedBox(
        width: compact ? 82 : 108,
        child: Center(
          child: busy
              ? SizedBox(
                  width: compact ? 13 : 15,
                  height: compact ? 13 : 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: action.foreground,
                  ),
                )
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    action.label,
                    maxLines: 1,
                    style: AppTextStyles.smallStrong.copyWith(
                      color: action.foreground,
                      fontSize: compact ? 10.5 : 12,
                      height: 1,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class _DeliveryCardAction {
  final String label;
  final VoidCallback onPressed;
  final Color background;
  final Color foreground;

  const _DeliveryCardAction({
    required this.label,
    required this.onPressed,
    required this.background,
    required this.foreground,
  });

  static _DeliveryCardAction? forDelivery(
    _AssignedDelivery delivery, {
    required VoidCallback? onAccept,
    required VoidCallback? onPrepareDelivery,
    required VoidCallback? onLoadDelivery,
    required VoidCallback? onMarkDelivered,
  }) {
    if (delivery.canRespond && onAccept != null) {
      return _DeliveryCardAction(
        label: 'Accept',
        onPressed: onAccept,
        background: AppColors.deliveryGreen,
        foreground: AppColors.surface,
      );
    }
    if (delivery.canPrepareDelivery && onPrepareDelivery != null) {
      return _DeliveryCardAction(
        label: 'Prepare Delivery',
        onPressed: onPrepareDelivery,
        background: AppColors.deliveryBlue,
        foreground: AppColors.surface,
      );
    }
    if ((delivery.canStartDelivery || delivery.canLoadDelivery) &&
        onLoadDelivery != null) {
      return _DeliveryCardAction(
        label: delivery.canStartDelivery ? 'Start Delivery' : 'Load Vehicle',
        onPressed: onLoadDelivery,
        background: AppColors.deliveryBlue,
        foreground: AppColors.surface,
      );
    }
    if (delivery.canMarkDelivered && onMarkDelivered != null) {
      return _DeliveryCardAction(
        label: 'Mark Delivered',
        onPressed: onMarkDelivered,
        background: AppColors.deliveryGreen,
        foreground: AppColors.surface,
      );
    }
    return null;
  }
}

class _DeliveryCardLabel extends StatelessWidget {
  final String label;
  final bool compact;

  const _DeliveryCardLabel(this.label, {required this.compact});

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyles.smallStrong.copyWith(
        color: AppColors.textMuted,
        fontSize: compact ? 10.5 : 12,
        height: 1,
      ),
    );
  }
}

class _CustomerAvatar extends StatelessWidget {
  final String imageUrl;
  final IconData fallbackIcon;
  final Color foreground;
  final Color background;

  const _CustomerAvatar({
    required this.imageUrl,
    required this.fallbackIcon,
    required this.foreground,
    required this.background,
  });

  @override
  Widget build(BuildContext context) {
    final url = imageUrl.trim();
    return Container(
      width: 48,
      height: 48,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: background, shape: BoxShape.circle),
      child: url.isEmpty
          ? Icon(fallbackIcon, color: foreground, size: 24)
          : Image(image: appImage(url),
              fit: BoxFit.cover,
              errorBuilder: (_, error, stackTrace) {
                return Icon(fallbackIcon, color: foreground, size: 24);
              },
            ),
    );
  }
}

class _RejectDeliverySheet extends StatelessWidget {
  final _AssignedDelivery delivery;
  final TextEditingController controller;
  final GlobalKey<FormState> formKey;

  const _RejectDeliverySheet({
    required this.delivery,
    required this.controller,
    required this.formKey,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.xl,
          AppSpacing.md,
          AppSpacing.xl,
          AppSpacing.xl,
        ),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFD9DEE8),
                    borderRadius: BorderRadius.circular(AppSizes.pillRadius),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Reject ${delivery.orderNumber}',
                style: AppTextStyles.sectionHeading.copyWith(
                  color: AppColors.deliveryInk,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                delivery.customerName,
                style: AppTextStyles.secondaryStrong.copyWith(
                  color: const Color(0xFF586176),
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: controller,
                autofocus: true,
                minLines: 4,
                maxLines: 5,
                textInputAction: TextInputAction.done,
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Enter a reason for rejecting this delivery.';
                  }
                  return null;
                },
                decoration: InputDecoration(
                  hintText: 'Reason for rejection',
                  filled: true,
                  fillColor: const Color(0xFFF7F9FC),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppSizes.inputRadius),
                    borderSide: const BorderSide(color: Color(0xFFE1E6EF)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppSizes.inputRadius),
                    borderSide: const BorderSide(color: Color(0xFFE1E6EF)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppSizes.inputRadius),
                    borderSide: const BorderSide(color: AppColors.deliveryRed),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 38),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            AppSizes.controlRadius,
                          ),
                        ),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: FilledButton(
                      onPressed: () {
                        if (formKey.currentState?.validate() ?? false) {
                          Navigator.of(context).pop(true);
                        }
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.deliveryRed,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 38),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            AppSizes.controlRadius,
                          ),
                        ),
                      ),
                      child: const Text('Confirm Rejection'),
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

// ignore: unused_element
class _DeliveryDetailsPreviewScreen extends StatelessWidget {
  final _AssignedDelivery delivery;

  const _DeliveryDetailsPreviewScreen({required this.delivery});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F9FC),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            DeliveryTopBar(
              title: delivery.orderNumber,
              subtitle: 'Delivery preview',
              leadingIcon: Icons.arrow_back_rounded,
              onLeadingTap: () => Navigator.of(context).maybePop(),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.screen),
                child: _DeliveryCard(
                  delivery: delivery,
                  isBusy: false,
                  showActions: false,
                  onAccept: null,
                  onReject: null,
                  onPrepareDelivery: null,
                  onLoadDelivery: null,
                  onMarkDelivered: null,
                  onCallCustomer: null,
                  onNavigateCustomer: null,
                  onViewDetails: () {},
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final _AssignedDelivery delivery;
  final _StatusTone tone;
  final bool compact;

  const _StatusPill({
    required this.delivery,
    required this.tone,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 7,
        vertical: compact ? 3 : 4,
      ),
      decoration: BoxDecoration(
        color: tone.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tone.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(tone.icon, color: tone.foreground, size: compact ? 10 : 11),
          const SizedBox(width: 3),
          Text(
            delivery.statusLabel,
            style: AppTextStyles.smallStrong.copyWith(
              color: tone.foreground,
              fontSize: compact ? 10.5 : 12,
              height: 1,
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState();

  @override
  Widget build(BuildContext context) {
    return const AppPageSkeleton(rows: 6, showHeader: false);
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.all(16),
          decoration: _surfaceDecoration(radius: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.cloud_off_rounded,
                color: AppColors.deliveryRed,
                size: AppSizes.iconLarge,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Deliveries could not load',
                style: AppTextStyles.sectionHeading.copyWith(
                  color: AppColors.deliveryInk,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                message,
                textAlign: TextAlign.center,
                style: AppTextStyles.secondary.copyWith(
                  color: const Color(0xFF586176),
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.deliveryGreen,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(124, 38),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final bool hasFilters;
  final VoidCallback onReset;

  const _EmptyState({required this.hasFilters, required this.onReset});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: const Color(0xFFE5F6E7),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(
                Icons.inventory_2_outlined,
                color: AppColors.deliveryGreen,
                size: 30,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              hasFilters ? 'No matching deliveries' : 'No assigned deliveries',
              style: AppTextStyles.sectionHeading.copyWith(
                color: AppColors.deliveryInk,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              hasFilters
                  ? 'Clear filters to view your assigned queue.'
                  : 'New deliveries assigned by admin will appear here.',
              textAlign: TextAlign.center,
              style: AppTextStyles.fieldLabel.copyWith(
                color: const Color(0xFF586176),
              ),
            ),
            if (hasFilters) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: onReset,
                icon: const Icon(Icons.filter_alt_off_rounded),
                label: const Text('Reset filters'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AssignedDelivery {
  final String id;
  final String deliveryNumber;
  final String orderNumber;
  final String customerName;
  final String customerProfileImageUrl;
  final String status;
  final String internalStatus;
  final DateTime? scheduledDate;
  final double amountDue;
  // Order total from the list API (order_amount / total_amount).
  final double orderAmount;
  final int items;
  final String vehicleNumber;
  final String warehouseName;
  final String deliveryPartnerName;
  final String paymentMode;
  final String customerPhone;
  final String deliveryAddress;
  final double? customerLatitude;
  final double? customerLongitude;

  const _AssignedDelivery({
    required this.id,
    required this.deliveryNumber,
    required this.orderNumber,
    required this.customerName,
    required this.customerProfileImageUrl,
    required this.status,
    required this.internalStatus,
    required this.scheduledDate,
    required this.amountDue,
    this.orderAmount = 0,
    required this.items,
    required this.vehicleNumber,
    required this.warehouseName,
    required this.deliveryPartnerName,
    required this.paymentMode,
    required this.customerPhone,
    required this.deliveryAddress,
    required this.customerLatitude,
    required this.customerLongitude,
  });

  factory _AssignedDelivery.fromJson(Map<String, dynamic> json) {
    final id = _readString(json, const ['id', 'delivery_id']) ?? '';
    final order = _readMap(json, const [
      'order',
      'order_details',
      'orderDetails',
    ]);
    final customer =
        _readMap(json, const [
          'customer',
          'customer_details',
          'customerDetails',
          'customer_info',
          'customerInfo',
          'customer_data',
          'customerData',
        ]) ??
        _readMap(order, const [
          'customer',
          'customer_details',
          'customerDetails',
          'customer_info',
          'customerInfo',
          'customer_data',
          'customerData',
        ]);
    final orderId = _readString(order, const [
      'order_number',
      'orderNumber',
      'orderNo',
      'number',
    ]);
    final customerName = _firstNonEmpty([
      _readString(json, const [
        'customerName',
        'customer_name',
        'customerBusinessName',
        'customer_business_name',
      ]),
      _readString(customer, const [
        'business_name',
        'businessName',
        'company_name',
        'companyName',
        'display_name',
        'displayName',
        'customer_name',
        'customerName',
        'name',
        'full_name',
        'fullName',
        'contact_person',
        'contactPerson',
      ]),
      _readString(order, const [
        'customer_name',
        'customerName',
        'customerBusinessName',
        'customer_business_name',
      ]),
      _readString(json, const ['customer_id', 'customerId']),
      _readString(order, const ['customer_id', 'customerId']),
      'Customer',
    ]);

    return _AssignedDelivery(
      id: id,
      deliveryNumber:
          _readString(json, const [
            'deliveryNumber',
            'delivery_number',
            'deliveryNo',
          ]) ??
          (id.isEmpty ? 'DEL-NEW' : 'DEL-${id.toUpperCase()}'),
      orderNumber:
          _readString(json, const ['orderNumber', 'order_number', 'orderNo']) ??
          orderId ??
          (id.isEmpty ? 'ORD-NEW' : 'ORD-${id.toUpperCase()}'),
      customerName: customerName,
      customerProfileImageUrl:
          normalizeProductImageUrl(
            _readString(json, const [
                  'customerProfileImageUrl',
                  'customer_profile_image_url',
                  'customerProfilePhoto',
                  'customer_profile_photo',
                  'profilePhoto',
                  'profile_photo',
                  'profileImageUrl',
                  'profile_image_url',
                  'profileImageId',
                  'profile_image_id',
                ]) ??
                _readString(customer, const [
                  'profilePhoto',
                  'profile_photo',
                  'profileImageUrl',
                  'profile_image_url',
                  'profileImageId',
                  'profile_image_id',
                  'avatar',
                  'image',
                ]) ??
                _readString(order, const [
                  'customerProfileImageUrl',
                  'customer_profile_image_url',
                  'customerProfilePhoto',
                  'customer_profile_photo',
                  'profilePhoto',
                  'profile_photo',
                  'profileImageUrl',
                  'profile_image_url',
                  'profileImageId',
                  'profile_image_id',
                ]) ??
                _readPathString(
                  json,
                  const ['order', 'customer'],
                  const [
                    'profilePhoto',
                    'profile_photo',
                    'profileImageUrl',
                    'profile_image_url',
                    'profileImageId',
                    'profile_image_id',
                  ],
                ),
          ) ??
          '',
      status: _normalizeStatus(
        _readString(json, const ['status', 'delivery_status']) ?? 'planned',
      ),
      internalStatus: _normalizeStatus(
        _readString(json, const ['internal_status', 'internalStatus']) ??
            _readString(json, const ['status', 'delivery_status']) ??
            'planned',
      ),
      scheduledDate: deliveryScheduledDate(json),
      amountDue: _readDouble(json, const [
        'amountDue',
        'amount_due',
        'due_amount',
        'due',
        'balance_amount',
      ]),
      orderAmount: _readDouble(json, const [
        'order_amount',
        'orderAmount',
        'total_amount',
        'totalAmount',
        'order_total',
        'orderTotal',
      ]),
      items:
          _readInt(json, const ['items', 'item_count', 'items_count']) ??
          _readListLength(json, const ['delivery_items', 'order_items']) ??
          0,
      vehicleNumber:
          _readString(json, const ['vehicleNumber', 'vehicle_number']) ??
          _readNestedString(json, 'vehicle', const [
            'number',
            'vehicle_number',
          ]) ??
          '',
      warehouseName:
          _readString(json, const ['warehouseName', 'warehouse_name']) ??
          _readNestedString(json, 'warehouse', const ['name']) ??
          '',
      deliveryPartnerName:
          _readString(json, const [
            'deliveryPartnerName',
            'delivery_partner_name',
          ]) ??
          _readNestedString(json, 'delivery_partner', const ['name']) ??
          '',
      paymentMode: _normalizePaymentMode(
        _readString(json, const [
              'paymentMode',
              'payment_mode',
              'paymentMethod',
              'payment_method',
            ]) ??
            '',
      ),
      customerPhone:
          _readString(json, const [
            'customerPhone',
            'customer_phone',
            'phone',
            'phone_number',
            'mobile',
            'mobile_number',
            'contact_number',
          ]) ??
          _readString(customer, const [
            'phone',
            'phone_number',
            'mobile',
            'mobile_number',
            'contact_number',
            'contactNumber',
          ]) ??
          _readString(order, const [
            'customerPhone',
            'customer_phone',
            'phone',
            'mobile',
            'contact_number',
            'contactNumber',
          ]) ??
          '',
      deliveryAddress:
          _readString(json, const [
            'deliveryAddress',
            'delivery_address',
            'shippingAddress',
            'shipping_address',
            'address',
          ]) ??
          _readString(order, const [
            'deliveryAddress',
            'delivery_address',
            'shippingAddress',
            'shipping_address',
            'address',
          ]) ??
          _readString(customer, const [
            'deliveryAddress',
            'delivery_address',
            'shippingAddress',
            'shipping_address',
            'billingAddress',
            'billing_address',
            'address',
          ]) ??
          '',
      customerLatitude:
          _readNullableDouble(json, const [
            'latitude',
            'lat',
            'map_latitude',
            'maps_latitude',
            'customer_lat',
            'customer_latitude',
          ]) ??
          _readNullableDouble(customer, const ['latitude', 'lat']) ??
          _readNullableDouble(customer, const [
            'map_latitude',
            'maps_latitude',
          ]) ??
          _readNestedDouble(json, 'order', const ['latitude', 'lat']) ??
          _readNestedDouble(json, 'order', const [
            'map_latitude',
            'maps_latitude',
          ]) ??
          _readNestedDouble(json, 'location', const ['latitude', 'lat']) ??
          _readPathDouble(
            json,
            const ['customer', 'address_information', 'google_maps_location'],
            const ['latitude', 'lat'],
          ) ??
          _readNestedDouble(json, 'delivery_location', const [
            'latitude',
            'lat',
          ]),
      customerLongitude:
          _readNullableDouble(json, const [
            'longitude',
            'lng',
            'map_longitude',
            'maps_longitude',
            'customer_lng',
            'customer_long',
            'customer_longitude',
          ]) ??
          _readNullableDouble(customer, const ['longitude', 'lng', 'long']) ??
          _readNullableDouble(customer, const [
            'map_longitude',
            'maps_longitude',
          ]) ??
          _readNestedDouble(json, 'order', const [
            'longitude',
            'lng',
            'long',
          ]) ??
          _readNestedDouble(json, 'order', const [
            'map_longitude',
            'maps_longitude',
          ]) ??
          _readNestedDouble(json, 'location', const [
            'longitude',
            'lng',
            'long',
          ]) ??
          _readPathDouble(
            json,
            const ['customer', 'address_information', 'google_maps_location'],
            const ['longitude', 'lng', 'long'],
          ) ??
          _readNestedDouble(json, 'delivery_location', const [
            'longitude',
            'lng',
            'long',
          ]),
    );
  }

  _AssignedDelivery copyWith({String? customerProfileImageUrl}) {
    return _AssignedDelivery(
      id: id,
      deliveryNumber: deliveryNumber,
      orderNumber: orderNumber,
      customerName: customerName,
      customerProfileImageUrl:
          customerProfileImageUrl ?? this.customerProfileImageUrl,
      status: status,
      internalStatus: internalStatus,
      scheduledDate: scheduledDate,
      amountDue: amountDue,
      orderAmount: orderAmount,
      items: items,
      vehicleNumber: vehicleNumber,
      warehouseName: warehouseName,
      deliveryPartnerName: deliveryPartnerName,
      paymentMode: paymentMode,
      customerPhone: customerPhone,
      deliveryAddress: deliveryAddress,
      customerLatitude: customerLatitude,
      customerLongitude: customerLongitude,
    );
  }

  bool get canRespond => status == 'planned' || status == 'pending';

  bool get canPrepareDelivery =>
      status == 'accepted' && internalStatus == 'accepted';

  bool get canLoadDelivery => status == 'accepted' && internalStatus == 'ready';

  bool get canStartDelivery =>
      status == 'loaded' ||
      (status == 'accepted' && internalStatus == 'loaded');

  bool get canMarkDelivered => status == 'in_transit';

  bool get canContactCustomer => status == 'accepted' || status == 'in_transit';

  Uri? get directionsUri {
    final latitude = customerLatitude;
    final longitude = customerLongitude;
    if (latitude != null && longitude != null) {
      return Uri.https('www.google.com', '/maps/dir/', {
        'api': '1',
        'destination': '$latitude,$longitude',
      });
    }

    final address = deliveryAddress.trim();
    if (address.isEmpty) return null;
    return Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': address,
    });
  }

  int get scheduledDateSort =>
      scheduledDate?.millisecondsSinceEpoch ?? 8640000000000000;

  String get statusLabel {
    return switch (status) {
      'in_transit' => 'In Transit',
      'partially_delivered' => 'Partial',
      _ =>
        status
            .split('_')
            .where((part) => part.isNotEmpty)
            .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
            .join(' '),
    };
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

  String get formattedTime {
    final value = scheduledDate;
    if (value == null) return '--:--';
    final hour = value.hour > 12
        ? value.hour - 12
        : value.hour == 0
        ? 12
        : value.hour;
    final minute = value.minute.toString().padLeft(2, '0');
    final period = value.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $period';
  }

  /// The order amount, or the amount due when the list has no order total.
  String get formattedCardAmount =>
      _formatMoney(orderAmount > 0 ? orderAmount : amountDue);

  /// What is still to be paid. Null when nothing is due, or when the card
  /// amount is already the amount due.
  String? get formattedPendingAmount =>
      orderAmount > 0 && amountDue > 0 ? _formatMoney(amountDue) : null;

  String get paymentLabel {
    if (paymentMode.isNotEmpty) {
      return switch (paymentMode) {
        'upi' => 'UPI Payment',
        'wallet' => 'Wallet',
        'debit_card' => 'Debit Card',
        'credit_card' => 'Credit Card',
        'card' => 'Card',
        'cash' || 'cod' => 'Cash',
        'bank_transfer' => 'Bank Transfer',
        _ => statusLabelFor(paymentMode),
      };
    }
    final isDelivered = status == 'delivered' || status == 'completed';
    if (isDelivered && amountDue <= 0) return 'Paid';
    return 'Payment pending';
  }

  IconData get paymentIcon {
    return switch (paymentMode) {
      'wallet' => Icons.account_balance_wallet_outlined,
      'cash' || 'cod' => Icons.payments_outlined,
      'upi' || 'bank_transfer' => Icons.account_balance_outlined,
      _ => Icons.credit_card_rounded,
    };
  }
}

class _StatusTone {
  final IconData icon;
  final Color foreground;
  final Color background;
  final Color border;

  const _StatusTone({
    required this.icon,
    required this.foreground,
    required this.background,
    required this.border,
  });

  factory _StatusTone.forStatus(String status) {
    return switch (status) {
      'planned' => const _StatusTone(
        icon: Icons.calendar_month_outlined,
        foreground: Color(0xFF155EC7),
        background: Color(0xFFEAF3FF),
        border: Color(0xFFD4E8FF),
      ),
      'pending' => const _StatusTone(
        icon: Icons.pending_actions_outlined,
        foreground: Color(0xFF155EC7),
        background: Color(0xFFEAF3FF),
        border: Color(0xFFD4E8FF),
      ),
      'accepted' => const _StatusTone(
        icon: Icons.check_circle_outline_rounded,
        foreground: Color(0xFF15803D),
        background: Color(0xFFE8F7E8),
        border: Color(0xFFD4EFD3),
      ),
      'ready' => const _StatusTone(
        icon: Icons.delivery_dining_rounded,
        foreground: Color(0xFFF26B12),
        background: Color(0xFFFFF1DF),
        border: Color(0xFFFFDDB6),
      ),
      'loaded' => const _StatusTone(
        icon: Icons.local_shipping_outlined,
        foreground: Color(0xFF6D35D7),
        background: Color(0xFFF0E9FF),
        border: Color(0xFFE2D2FF),
      ),
      'in_transit' => const _StatusTone(
        icon: Icons.local_shipping_outlined,
        foreground: Color(0xFF155EC7),
        background: Color(0xFFEAF3FF),
        border: Color(0xFFD4E8FF),
      ),
      'delivered' => const _StatusTone(
        icon: Icons.done_all_rounded,
        foreground: Color(0xFF15803D),
        background: Color(0xFFE8F7E8),
        border: Color(0xFFD4EFD3),
      ),
      _ => const _StatusTone(
        icon: Icons.info_outline_rounded,
        foreground: Color(0xFF4F5870),
        background: Color(0xFFF1F4F8),
        border: Color(0xFFE1E6EF),
      ),
    };
  }
}

enum _DeliverySort {
  scheduledDate('Scheduled Date'),
  amountDue('Amount Due'),
  status('Status');

  final String label;

  const _DeliverySort(this.label);

  String get shortLabel {
    return switch (this) {
      _DeliverySort.scheduledDate => 'Date',
      _DeliverySort.amountDue => 'Amount',
      _DeliverySort.status => 'Status',
    };
  }
}

class _StatusFilterInfo {
  final String value;
  final String label;

  const _StatusFilterInfo(this.value, this.label);
}

const List<_StatusFilterInfo> _statusFilterTabs = [
  _StatusFilterInfo('all', 'All'),
  _StatusFilterInfo('pending', 'Pending'),
  _StatusFilterInfo('accepted', 'Accepted'),
  _StatusFilterInfo('in_transit', 'Intransit'),
  _StatusFilterInfo('delivered', 'Delivered'),
];

BoxDecoration _surfaceDecoration({required double radius}) {
  return BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: const Color(0xFFE2E7F0)),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.06),
        blurRadius: 18,
        offset: const Offset(0, 8),
      ),
    ],
  );
}

String statusLabelFor(String value) {
  return value
      .split('_')
      .where((part) => part.isNotEmpty)
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join(' ');
}

String _cleanError(Object error) {
  if (error is ApiException &&
      error.message.toLowerCase().contains('server is still starting')) {
    return 'The deliveries request timed out. Check your connection and try again.';
  }
  if (error is ApiException) {
    try {
      final decoded = jsonDecode(error.message);
      if (decoded is Map<String, dynamic>) {
        final detail = decoded['detail'];
        if (detail is String && detail.trim().isNotEmpty) {
          return detail.trim();
        }
        if (detail is List) {
          final messages = detail
              .whereType<Map<String, dynamic>>()
              .map((item) => item['msg']?.toString().trim() ?? '')
              .where((message) => message.isNotEmpty)
              .toList();
          if (messages.isNotEmpty) return messages.join('\n');
        }
      }
    } catch (_) {
      // Plain API messages need no decoding.
    }
    return error.message;
  }
  return error.toString().trim();
}

Map<String, dynamic>? _readMap(Map<String, dynamic>? json, List<String> keys) {
  if (json == null) return null;
  for (final key in keys) {
    final value = json[key];
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
  }
  return null;
}

String _firstNonEmpty(List<String?> values, {String fallback = ''}) {
  for (final value in values) {
    final text = value?.trim() ?? '';
    if (text.isNotEmpty) return text;
  }
  return fallback;
}

String _customerPhotoUrlFromMaps(
  Map<String, dynamic> source,
  Map<String, dynamic>? customer,
) {
  return normalizeProductImageUrl(
        _firstNonEmpty([
          _readString(customer, const [
            'profilePhoto',
            'profile_photo',
            'profileImageUrl',
            'profile_image_url',
            'profileImageId',
            'profile_image_id',
            'avatar',
            'image',
          ]),
          _readString(source, const [
            'customerProfileImageUrl',
            'customer_profile_image_url',
            'customerProfilePhoto',
            'customer_profile_photo',
            'profilePhoto',
            'profile_photo',
            'profileImageUrl',
            'profile_image_url',
            'profileImageId',
            'profile_image_id',
          ]),
        ]),
      ) ??
      '';
}

String? _readString(Map<String, dynamic>? json, List<String> keys) {
  if (json == null) return null;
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
  if (parent is Map<String, dynamic>) {
    return _readString(parent, keys);
  }
  return null;
}

String? _readPathString(
  Map<String, dynamic> json,
  List<String> path,
  List<String> keys,
) {
  dynamic current = json;
  for (final key in path) {
    if (current is! Map<String, dynamic>) return null;
    current = current[key];
  }
  if (current is Map<String, dynamic>) {
    return _readString(current, keys);
  }
  return null;
}

double? _readNullableDouble(Map<String, dynamic>? json, List<String> keys) {
  if (json == null) return null;
  for (final key in keys) {
    final value = json[key];
    if (value is num) return value.toDouble();
    final parsed = double.tryParse(value?.toString() ?? '');
    if (parsed != null) return parsed;
  }
  return null;
}

double? _readNestedDouble(
  Map<String, dynamic> json,
  String parentKey,
  List<String> keys,
) {
  final parent = json[parentKey];
  if (parent is Map<String, dynamic>) {
    return _readNullableDouble(parent, keys);
  }
  return null;
}

double? _readPathDouble(
  Map<String, dynamic> json,
  List<String> path,
  List<String> keys,
) {
  dynamic current = json;
  for (final key in path) {
    if (current is! Map<String, dynamic>) return null;
    current = current[key];
  }
  if (current is Map<String, dynamic>) {
    return _readNullableDouble(current, keys);
  }
  return null;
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

int? _readInt(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is int) return value;
    if (value is num) return value.toInt();
    final parsed = int.tryParse(value?.toString() ?? '');
    if (parsed != null) return parsed;
  }
  return null;
}

int? _readListLength(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is List) return value.length;
  }
  return null;
}

String _normalizeStatus(String value) {
  final normalized = value
      .trim()
      .toLowerCase()
      .replaceAll('-', '_')
      .replaceAll(' ', '_');
  return normalized == 'intransit' ? 'in_transit' : normalized;
}

String _normalizePaymentMode(String value) {
  return value.trim().toLowerCase().replaceAll('-', '_').replaceAll(' ', '_');
}

String _formatMoney(double value) {
  final rounded = value.round();
  final source = rounded.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < source.length; i++) {
    final remaining = source.length - i;
    buffer.write(source[i]);
    if (remaining > 1 && remaining % 3 == 1) {
      buffer.write(',');
    }
  }
  return '${rounded < 0 ? '-' : ''}Rs ${buffer.toString()}';
}

class _DeliveryListException implements Exception {
  final String message;

  const _DeliveryListException(this.message);

  @override
  String toString() => message;
}
