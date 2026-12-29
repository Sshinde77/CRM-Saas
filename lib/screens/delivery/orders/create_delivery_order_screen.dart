import '../../../widgets/app_image.dart';
import 'dart:async';
import '../../../models/list_pagination.dart';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../../models/field_work.dart';
import '../../../widgets/app_skeleton.dart';

import '../../../constants/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../models/customer_model.dart';
import '../../../models/app_user.dart';
import '../../../models/auth_models.dart';
import '../../../providers/api_provider.dart';
import '../../../services/api_service.dart';
import '../../../utils/product_image_url.dart';
import '../../../widgets/app_calendar_date_picker.dart';
import '../../../widgets/delivery/delivery_top_bar.dart';
import '../../../widgets/delivery/customer_search_dialog.dart';
import '../../../widgets/delivery/delivery_partner_search_dialog.dart';
import '../../../widgets/customer_avatar.dart';
import '../customers/create_delivery_customer_screen.dart';

class CreateDeliveryOrderScreen extends StatefulWidget {
  final Widget? drawer;
  final bool assignDeliveryPartner;
  final VoidCallback? onCreated;
  final String? initialCustomerId;
  /// Preselects a customer that may not be in the loaded list yet.
  final CustomerModel? initialCustomer;

  const CreateDeliveryOrderScreen({
    super.key,
    this.drawer,
    this.assignDeliveryPartner = false,
    this.onCreated,
    this.initialCustomerId,
    this.initialCustomer,
  });

  @override
  State<CreateDeliveryOrderScreen> createState() =>
      _CreateDeliveryOrderScreenState();
}

class _CreateDeliveryOrderScreenState extends State<CreateDeliveryOrderScreen> {
  static const _green = AppColors.deliveryGreen;
  static const _allWarehousesId = '__all_warehouses__';
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _form = GlobalKey<FormState>();
  final _quantities = <String, int>{};
  final _quantityInputs = <String, TextEditingController>{};
  final _priceInputs = <String, String>{};
  final _productScrollController = ScrollController();
  final _discount = TextEditingController(text: '0');
  List<CustomerModel> _customers = [];
  List<_OrderProduct> _products = [];
  final Set<String> _expanded = {};
  List<Map<String, dynamic>> _warehouses = [];
  List<AppUser> _deliveryPartners = [];
  Map<String, double> _stockByProductId = {};
  late CustomerModel? _customer = widget.initialCustomer;
  String? _selectedWarehouseId = _allWarehousesId;
  String? _selectedPartnerId;
  String _query = '', _category = 'All', _payment = 'Cash';
  bool _homeDelivery = false, _loading = true, _started = false;
  bool _stockLoading = false;
  bool _partnersLoading = false, _partnersLoaded = false;
  String? _partnersError;
  String? _stockError;
  final _loadErrors = <String, String>{};
  final _loaded = <String>{};
  DateTime _orderDate = DateUtils.dateOnly(DateTime.now());
  // Delivery partners usually hand goods over on the spot, so their orders
  // start with today's date; office orders start with tomorrow.
  late DateTime _deliveryDate = DateUtils.dateOnly(
    DateTime.now().add(Duration(days: widget.assignDeliveryPartner ? 1 : 0)),
  );

  TextEditingController _quantityControllerFor(_OrderProduct product) {
    return _quantityInputs.putIfAbsent(
      product.id,
      () => TextEditingController(text: '${_quantities[product.id] ?? 0}'),
    );
  }

  void _setProductQuantity(_OrderProduct product, int quantity) {
    final stock = _warehouseStockFor(product);
    final maximum = stock == null
        ? quantity
        : quantity.clamp(0, stock.floor().clamp(0, 2147483647));
    final value = maximum < 0 ? 0 : maximum;
    setState(() => _quantities[product.id] = value);
    final controller = _quantityControllerFor(product);
    controller.value = TextEditingValue(
      text: '$value',
      selection: TextSelection.collapsed(offset: '$value'.length),
    );
  }

  void _setManualProductQuantity(_OrderProduct product, String value) {
    if (value.trim().isEmpty) {
      setState(() => _quantities[product.id] = 0);
      return;
    }
    final quantity = int.tryParse(value.trim());
    if (quantity == null || quantity < 0) return;
    _setProductQuantity(product, quantity);
  }

  @override
  void dispose() {
    for (final controller in _quantityInputs.values) {
      controller.dispose();
    }
    _productScrollController.dispose();
    _discount.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      // Customer loading notifies the shared provider.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
  }

  int _stockSequence = 0;
  final _pendingDelivery = _PendingDelivery();
  Future<List<Map<String, dynamic>>> _allPages(
    Future<List<Map<String, dynamic>>> Function(ListPagination) read,
  ) async {
    final paging = ListPagination()..pageSize = 100;
    final rows = <Map<String, dynamic>>[];
    try {
      for (int page = 1; page <= paging.totalPages; page++) {
        paging.page = page;
        final batch = await read(paging);
        if (!mounted) return [];
        if (paging.page != page || (batch.isEmpty && page < paging.totalPages))
          throw const FormatException('Incomplete list');
        rows.addAll(batch);
      }
      return rows;
    } finally {
      paging.dispose();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadErrors.clear();
    });
    final api = ApiProviderScope.of(context);
    await Future.wait([
      _loadSection('Customers', () async {
        final customers = await api.fetchCustomers(isActive: true);
        if (mounted) {
          final initialId = widget.initialCustomerId?.trim();
          final initialCustomer = initialId == null || initialId.isEmpty
              ? null
              : customers
                    .where((customer) => customer.id == initialId)
                    .firstOrNull;
          setState(() {
            _customers = customers;
            if (initialCustomer != null) _customer = initialCustomer;
          });
        }
      }),
      _loadSection('Products', () async {
        final rows = (await _allPages(
          (page) => api.fetchProducts(isActive: true, pagination: page),
        )).map((r) => Map<String, dynamic>.of(r)).toList();
        // Variant details are not always in the list response; fetch the
        // missing ones a few at a time.
        final missing = rows.where(_OrderProduct.needsVariantDetail).toList();
        for (var i = 0; i < missing.length; i += 4) {
          if (!mounted) return;
          await Future.wait(
            missing.skip(i).take(4).map((row) async {
              final id = _text(row, ['id', '_id', 'product_id']);
              if (id.isEmpty) return;
              try {
                final details = await api.productForOrder(id);
                final list =
                    details['variants'] ??
                    details['variations'] ??
                    details['product_variants'];
                if (list is List) row['variants'] = list;
              } catch (_) {}
            }),
          );
        }
        final products = rows
            .map(_OrderProduct.fromJson)
            .where((p) => p.id.isNotEmpty)
            .toList();
        if (mounted) setState(() => _products = products);
      }),
      _loadSection('Warehouses', () async {
        final rows = await api.fetchWarehouses(isActive: true);
        final warehouses = rows
            .where(
              (w) =>
                  w['is_active'] == true &&
                  _text(w, ['id', 'warehouse_id']).isNotEmpty &&
                  _text(w, ['name', 'warehouse_name']).isNotEmpty,
            )
            .toList();
        if (mounted) {
          setState(() {
            _warehouses = warehouses;
            final currentIsValid = warehouses.any(
              (w) => _text(w, ['id', 'warehouse_id']) == _selectedWarehouseId,
            );
            if (!currentIsValid) {
              // Auto-select when exactly one warehouse is available.
              _selectedWarehouseId = warehouses.length == 1
                  ? _text(warehouses.first, ['id', 'warehouse_id'])
                  : _allWarehousesId;
            }
          });
        }
      }),
    ]);
    if (mounted) await _loadStockForWarehouse();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadStockForWarehouse() async {
    final seq = ++_stockSequence;
    setState(() {
      _stockLoading = true;
      _stockError = null;
      _stockByProductId = {}; // clear stale data immediately
    });
    try {
      final selectedId = _selectedWarehouseId;
      final provider = ApiProviderScope.of(context);
      final rows = await _allPages(
        (page) => provider.fetchStockBoard(
          pagination: page,
          isActive: true,
          warehouseId: selectedId == _allWarehousesId ? null : selectedId,
        ),
      );
      if (!mounted || seq != _stockSequence) return;
      final stockByProductId = <String, double>{};
      for (final row in rows) {
        final productId = _productIdFromStockRow(row);
        final stock = _stockFromRow(row);
        if (productId.isEmpty) continue;
        final rowVariant = _text(row, ['variant_id', 'variantId']);
        if (stock != null) {
          stockByProductId[rowVariant.isEmpty
                  ? productId
                  : '$productId::$rowVariant'] =
              stock;
        }
        final nested = row['variants'] ?? row['variations'];
        if (nested is List) {
          for (final v in nested.whereType<Map>()) {
            final vm = Map<String, dynamic>.from(v);
            final vid = _text(vm, ['id', '_id', 'variant_id']);
            final vStock = _OrderProduct.readStock(vm);
            if (vid.isNotEmpty && vStock != null) {
              stockByProductId['$productId::$vid'] = vStock;
            }
          }
        }
      }
      if (mounted) {
        setState(() {
          _stockByProductId = stockByProductId;
        });
      }
    } catch (error) {
      if (mounted && seq == _stockSequence) {
        setState(() {
          _stockByProductId = {};
          _stockError = error is ApiException
              ? error.message
              : 'Could not load product availability.';
        });
      }
    } finally {
      if (mounted && seq == _stockSequence)
        setState(() => _stockLoading = false);
    }
  }

  Future<void> _loadDeliveryPartners({
    bool preserveSelectedPartner = false,
  }) async {
    if (_partnersLoading) return;
    setState(() {
      _partnersLoading = true;
      _partnersError = null;
    });
    try {
      final fetchedPartners = await ApiProviderScope.of(
        context,
      ).fetchDeliveryPartners().timeout(const Duration(seconds: 30));
      if (mounted) {
        setState(() {
          final partners = [...fetchedPartners];
          if (preserveSelectedPartner && _selectedPartnerId != null) {
            for (final partner in _deliveryPartners) {
              if (partner.id == _selectedPartnerId &&
                  !partners.any((option) => option.id == partner.id)) {
                partners.insert(0, partner);
                break;
              }
            }
          }
          _deliveryPartners = partners;
          _partnersLoaded = true;
          if (!partners.any((partner) => partner.id == _selectedPartnerId)) {
            _selectedPartnerId = null;
          }
        });
      }
    } catch (error) {
      if (mounted) {
        // If we're refreshing (preserveSelectedPartner) and already have
        // partners loaded from the current user's profile, a background
        // refresh failure should not break the UI — the user can still
        // proceed with the partner that was already selected.
        if (preserveSelectedPartner && _deliveryPartners.isNotEmpty) return;
        setState(
          () => _partnersError = error is ApiException
              ? error.message
              : 'Could not load delivery partners. Please retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _partnersLoading = false);
    }
  }

  Future<void> _loadDeliveryPartnerChoices({required bool hasDefault}) async {
    if (!hasDefault) await _loadCurrentDeliveryPartner();
    if (mounted && _homeDelivery) {
      await _loadDeliveryPartners(preserveSelectedPartner: true);
    }
  }

  Future<void> _loadCurrentDeliveryPartner() async {
    if (_partnersLoading) return;
    setState(() {
      _partnersLoading = true;
      _partnersError = null;
    });
    try {
      final api = ApiProviderScope.of(context);
      var profile = api.currentUser ?? api.authMe?.user;
      if (profile == null) {
        try {
          profile = (await api.fetchAuthMe())?.user;
        } catch (_) {
          // The profile endpoint remains available when auth/me is unavailable.
        }
      }
      profile ??= await api.fetchCurrentUserProfile();
      final partner = _partnerFromProfile(profile);
      if (partner == null) {
        throw const ApiException(
          message: 'No delivery partner is associated with this account.',
        );
      }
      if (mounted) {
        setState(() {
          _deliveryPartners = [partner];
          _selectedPartnerId = partner.id;
          _partnersLoaded = true;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _partnersError = error is ApiException
              ? error.message
              : 'Could not load your delivery partner. Please retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _partnersLoading = false);
    }
  }

  AppUser? _partnerFromProfile(CurrentUserProfile? profile) {
    final partnerId = (profile?.deliveryPartnerId ?? profile?.id)?.trim();
    if (partnerId == null || partnerId.isEmpty) return null;
    final partnerName = profile?.deliveryPartnerName ?? profile?.name ?? '';
    return AppUser(
      id: partnerId,
      name: partnerName.trim().isEmpty ? 'My delivery partner' : partnerName,
      email: profile?.email ?? '',
      role: 'delivery_partner',
    );
  }

  void _setHomeDelivery(bool value) {
    final api = ApiProviderScope.of(context);
    final cachedPartner = value && !widget.assignDeliveryPartner
        ? _partnerFromProfile(api.currentUser ?? api.authMe?.user)
        : null;
    setState(() {
      _homeDelivery = value;
      if (!value) _selectedPartnerId = null;
      if (cachedPartner != null) {
        _deliveryPartners = [cachedPartner];
        _selectedPartnerId = cachedPartner.id;
        _partnersLoaded = true;
      } else if (value && !widget.assignDeliveryPartner && _partnersLoaded) {
        _selectedPartnerId = _deliveryPartners.firstOrNull?.id;
      }
    });
    if (value) {
      if (widget.assignDeliveryPartner) {
        _loadDeliveryPartners();
      } else {
        _loadDeliveryPartnerChoices(hasDefault: cachedPartner != null);
      }
    }
  }

  Future<void> _loadSection(String name, Future<void> Function() fetch) async {
    if (_loaded.contains(name)) return;
    try {
      await fetch().timeout(const Duration(seconds: 30));
      if (mounted) setState(() => _loaded.add(name));
    } catch (error) {
      final detail = switch (error) {
        ApiException(statusCode: 403, message: final message)
            when message.toLowerCase().contains('not authenticated') =>
          'Please sign in again.',
        ApiException(statusCode: 403, message: final message) =>
          message.trim().toLowerCase() == 'forbidden'
              ? 'The API denied access (403).'
              : message,
        ApiException(statusCode: 401) => 'Please sign in again.',
        ApiException(:final message) => message,
        TimeoutException() => 'The request timed out.',
        _ => 'Could not load. Please retry.',
      };
      final reason = detail;
      if (mounted) {
        setState(() => _loadErrors[name] = reason);
      }
    }
  }

  List<_OrderProduct> get _selected =>
      _lines.where((p) => (_quantities[p.id] ?? 0) > 0).toList();
  List<_OrderProduct> get _lines =>
      _products.expand((p) => p.isGroup ? p.variants : [p]).toList();
  double _unitPrice(_OrderProduct product) {
    final price = _priceInputs.containsKey(product.id)
        ? double.tryParse(_priceInputs[product.id]!)
        : product.price;
    return price != null && price.isFinite && price >= 0 ? price : 0;
  }

  String? _priceError(String? text) {
    final price = double.tryParse(text?.trim() ?? '');
    return price == null || !price.isFinite || price < 0
        ? 'Enter a valid amount'
        : null;
  }

  double get _subtotal => _selected.fold(
    0,
    (sum, p) => sum + _unitPrice(p) * (_quantities[p.id] ?? 0),
  );
  double get _discountValue =>
      (double.tryParse(_discount.text) ?? 0).clamp(0, _subtotal).toDouble();
  double get _tax => _customer?.taxExempt == true || _subtotal <= 0
      ? 0
      : _selected.fold<double>(
          0,
          (sum, product) =>
              sum +
              _unitPrice(product) *
                  (_quantities[product.id] ?? 0) *
                  (1 - _discountValue / _subtotal) *
                  product.taxRate /
                  100,
        );
  double get _total => _subtotal - _discountValue + _tax;
  String _money(double value) => _formatOrderMoney(value);
  String _warehouseLabel(Map<String, dynamic> warehouse) {
    final name = _text(warehouse, ['name', 'warehouse_name']);
    final code = _text(warehouse, ['code']);
    return code.isEmpty ? name : '$name ($code)';
  }

  Map<String, dynamic>? _selectedWarehouse() {
    final selectedId = _selectedWarehouseId;
    if (selectedId == null ||
        selectedId.trim().isEmpty ||
        selectedId == _allWarehousesId) {
      return null;
    }
    for (final warehouse in _warehouses) {
      if (_text(warehouse, ['id', 'warehouse_id']) == selectedId) {
        return warehouse;
      }
    }
    return null;
  }

  String _productIdFromStockRow(Map<String, dynamic> row) {
    // Prefer an explicit foreign-key on the outer row first (most reliable).
    final outerKey = _text(row, ['product_id', 'productId']);
    if (outerKey.isNotEmpty) return outerKey;
    // Then try the nested product sub-object's own ID.
    final product = row['product'];
    if (product is Map<String, dynamic>) {
      return _text(Map<String, dynamic>.from(product), [
        'id',
        '_id',
        'product_id',
      ]);
    }
    // Last resort: the row's own ID fields (may be the stock-record ID).
    return _text(row, ['id', '_id']);
  }

  double? _stockFromRow(Map<String, dynamic> row) {
    final product = row['product'];
    final data = product is Map<String, dynamic> ? {...row, ...product} : row;
    return _OrderProduct.readStock(data);
  }

  /// Raw warehouse stock for a product (before cart deduction).
  double? _warehouseStockFor(_OrderProduct product) {
    if (_stockByProductId.containsKey(product.id)) {
      return _stockByProductId[product.id];
    }
    return product.stock;
  }

  String _availabilityLabel(double? rawStock, int inCart) {
    if (_stockLoading) return 'Availability: Loading…';
    if (rawStock == null) return 'Availability: Checked on order';
    if (rawStock <= 0) return 'Out of stock';
    final remaining = (rawStock - inCart).clamp(0, rawStock);
    if (inCart > 0 && remaining == 0) return 'No stock remaining';
    final qty = remaining == remaining.truncateToDouble()
        ? remaining.toStringAsFixed(0)
        : remaining.toStringAsFixed(2);
    return 'Available: $qty';
  }

  Color _availabilityColor(double? rawStock, int inCart) {
    if (_stockLoading || rawStock == null) return AppColors.textLightMuted;
    if (rawStock <= 0) return AppColors.red;
    final remaining = rawStock - inCart;
    if (remaining <= 0) return AppColors.red;
    if (remaining <= 10) return Colors.deepOrange;
    return _green;
  }

  String _date(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][date.month - 1]} ${date.year}';

  Future<void> _pickDate(bool delivery) async {
    final date = await showAppCalendarDatePicker(
      context: context,
      initialDate: delivery ? _deliveryDate : _orderDate,
      firstDate: delivery ? _orderDate : DateTime(2020),
      lastDate: DateTime(DateTime.now().year + 10),
      title: delivery ? 'Delivery Date' : 'Order Date',
    );
    if (date == null || !mounted) return;
    setState(() {
      if (delivery) {
        _deliveryDate = date;
      } else {
        _orderDate = date;
        if (_deliveryDate.isBefore(date)) _deliveryDate = date;
      }
    });
  }

  Future<void> _preview() async {
    final formState = _form.currentState;
    if (formState == null || !formState.validate()) return;

    final customer = _customer;
    final selectedItems = _selected;
    if (_stockLoading) return;
    for (final product in selectedItems) {
      final stock = _warehouseStockFor(product);
      if (stock != null && (_quantities[product.id] ?? 0) > stock) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Check stock for ${product.name}.')),
        );
        return;
      }
      if (_priceError(_priceInputs[product.id] ?? product.price.toString()) !=
          null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Enter a valid amount for ${product.name}.')),
        );
        return;
      }
    }
    final selectedWarehouse = _selectedWarehouse();
    final selectedPartner = _deliveryPartners
        .where((partner) => partner.id == _selectedPartnerId)
        .firstOrNull;
    if (customer == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Select a customer.')));
      return;
    }
    if (selectedWarehouse == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Select a warehouse.')));
      return;
    }
    if (selectedItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one product.')),
      );
      return;
    }
    if (_homeDelivery && selectedPartner == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select a delivery partner.')),
      );
      return;
    }
    var directPartner = _homeDelivery ? selectedPartner : null;
    if (widget.assignDeliveryPartner) {
      directPartner = null;
    } else if (directPartner == null) {
      final api = ApiProviderScope.of(context);
      var profile = api.currentUser ?? api.authMe?.user;
      if (profile == null) {
        try {
          profile = await api.fetchCurrentUserProfile();
        } catch (_) {
          // Normal order creation still works without the shortcut.
        }
        if (!mounted) return;
      }
      directPartner = _partnerFromProfile(profile);
    }
    final placed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _SalesOrderPreviewPage(
          customer: customer,
          warehouse: selectedWarehouse,
          items: [
            for (final product in selectedItems)
              _PreviewItem(
                product,
                _quantities[product.id]!,
                _unitPrice(product),
                _warehouseStockFor(product),
              ),
          ],
          orderDate: _orderDate,
          deliveryDate: _deliveryDate,
          discount: _discountValue,
          paymentType: _payment,
          homeDelivery: _homeDelivery,
          deliveryPartner: _homeDelivery ? selectedPartner : null,
          directPartner: directPartner,
          pendingDelivery: _pendingDelivery,
          onOrderCreated: () {
            if (!mounted) return;
            setState(() {
              _quantities.clear();
              _priceInputs.clear();
              for (final controller in _quantityInputs.values) {
                controller.text = '0';
              }
              _discount.text = '0';
            });
          },
          onQuantityChanged: (id, quantity) => setState(() {
            _quantities[id] = quantity;
            final controller = _quantityInputs[id];
            if (controller != null && controller.text != '$quantity') {
              controller.value = TextEditingValue(
                text: '$quantity',
                selection: TextSelection.collapsed(offset: '$quantity'.length),
              );
            }
            final enteredDiscount = double.tryParse(_discount.text) ?? 0;
            if (enteredDiscount > _subtotal) {
              _discount.text = _subtotal.toStringAsFixed(2);
            }
          }),
        ),
      ),
    );
    if (placed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sales order created successfully.')),
      );
      if (widget.onCreated != null) {
        widget.onCreated!.call();
      } else if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedCustomer = _customer;

    return Scaffold(
      key: _scaffoldKey,
      drawer: widget.drawer,
      backgroundColor: AppColors.deliveryBackground,
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: Row(
            children: [
              const Icon(Icons.shopping_bag_outlined, color: _green),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_selected.length} items',
                      style: AppTextStyles.body,
                    ),
                    Text(
                      _money(_total),
                      style: AppTextStyles.importantNumber.copyWith(
                        color: _green,
                      ),
                    ),
                  ],
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _green,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 15,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed:
                    _loading || _loadErrors.isNotEmpty || _warehouses.isEmpty
                    ? null
                    : _preview,
                child: const Text(
                  'Preview Sales Order',
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            DeliveryTopBar(
              title: 'Create Order',
              subtitle: 'Build a delivery sales order',
              leadingIcon: widget.drawer == null
                  ? Icons.arrow_back_rounded
                  : Icons.menu_rounded,
              onLeadingTap: widget.drawer == null
                  ? () => Navigator.of(context).maybePop()
                  : () => _scaffoldKey.currentState?.openDrawer(),
              actions: widget.drawer == null
                  ? const []
                  : [
                      DeliveryTopBarAction(
                        icon: Icons.arrow_back_rounded,
                        tooltip: 'Back',
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                    ],
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: _loading
                      ? const AppPageSkeleton(rows: 9, showHeader: false)
                      : Form(
                          key: _form,
                          child: ListView(
                            padding: const EdgeInsets.all(16),
                            children: [
                              if (_loadErrors.isNotEmpty)
                                Container(
                                  margin: const EdgeInsets.only(bottom: 16),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: AppColors.surface,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Some order details are unavailable',
                                        style: AppTextStyles.bodyStrong,
                                      ),
                                      const SizedBox(height: 6),
                                      ..._loadErrors.entries.map(
                                        (e) => Text('${e.key}: ${e.value}'),
                                      ),
                                      TextButton(
                                        onPressed: _loading ? null : _load,
                                        child: const Text('Retry'),
                                      ),
                                    ],
                                  ),
                                ),
                              _sectionSurface(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _label('Customer *'),
                                    FormField<CustomerModel>(
                                      initialValue: _customer,
                                      validator: (value) => value == null
                                          ? 'Select a customer'
                                          : null,
                                      builder: (field) => InkWell(
                                        borderRadius: BorderRadius.circular(12),
                                        onTap:
                                            _loading ||
                                                _loadErrors.containsKey(
                                                  'Customers',
                                                )
                                            ? null
                                            : () async {
                                                final customer =
                                                    await showDialog<
                                                      CustomerModel
                                                    >(
                                                      context: context,
                                                      builder: (_) => CustomerSearchDialog(
                                                        customers: _customers,
                                                        selectedCustomerId:
                                                            _customer?.id,
                                                        onCreateCustomer: () =>
                                                            Navigator.of(
                                                              context,
                                                            ).push<
                                                              CustomerModel
                                                            >(
                                                              MaterialPageRoute(
                                                                builder: (_) =>
                                                                    const CreateDeliveryCustomerScreen(
                                                                      showGoToOrders: false,
                                                                    ),
                                                              ),
                                                            ),
                                                      ),
                                                    );
                                                if (!mounted ||
                                                    customer == null) {
                                                  return;
                                                }
                                                setState(() {
                                                  if (!_customers.any(
                                                    (c) => c.id == customer.id,
                                                  )) {
                                                    _customers = [
                                                      ..._customers,
                                                      customer,
                                                    ];
                                                  }
                                                  _customer = customer;
                                                });
                                                field.didChange(customer);
                                              },
                                        child: InputDecorator(
                                          decoration:
                                              _decoration(
                                                '',
                                                icon: Icons.storefront_outlined,
                                              ).copyWith(
                                                errorText: field.errorText,
                                                prefixIcon: _customer == null
                                                    ? const Icon(
                                                        Icons
                                                            .storefront_outlined,
                                                      )
                                                    : Padding(
                                                        padding:
                                                            const EdgeInsets.all(
                                                              8,
                                                            ),
                                                        child: CustomerAvatar(
                                                          name:
                                                              _customer!
                                                                  .businessName ??
                                                              _customer!.name,
                                                          photoUrl: _customer!
                                                              .profilePhotoUrl,
                                                          size: 28,
                                                        ),
                                                      ),
                                                suffixIcon: const Icon(
                                                  Icons.keyboard_arrow_down,
                                                ),
                                              ),
                                          child: Text(
                                            _customer?.name ??
                                                'Select customer',
                                            style: _customer == null
                                                ? AppTextStyles.inputHint
                                                : null,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (selectedCustomer != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 8),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            const Icon(
                                              Icons.location_on_outlined,
                                              size: 16,
                                              color: _green,
                                            ),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                selectedCustomer
                                                        .deliveryAddress ??
                                                    selectedCustomer.address ??
                                                    selectedCustomer
                                                        .billingAddress ??
                                                    'No address available',
                                                style: AppTextStyles.body
                                                    .copyWith(
                                                      color: AppColors
                                                          .textLightMuted,
                                                    ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              _sectionSurface(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _heading('Order Details'),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: _dateField(
                                            'Order Date',
                                            _orderDate,
                                            false,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: _dateField(
                                            'Delivery Date *',
                                            _deliveryDate,
                                            true,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    _label('Warehouse *'),
                                    DropdownButtonFormField<String>(
                                      key: ObjectKey(_warehouses),
                                      isExpanded: true,
                                      initialValue: _warehouses.isEmpty
                                          ? null
                                          : _selectedWarehouseId,
                                      decoration:
                                          _decoration(
                                            !_loaded.contains('Warehouses') &&
                                                    _loading
                                                ? 'Loading warehouses...'
                                                : _loadErrors.containsKey(
                                                    'Warehouses',
                                                  )
                                                ? 'Could not load warehouses'
                                                : _warehouses.isEmpty
                                                ? 'No warehouses available'
                                                : 'Select warehouse',
                                          ).copyWith(
                                            errorText:
                                                _loadErrors['Warehouses'],
                                          ),
                                      items: [
                                        if (_warehouses.isNotEmpty)
                                          const DropdownMenuItem(
                                            value: _allWarehousesId,
                                            child: Text(
                                              'All warehouses',
                                              style: AppTextStyles.inputHint,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ..._warehouses.map(
                                          (w) => DropdownMenuItem(
                                            value: _text(w, [
                                              'id',
                                              'warehouse_id',
                                            ]),
                                            child: Text(
                                              _warehouseLabel(w),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ),
                                      ],
                                      onChanged: _warehouses.isEmpty
                                          ? null
                                          : (v) {
                                              setState(
                                                () => _selectedWarehouseId = v,
                                              );
                                              _loadStockForWarehouse();
                                            },
                                      validator: (v) =>
                                          (v == null || v == _allWarehousesId)
                                          ? 'Select a specific warehouse'
                                          : null,
                                    ),
                                    if (_loadErrors.containsKey('Warehouses'))
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: TextButton(
                                          onPressed: _loading ? null : _load,
                                          child: const Text('Retry warehouses'),
                                        ),
                                      ),
                                    if (_stockError != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 6),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                _stockError!,
                                                style: AppTextStyles.smallStrong
                                                    .copyWith(
                                                      color: AppColors.red,
                                                    ),
                                              ),
                                            ),
                                            TextButton(
                                              onPressed: _stockLoading
                                                  ? null
                                                  : _loadStockForWarehouse,
                                              child: const Text('Retry'),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              _sectionSurface(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _heading('Add products'),
                                    TextField(
                                      decoration: _decoration(
                                        'Search products by name or SKU',
                                        icon: Icons.search,
                                      ),
                                      onChanged: (v) => setState(
                                        () => _query = v.toLowerCase().trim(),
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(
                                        children:
                                            [
                                                  'All',
                                                  ..._products
                                                      .map((p) => p.category)
                                                      .where(
                                                        (c) =>
                                                            c.isNotEmpty &&
                                                            c != 'All',
                                                      )
                                                      .toSet(),
                                                ]
                                                .map(
                                                  (c) => Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                          right: 8,
                                                        ),
                                                    child: ChoiceChip(
                                                      label: Text(c),
                                                      selected: _category == c,
                                                      showCheckmark: false,
                                                      selectedColor: _green,
                                                      side: BorderSide(
                                                        color: _category == c
                                                            ? _green
                                                            : AppColors.border,
                                                        width: 0.7,
                                                      ),
                                                      labelStyle: TextStyle(
                                                        color: _category == c
                                                            ? Colors.white
                                                            : AppColors
                                                                  .textLightMuted,
                                                      ),
                                                      onSelected: (_) =>
                                                          setState(
                                                            () => _category = c,
                                                          ),
                                                    ),
                                                  ),
                                                )
                                                .toList(),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    ..._productList(),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              _sectionSurface(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _heading('Delivery Method'),
                                    IntrinsicHeight(
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Expanded(
                                            child: _choice(
                                              'Takeaway / Self Pickup',
                                              'Customer will collect the order.',
                                              Icons.storefront_outlined,
                                              !_homeDelivery,
                                              () => _setHomeDelivery(false),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: _choice(
                                              'Home Delivery',
                                              'Deliver the order to the customer address.',
                                              Icons.local_shipping_outlined,
                                              _homeDelivery,
                                              () => _setHomeDelivery(true),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (_homeDelivery) ...[
                                      const SizedBox(height: 12),
                                      _label('Delivery Partner *'),
                                      FormField<String>(
                                        key: ValueKey(
                                          _selectedPartnerId ?? 'no-partner',
                                        ),
                                        initialValue: _selectedPartnerId,
                                        validator: (value) => value == null
                                            ? 'Select a delivery partner'
                                            : null,
                                        builder: (field) {
                                          final selectedPartner =
                                              _deliveryPartners
                                                  .where(
                                                    (partner) =>
                                                        partner.id ==
                                                        _selectedPartnerId,
                                                  )
                                                  .firstOrNull;
                                          final disabled =
                                              _partnersLoading ||
                                              _deliveryPartners.isEmpty ||
                                              _partnersError != null;
                                          final label = _partnersLoading
                                              ? 'Loading delivery partners...'
                                              : _partnersError != null
                                              ? 'Could not load delivery partners'
                                              : _deliveryPartners.isEmpty
                                              ? 'No delivery partners available'
                                              : selectedPartner?.name ??
                                                    'Select delivery partner';

                                          return InkWell(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                            onTap: disabled
                                                ? null
                                                : () async {
                                                    final partner = await showDialog<AppUser>(
                                                      context: context,
                                                      builder: (_) =>
                                                          DeliveryPartnerSearchDialog(
                                                            partners:
                                                                _deliveryPartners,
                                                            selectedPartnerId:
                                                                _selectedPartnerId,
                                                          ),
                                                    );
                                                    if (!mounted ||
                                                        partner == null) {
                                                      return;
                                                    }
                                                    setState(
                                                      () => _selectedPartnerId =
                                                          partner.id,
                                                    );
                                                    field.didChange(partner.id);
                                                  },
                                            child: InputDecorator(
                                              decoration:
                                                  _decoration(
                                                    '',
                                                    icon: Icons
                                                        .delivery_dining_outlined,
                                                  ).copyWith(
                                                    errorText: field.errorText,
                                                    suffixIcon: const Icon(
                                                      Icons.keyboard_arrow_down,
                                                    ),
                                                  ),
                                              child: Text(
                                                label,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color:
                                                      selectedPartner == null &&
                                                          !_partnersLoading
                                                      ? AppColors.textLightMuted
                                                      : AppColors.textPrimary,
                                                ),
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                      if (_partnersError != null)
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                _partnersError!,
                                                style: const TextStyle(
                                                  color: AppColors.deliveryRed,
                                                ),
                                              ),
                                            ),
                                            TextButton(
                                              onPressed: _partnersLoading
                                                  ? null
                                                  : () => _loadDeliveryPartners(
                                                      preserveSelectedPartner:
                                                          !widget
                                                              .assignDeliveryPartner,
                                                    ),
                                              child: const Text('Retry'),
                                            ),
                                          ],
                                        ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              _sectionSurface(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _heading('Payment Type *'),
                                    LayoutBuilder(
                                      builder: (context, constraints) {
                                        const spacing = 8.0;
                                        final itemWidth =
                                            (constraints.maxWidth - spacing) /
                                            2;

                                        return Wrap(
                                          spacing: spacing,
                                          runSpacing: spacing,
                                          children: ['Cash', 'Phone Pe', 'Other', 'Google Pay']
                                              .map(
                                                (p) => SizedBox(
                                                  width: itemWidth,
                                                  child: Align(
                                                    alignment:
                                                        Alignment.centerLeft,
                                                    child: ChoiceChip(
                                                      avatar: Icon(
                                                        _payment == p
                                                            ? Icons
                                                                  .radio_button_checked
                                                            : Icons
                                                                  .radio_button_off,
                                                        color: _green,
                                                        size: 18,
                                                      ),
                                                      label: Text(p),
                                                      labelStyle: AppTextStyles
                                                          .bodyStrong
                                                          .copyWith(
                                                            color: _payment == p
                                                                ? AppColors
                                                                      .primary
                                                                : AppColors
                                                                      .textPrimary,
                                                          ),
                                                      selected: _payment == p,
                                                      showCheckmark: false,
                                                      selectedColor: _green
                                                          .withValues(
                                                            alpha: 0.12,
                                                          ),
                                                      side: BorderSide(
                                                        color: _payment == p
                                                            ? _green
                                                            : AppColors.border,
                                                        width: 0.7,
                                                      ),
                                                      onSelected: (_) =>
                                                          setState(
                                                            () => _payment = p,
                                                          ),
                                                    ),
                                                  ),
                                                ),
                                              )
                                              .toList(),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              _sectionSurface(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _heading('Order Summary'),
                                    _summary(),
                                    const SizedBox(height: 12),
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              top: 12,
                                            ),
                                            child: Text(
                                              'Discount',
                                              style: AppTextStyles.bodyStrong
                                                  .copyWith(
                                                    color:
                                                        AppColors.textSecondary,
                                                  ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: TextFormField(
                                            controller: _discount,
                                            keyboardType:
                                                const TextInputType.numberWithOptions(
                                                  decimal: true,
                                                ),
                                            textAlign: TextAlign.right,
                                            style: AppTextStyles.bodyStrong,
                                            decoration: _decoration('0')
                                                .copyWith(
                                                  prefixText: '₹ ',
                                                  prefixStyle: AppTextStyles
                                                      .bodyStrong
                                                      .copyWith(color: _green),
                                                ),
                                            onChanged: (_) => setState(() {}),
                                            validator: (v) {
                                              final amount = double.tryParse(
                                                v ?? '',
                                              );
                                              return amount == null ||
                                                      !amount.isFinite ||
                                                      amount < 0 ||
                                                      amount > _subtotal
                                                  ? 'Enter 0–${_subtotal.toStringAsFixed(2)}'
                                                  : null;
                                            },
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 20),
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

  // Product list only: keep text compact even when the phone's font size is
  // set large, so names, SKUs and prices stay readable inside the cards.
  Widget _productCard(_OrderProduct p) => MediaQuery.withClampedTextScaling(
    minScaleFactor: 0.9,
    maxScaleFactor: 1.0,
    child: DefaultTextStyle.merge(
      style: const TextStyle(fontSize: 13),
      child: p.isGroup ? _variantGroup(p) : _productLine(p),
    ),
  );

  Widget _variantGroup(_OrderProduct p) {
    final open = _expanded.contains(p.id);
    final inCart = p.variants.fold<int>(
      0,
      (n, v) => n + (_quantities[v.id] ?? 0),
    );
    double? total;
    for (final v in p.variants) {
      final stock = _warehouseStockFor(v);
      if (stock != null) total = (total ?? 0) + stock;
    }
    final stockText = _stockLoading
        ? 'Loading stock…'
        : total == null
        ? 'Stock checked on order'
        : '${total.toStringAsFixed(total == total.truncateToDouble() ? 0 : 2)} total stock';
    return Container(
      key: ValueKey('order-product-${p.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: inCart > 0 ? _green.withValues(alpha: 0.05) : AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: inCart > 0 ? _green : AppColors.border),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() {
              if (!_expanded.remove(p.id)) _expanded.add(p.id);
            }),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  SizedBox(
                    width: 56,
                    height: 56,
                    child: p.image.isEmpty
                        ? const Icon(
                            Icons.inventory_2_outlined,
                            color: _green,
                            size: 32,
                          )
                        : Image(image: appImage(p.image),
                            fit: BoxFit.contain,
                            errorBuilder: (_, error, stack) => const Icon(
                              Icons.inventory_2_outlined,
                              color: _green,
                            ),
                          ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.name, style: AppTextStyles.bodyStrong),
                        const SizedBox(height: 2),
                        Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.blue.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${p.variants.length} variants',
                                style: AppTextStyles.small.copyWith(
                                  color: Colors.blue.shade700,
                                ),
                              ),
                            ),
                            if (inCart > 0)
                              Text(
                                '$inCart added',
                                style: AppTextStyles.smallStrong.copyWith(
                                  color: _green,
                                ),
                              ),
                          ],
                        ),
                        if (p.sku.isNotEmpty)
                          Text(
                            'SKU: ${p.sku}',
                            style: AppTextStyles.small.copyWith(
                              color: AppColors.textLightMuted,
                            ),
                          ),
                        Text(
                          stockText,
                          style: AppTextStyles.small.copyWith(
                            color: AppColors.deliveryGreen,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(open ? Icons.expand_less : Icons.expand_more),
                ],
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
              child: Column(
                children: [
                  for (final v in p.variants) _productLine(v, nested: true),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _productLine(_OrderProduct p, {bool nested = false}) {
    final quantity = _quantities[p.id] ?? 0;
    final rawStock = _warehouseStockFor(p);
    // Disable + when stock is known and cart already covers it.
    final canAdd =
        !_stockLoading &&
        (rawStock == null || rawStock > 0 && quantity < rawStock);
    return Container(
      key: ValueKey('order-product-${p.id}'),
      margin: EdgeInsets.only(bottom: nested ? 6 : 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: quantity > 0
            ? _green.withValues(alpha: 0.05)
            : AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: quantity > 0 ? _green : AppColors.border),
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: nested ? 52 : 64,
                height: nested ? 52 : 64,
                child: p.image.isEmpty
                    ? const Icon(
                        Icons.inventory_2_outlined,
                        color: _green,
                        size: 40,
                      )
                    : Image(image: appImage(p.image),
                        fit: BoxFit.contain,
                        errorBuilder: (_, error, stack) => const Icon(
                          Icons.inventory_2_outlined,
                          color: _green,
                        ),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.label ?? p.name,
                      style: AppTextStyles.bodyStrong.copyWith(fontSize: 14),
                    ),
                    if (p.sku.isNotEmpty)
                      Text(
                        'SKU: ${p.sku}',
                        style: AppTextStyles.small.copyWith(
                          color: AppColors.textLightMuted,
                        ),
                      ),
                    const SizedBox(height: 3),
                    Text(
                      _availabilityLabel(rawStock, quantity),
                      style: AppTextStyles.small.copyWith(
                        color: _availabilityColor(rawStock, quantity),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: RichText(
                  text: TextSpan(
                    style: AppTextStyles.body,
                    children: [
                      TextSpan(
                        text: _money(p.price),
                        style: AppTextStyles.bodyStrong,
                      ),
                      TextSpan(
                        text: ' / ${p.unit}',
                        style: AppTextStyles.smallStrong.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Remove one ${p.name}',
                    visualDensity: VisualDensity.compact,
                    onPressed: quantity == 0
                        ? null
                        : () => _setProductQuantity(p, quantity - 1),
                    icon: const Icon(Icons.remove, size: 18),
                  ),
                  SizedBox(
                    width: _quantityFieldWidth(quantity),
                    child: TextField(
                      key: ValueKey('order-quantity-${p.id}'),
                      controller: _quantityControllerFor(p),
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      enabled: !_stockLoading,
                      cursorWidth: 1.5,
                      style: AppTextStyles.bodyStrong,
                      decoration: const InputDecoration(
                        isDense: true,
                        isCollapsed: true,
                        contentPadding: EdgeInsets.zero,
                        border: InputBorder.none,
                      ),
                      onChanged: (value) => _setManualProductQuantity(p, value),
                      onEditingComplete: () {
                        final value = int.tryParse(
                          _quantityControllerFor(p).text.trim(),
                        );
                        if (value != null) {
                          _setProductQuantity(p, value);
                        }
                        FocusScope.of(context).unfocus();
                      },
                    ),
                  ),
                  IconButton(
                    tooltip: canAdd
                        ? 'Add one ${p.name}'
                        : 'No more stock available',
                    visualDensity: VisualDensity.compact,
                    color: canAdd ? _green : AppColors.textLightMuted,
                    onPressed: canAdd
                        ? () => _setProductQuantity(p, quantity + 1)
                        : null,
                    icon: const Icon(Icons.add, size: 18),
                  ),
                ],
              ),
            ],
          ),
          if (quantity > 0) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: 100,
                child: TextFormField(
                  key: ValueKey('order-price-${p.id}'),
                  initialValue:
                      _priceInputs[p.id] ?? p.price.toStringAsFixed(2),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  textAlign: TextAlign.right,
                  style: AppTextStyles.bodyStrong,
                  decoration: const InputDecoration(
                    prefixText: '\u20b9 ',
                    isDense: true,
                    filled: true,
                    fillColor: AppColors.surface,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 8,
                    ),
                    border: OutlineInputBorder(),
                    errorMaxLines: 2,
                  ),
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  validator: _priceError,
                  onChanged: (value) =>
                      setState(() => _priceInputs[p.id] = value),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _productList() {
    final visible = _products
        .where(
          (p) =>
              (_category == 'All' || _category == p.category) &&
              '${p.name} ${p.sku} ${p.variants.map((v) => v.sku).join(' ')}'
                  .toLowerCase()
                  .contains(_query),
        )
        .toList();
    if (visible.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text('No products found.', textAlign: TextAlign.center),
        ),
      ];
    }
    final cards = visible.map<Widget>(_productCard).toList();
    final content = <Widget>[
      if (visible.length > 5)
        SizedBox(
          height: (MediaQuery.sizeOf(context).height * 0.65).clamp(240, 460),
          child: Scrollbar(
            controller: _productScrollController,
            thumbVisibility: true,
            child: ListView.builder(
              key: const ValueKey('order-product-list'),
              controller: _productScrollController,
              primary: false,
              padding: EdgeInsets.zero,
              itemCount: cards.length,
              itemBuilder: (_, index) => cards[index],
            ),
          ),
        )
      else
        ...cards,
    ];
    return content;
  }

  Widget _summary() => Column(
    children: [
      if (_selected.isEmpty)
        const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: Text('Add products to see your order summary.'),
        ),
      _totalRow('Subtotal', _money(_subtotal)),
      _totalRow('Tax', _taxPercentageLabel),
      _totalRow('Total', _money(_total), bold: true),
    ],
  );

  String get _taxPercentageLabel {
    if (_customer?.taxExempt == true || _subtotal <= 0) return '0%';
    final taxableAmount = _subtotal - _discountValue;
    if (taxableAmount <= 0) return '0%';
    final percentage = _tax / taxableAmount * 100;
    return percentage == percentage.roundToDouble()
        ? '${percentage.toStringAsFixed(0)}%'
        : '${percentage.toStringAsFixed(2)}%';
  }

  Widget _totalRow(String title, String value, {bool bold = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: bold ? AppTextStyles.bodyStrong : AppTextStyles.fieldLabel,
          ),
        ),
        const SizedBox(width: 12),
        Text(
          value,
          style: bold
              ? AppTextStyles.importantNumber.copyWith(color: _green)
              : AppTextStyles.bodyStrong,
        ),
      ],
    ),
  );
  Widget _sectionSurface({required Widget child}) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.border.withValues(alpha: 0.8)),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.06),
          blurRadius: 12,
          offset: const Offset(0, 3),
        ),
      ],
    ),
    child: child,
  );

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(text, style: AppTextStyles.sectionHeading),
  );
  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(text, style: AppTextStyles.fieldLabel),
  );
  Widget _dateField(String title, DateTime date, bool delivery) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _label(title),
      InkWell(
        onTap: () => _pickDate(delivery),
        borderRadius: BorderRadius.circular(10),
        child: InputDecorator(
          decoration: _decoration('').copyWith(
            suffixIcon: const Icon(Icons.calendar_month_outlined, size: 18),
          ),
          child: Text(_date(date), style: AppTextStyles.fieldValue),
        ),
      ),
    ],
  );
  Widget _choice(
    String title,
    String subtitle,
    IconData icon,
    bool selected,
    VoidCallback onTap,
  ) => Material(
    color: selected ? _green.withValues(alpha: 0.06) : AppColors.surface,
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? _green : AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 16,
                  color: _green,
                ),
                const SizedBox(width: 8),
                Icon(icon, size: 20, color: _green),
              ],
            ),
            const SizedBox(height: 6),
            Text(title, style: AppTextStyles.bodyStrong),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: AppTextStyles.small.copyWith(
                color: AppColors.textLightMuted,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  InputDecoration _decoration(String hint, {IconData? icon}) => InputDecoration(
    hintText: hint,
    hintStyle: AppTextStyles.inputHint,
    prefixIcon: icon == null ? null : Icon(icon, color: _green, size: 20),
    filled: true,
    fillColor: AppColors.surface,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: AppColors.border),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: AppColors.border),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: _green),
    ),
  );
}

String _formatOrderMoney(double value) {
  final parts = value.abs().toStringAsFixed(2).split('.');
  var whole = parts.first;
  if (whole.length > 3) {
    final lastThree = whole.substring(whole.length - 3);
    whole = whole.substring(0, whole.length - 3);
    final groups = <String>[];
    while (whole.length > 2) {
      groups.insert(0, whole.substring(whole.length - 2));
      whole = whole.substring(0, whole.length - 2);
    }
    if (whole.isNotEmpty) groups.insert(0, whole);
    whole = '${groups.join(',')},$lastThree';
  }
  return '${value < 0 ? '− ' : ''}₹ $whole.${parts.last}';
}

double _quantityFieldWidth(int quantity) {
  final digits = quantity.abs().toString().length;
  return (digits * 10.0 + 20).clamp(48.0, 96.0).toDouble();
}

/// Idempotency key of a "create and deliver" request whose result is not yet
/// known. The same order reuses the key; any change gets a new one.
class _PendingDelivery {
  String? _key;
  String? _body;

  bool get isPending => _key != null;

  String keyFor(String body) {
    if (_key == null || _body != body) {
      _body = body;
      _key = _uuidV4();
    }
    return _key!;
  }

  void clear() => _key = _body = null;

  static String _uuidV4() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

class _PreviewItem {
  final _OrderProduct product;
  int quantity;

  final double unitPrice;

  final double? available;
  _PreviewItem(this.product, this.quantity, this.unitPrice, this.available);
}

class _SalesOrderPreviewPage extends StatefulWidget {
  final CustomerModel customer;
  final Map<String, dynamic> warehouse;
  final List<_PreviewItem> items;
  final DateTime orderDate;
  final DateTime deliveryDate;
  final double discount;
  final String paymentType;
  final bool homeDelivery;
  final AppUser? deliveryPartner;
  /// Set only when a delivery partner is creating the order. Enables
  /// "Create Order & Delivery".
  final AppUser? directPartner;
  final _PendingDelivery pendingDelivery;
  final VoidCallback onOrderCreated;
  final void Function(String id, int quantity) onQuantityChanged;

  const _SalesOrderPreviewPage({
    required this.customer,
    required this.warehouse,
    required this.items,
    required this.orderDate,
    required this.deliveryDate,
    required this.discount,
    required this.paymentType,
    required this.homeDelivery,
    required this.deliveryPartner,
    required this.directPartner,
    required this.pendingDelivery,
    required this.onOrderCreated,
    required this.onQuantityChanged,
  });

  @override
  State<_SalesOrderPreviewPage> createState() => _SalesOrderPreviewPageState();
}

class _SalesOrderPreviewPageState extends State<_SalesOrderPreviewPage> {
  static const _green = AppColors.deliveryGreen;
  static const _header = AppColors.deliveryDashboardHeaderEnd;
  static const _red = AppColors.deliveryRed;
  final _paidController = TextEditingController();
  final _paidFocusNode = FocusNode();
  final _previewScrollController = ScrollController();
  final _quantityControllers = <String, TextEditingController>{};
  bool _submitting = false;
  bool _cancelRequested = false;
  bool _autoDelivering = false;
  bool _notDeliveryPartner = false;
  String? _error;
  String? _createdOrderId;
  List<String> _stockShortages = [];

  List<_PreviewItem> get _items =>
      widget.items.where((item) => item.quantity > 0).toList();
  double get _subtotal =>
      _items.fold(0, (sum, item) => sum + item.unitPrice * item.quantity);
  double get _discount => widget.discount.clamp(0, _subtotal).toDouble();
  double get _tax => widget.customer.taxExempt == true || _subtotal <= 0
      ? 0
      : _items.fold<double>(
          0,
          (sum, item) =>
              sum +
              item.unitPrice *
                  item.quantity *
                  (1 - _discount / _subtotal) *
                  item.product.taxRate /
                  100,
        );
  double get _total => _subtotal - _discount + _tax;
  double get _previousBalance => (widget.customer.outstanding ?? 0).toDouble();
  double get _grandTotal => _total + _previousBalance;
  double? get _paid {
    final value = _paidController.text.trim();
    return value.isEmpty ? 0 : double.tryParse(value);
  }

  String get _submitLabel {
    if (_submitting && !_autoDelivering) {
      return _createdOrderId == null
          ? 'Creating Order...'
          : 'Assigning Partner...';
    }
    if (_createdOrderId == null) return 'Create Order';
    return _createdOrderId!.isEmpty ? 'Order Created' : 'Retry Assignment';
  }

  bool get _canDeliverNow => !DateUtils.dateOnly(
    widget.deliveryDate,
  ).isAfter(DateUtils.dateOnly(DateTime.now()));

  String _money(double value) => _formatOrderMoney(value);
  TextEditingController _quantityControllerFor(_PreviewItem item) {
    return _quantityControllers.putIfAbsent(
      item.product.id,
      () => TextEditingController(text: '${item.quantity}'),
    );
  }

  String _date(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][date.month - 1]} ${date.year}';
  String _apiDate(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  String get _apiPaymentType {
    return switch (widget.paymentType.trim().toLowerCase()) {
      'phone pe' || 'google pay' => 'upi',
      'cash' => 'cash',
      final value => value.replaceAll(' ', '_'),
    };
  }

  String _paymentStatus(double paidAmount) {
    if (paidAmount <= 0) return 'pending';
    // Status describes this order only. Money above the order total goes to the
    // customer's older bills. The margin absorbs floating point error.
    if (paidAmount >= _total - 0.000001) return 'paid';
    return 'partial';
  }

  String get _deliveryAddress =>
      (widget.customer.deliveryAddress ??
              widget.customer.address ??
              widget.customer.billingAddress ??
              '')
          .trim();

  @override
  void dispose() {
    _paidController.dispose();
    _paidFocusNode.dispose();
    _previewScrollController.dispose();
    for (final controller in _quantityControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _setQuantity(_PreviewItem item, int quantity) {
    if (_createdOrderId != null) return;
    if (item.available != null && quantity > item.available!)
      quantity = item.available!.floor();
    if (quantity < 0) quantity = 0;
    setState(() {
      item.quantity = quantity;
      _error = null;
      _stockShortages = [];
    });
    final controller = _quantityControllerFor(item);
    controller.value = TextEditingValue(
      text: '$quantity',
      selection: TextSelection.collapsed(offset: '$quantity'.length),
    );
    widget.onQuantityChanged(item.product.id, quantity);
  }

  void _setManualQuantity(_PreviewItem item, String value) {
    if (value.trim().isEmpty) {
      _setQuantity(item, 0);
      return;
    }
    final quantity = int.tryParse(value.trim());
    if (quantity == null || quantity < 0 || _createdOrderId != null) return;
    _setQuantity(item, quantity);
  }

  Future<void> _handleBackPressed() async {
    if (!_submitting) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    if (_autoDelivering) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Saving the delivery. Please wait.')),
      );
      return;
    }

    final cancel = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Stop order creation?'),
        content: const Text(
          'The order is still being created. Do you want to stop it?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('No'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Yes'),
          ),
        ],
      ),
    );

    if (cancel == true && mounted) {
      _cancelRequested = true;
      Navigator.of(context).pop(false);
    }
  }

  Future<void> _cancelCreatedOrderIfNeeded(
    ApiProvider api,
    String? orderId,
  ) async {
    if (!_cancelRequested || orderId == null || orderId.trim().isEmpty) return;
    try {
      await api.cancelOrder(
        orderId: orderId,
        reason: 'Other',
        notes: 'Order creation cancelled by the user while processing.',
      );
    } catch (_) {
      // The original request may still be processing; there is no UI left
      // to report a cancellation failure after the user leaves this page.
    }
  }

  Future<void> _createOrder() async {
    if (_items.isEmpty || _submitting || _createdOrderId == '') return;
    final paid = _paid;
    if (_createdOrderId == null &&
        (paid == null || !paid.isFinite || paid < 0 || paid > _grandTotal)) {
      setState(
        () => _error =
            'Enter a payment between ₹ 0.00 and ${_money(_grandTotal)}.',
      );
      return;
    }
    setState(() {
      _submitting = true;
      _cancelRequested = false;
      _error = null;
      _stockShortages = [];
    });
    try {
      final api = ApiProviderScope.of(context);
      String? requestOrderId;
      bool assignmentConfirmed = false;
      if (_createdOrderId == null) {
        final paymentType = _apiPaymentType;
        final deliveryAddress = _deliveryAddress;
        final response = await api.createOrder(
          request: {
            'customer_id': widget.customer.id,
            'warehouse_id': _text(widget.warehouse, ['id', 'warehouse_id']),
            'order_date': _apiDate(widget.orderDate),
            'delivery_date': _apiDate(widget.deliveryDate),
            'fulfilment_method': widget.homeDelivery ? 'delivery' : 'pickup',
            'delivery_method': widget.homeDelivery
                ? 'home_delivery'
                : 'takeaway',
            if (widget.homeDelivery && deliveryAddress.isNotEmpty)
              'delivery_address': deliveryAddress,
            if (widget.deliveryPartner != null)
              'delivery_partner_id': widget.deliveryPartner!.id,
            'payment_type': paymentType,
            if (const {
              'cash',
              'credit',
              'upi',
              'card',
              'bank_transfer',
            }.contains(paymentType))
              'payment_method': paymentType,
            'payment_status': _paymentStatus(paid!),
            'payment_terms_days': paymentType == 'credit' ? 30 : 0,
            'source': 'office',
            'items': [
              for (final item in _items)
                {
                  'product_id': item.product.productId,
                  if (item.product.variantId.isNotEmpty)
                    'variant_id': item.product.variantId,
                  'quantity': item.quantity,
                  'unit_price': item.unitPrice,
                  'uom': item.product.unit,
                  'tax_rate': widget.customer.taxExempt == true
                      ? 0
                      : item.product.taxRate,
                  'discount_percent': 0,
                },
            ],
            'discount': _discount,
            'tax': _tax,
            'paid_amount': paid,
          },
        );
        requestOrderId = _orderId(response);
        if (widget.deliveryPartner != null) {
          _createdOrderId = requestOrderId;
          assignmentConfirmed = alreadyAssigned(
            response,
            widget.deliveryPartner!.id.toString(),
          );
          if (_createdOrderId!.isEmpty) {
            throw const ApiException(
              message: 'The server did not return an order ID.',
            );
          }
        }
        if (_cancelRequested) {
          await _cancelCreatedOrderIfNeeded(api, requestOrderId);
          return;
        }
        widget.onOrderCreated();
      }
      if (widget.deliveryPartner != null) {
        if (requestOrderId == null) {
          final current = await api.fetchOrderById(_createdOrderId!);
          assignmentConfirmed = alreadyAssigned(
            current,
            widget.deliveryPartner!.id.toString(),
          );
        }
        if (!assignmentConfirmed)
          await api.assignOrderDeliveryPartner(
            orderId: _createdOrderId!,
            deliveryPartnerId: widget.deliveryPartner!.id,
          );
        await _cancelCreatedOrderIfNeeded(api, _createdOrderId);
        if (_cancelRequested) return;
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        final shortages = _createdOrderId == null && error is ApiException
            ? _parseStockShortages(error.body ?? error.message)
            : <String>[];
        setState(() {
          _stockShortages = shortages;
          _error = _createdOrderId != null
              ? _createdOrderId!.isEmpty
                    ? 'Order created, but the server did not return an ID to assign the delivery partner.'
                    : 'Order created, but the delivery partner could not be assigned. Try the assignment again. ${error is ApiException ? _readOrderError(error.message) : ''}'
              : shortages.isNotEmpty
              ? 'Not enough stock in ${_text(widget.warehouse, ['name', 'warehouse_name'])} to create this order.'
              : error is ApiException
              ? _readOrderError(error.message)
              : 'Could not create the order. Please try again.';
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _previewScrollController.hasClients) {
            _previewScrollController.animateTo(
              0,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
            );
          }
        });
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _createOrderAndDeliver() async {
    if (_items.isEmpty || _submitting) return;
    final paid = _paid;
    if (paid == null || !paid.isFinite || paid < 0 || paid > _grandTotal) {
      setState(
        () => _error =
            'Enter a payment between ₹ 0.00 and ${_money(_grandTotal)}.',
      );
      return;
    }
    final paymentType = _apiPaymentType;
    final deliveryAddress = _deliveryAddress;
    final today = DateUtils.dateOnly(DateTime.now());
    final request = <String, dynamic>{
      'customer_id': widget.customer.id,
      'warehouse_id': _text(widget.warehouse, ['id', 'warehouse_id']),
      'order_date': _apiDate(widget.orderDate),
      // The server uses "now" for today, so only earlier dates are sent.
      if (DateUtils.dateOnly(widget.deliveryDate).isBefore(today))
        'delivery_date': _apiDate(widget.deliveryDate),
      'fulfilment_method': 'delivery',
      'delivery_method': 'home_delivery',
      if (deliveryAddress.isNotEmpty) 'delivery_address': deliveryAddress,
      'payment_type': paymentType,
      if (const {
        'cash',
        'credit',
        'upi',
        'card',
        'bank_transfer',
      }.contains(paymentType))
        'payment_method': paymentType,
      'payment_status': _paymentStatus(paid),
      'payment_terms_days': paymentType == 'credit' ? 30 : 0,
      'source': 'office',
      'items': [
        for (final item in _items)
          {
            'product_id': item.product.productId,
            if (item.product.variantId.isNotEmpty)
              'variant_id': item.product.variantId,
            'quantity': item.quantity,
            'unit_price': item.unitPrice,
            'uom': item.product.unit,
            'tax_rate': widget.customer.taxExempt == true
                ? 0
                : item.product.taxRate,
            'discount_percent': 0,
          },
      ],
      'discount': _discount,
      'tax': _tax,
      'paid_amount': paid,
    };
    final api = ApiProviderScope.of(context);
    final pending = widget.pendingDelivery;
    final key = pending.keyFor(jsonEncode(request));
    setState(() {
      _submitting = true;
      _autoDelivering = true;
      _cancelRequested = false;
      _error = null;
      _stockShortages = [];
    });
    try {
      for (var attempt = 1; ; attempt++) {
        try {
          await api.createOrderAndDeliver(
            request: request,
            idempotencyKey: key,
          );
          break;
        } on ApiException catch (error) {
          if (error.code != 'IDEMPOTENCY_IN_PROGRESS' || attempt >= 3) rethrow;
          await Future<void>.delayed(const Duration(seconds: 3));
          if (!mounted) return;
        }
      }
      pending.clear();
      if (!mounted) return;
      widget.onOrderCreated();
      Navigator.of(context).pop(true);
    } catch (error) {
      final status = error is ApiException ? error.statusCode : null;
      final code = error is ApiException ? error.code : null;
      // No answer (or a server fault) means the order may or may not exist.
      final unknown =
          error is! ApiException ||
          status == null ||
          status < 300 ||
          status >= 500 ||
          code == 'IDEMPOTENCY_IN_PROGRESS';
      // An expired session is retried with the same key after signing in.
      if (!unknown && status != 401) pending.clear();
      if (!mounted) return;
      final raw = error is ApiException ? error.body ?? error.message : '';
      final shortages = _parseStockShortages(raw);
      setState(() {
        _stockShortages = shortages;
        if (code == 'NOT_A_DELIVERY_PARTNER') _notDeliveryPartner = true;
        _error = shortages.isNotEmpty
            ? 'Not enough stock in ${_text(widget.warehouse, ['name', 'warehouse_name'])} to create this order.'
            : unknown
            ? 'We could not confirm that the order was saved. Tap Create Order & Delivery again to retry safely; it will not be created twice. Check Deliveries before changing the order.'
            : error.message;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _previewScrollController.hasClients) {
          _previewScrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          );
        }
      });
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
          _autoDelivering = false;
        });
      }
    }
  }

  String _orderId(Map<String, dynamic> response) {
    for (final source in [
      response,
      response['order'],
      response['sales_order'],
      response['data'],
    ]) {
      if (source is Map<String, dynamic>) {
        final id = _text(source, ['id', '_id', 'order_id', 'orderId']);
        if (id.isNotEmpty) return id;
      }
    }
    return '';
  }

  dynamic _errorDetail(String message) {
    try {
      final decoded = jsonDecode(message);
      if (decoded is Map<String, dynamic>) return decoded['detail'] ?? decoded;
      return decoded;
    } on FormatException {
      return message;
    }
  }

  List<String> _parseStockShortages(String message) {
    final detail = _errorDetail(message);
    if (detail is! Map || detail['error'] != 'INSUFFICIENT_STOCK') {
      return [];
    }
    final rows = detail['shortages'];
    if (rows is! List || rows.isEmpty) {
      return ['One or more selected products are out of stock.'];
    }
    return rows.whereType<Map>().map((row) {
      final id = row['product_id']?.toString();
      final vid = row['variant_id']?.toString() ?? '';
      final product = _items
          .where(
            (item) =>
                item.product.productId == id &&
                (vid.isEmpty || item.product.variantId == vid),
          )
          .firstOrNull;
      final name = row['product_name']?.toString().trim();
      final label = name != null && name.isNotEmpty
          ? name
          : product?.product.name ?? 'Product';
      final available = row['available_quantity']?.toString() ?? '0';
      final required = row['required_quantity']?.toString() ?? '1';
      return '$label: $available available, $required needed.';
    }).toList();
  }

  String _readOrderError(String message) {
    final detail = _errorDetail(message);
    if (detail is String && detail.trim().isNotEmpty) {
      return detail;
    }
    if (detail is Map) {
      for (final key in const ['message', 'error']) {
        final value = detail[key];
        if (value is String && value.trim().isNotEmpty) {
          return value.replaceAll('_', ' ');
        }
      }
    }
    return 'Could not create the order. Please check the details and try again.';
  }

  Widget _errorCard() => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: AppColors.deliveryRedSoft,
      border: Border.all(color: AppColors.statusInactiveBorder),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.error_outline, color: _red),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _error!,
                style: AppTextStyles.bodyStrong.copyWith(color: _red),
              ),
              for (final shortage in _stockShortages)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    shortage,
                    style: const TextStyle(color: AppColors.textPrimary),
                  ),
                ),
              if (_stockShortages.isNotEmpty) ...[
                const SizedBox(height: 6),
                const Text(
                  'Remove the unavailable product or ask your team to add stock.',
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Back to Edit'),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final address =
        widget.customer.deliveryAddress ??
        widget.customer.address ??
        widget.customer.billingAddress;
    final warehouseName = _text(widget.warehouse, ['name', 'warehouse_name']);
    return PopScope(
      canPop: !_submitting,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _submitting) {
          _handleBackPressed();
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.deliveryBackground,
        bottomNavigationBar: SafeArea(
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: const BoxDecoration(
              color: AppColors.surface,
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 52,
                    child: FilledButton.icon(
                      // While a delivery result is unknown, a normal create
                      // could produce a second order.
                      onPressed:
                          _items.isEmpty ||
                              _submitting ||
                              _stockShortages.isNotEmpty ||
                              _createdOrderId == '' ||
                              widget.pendingDelivery.isPending
                          ? null
                          : _createOrder,
                      icon: _submitting && !_autoDelivering
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.shopping_bag_outlined, size: 19),
                      label: Text(_submitLabel),
                      style: FilledButton.styleFrom(
                        backgroundColor: _green,
                        foregroundColor: AppColors.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                ),
                if (widget.directPartner != null) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: FilledButton.icon(
                        onPressed:
                            _items.isEmpty ||
                                _submitting ||
                                _stockShortages.isNotEmpty ||
                                _createdOrderId != null ||
                                _notDeliveryPartner ||
                                !_canDeliverNow
                            ? null
                            : _createOrderAndDeliver,
                        icon: _autoDelivering
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(
                                Icons.local_shipping_outlined,
                                size: 19,
                              ),
                        label: Text(
                          _autoDelivering
                              ? 'Completing...'
                              : 'Create Order & Delivery',
                          textAlign: TextAlign.center,
                        ),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          backgroundColor: const Color(0xFF1565C0),
                          foregroundColor: AppColors.surface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              DeliveryTopBar(
                title: 'Sales Order Preview',
                subtitle: 'Review order details before creating',
                leadingIcon: Icons.arrow_back_rounded,
                onLeadingTap: _handleBackPressed,
              ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ListView(
                      controller: _previewScrollController,
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
                      children: [
                        Text(
                          'Draft Sales Order',
                          style: AppTextStyles.screenHeading.copyWith(
                            color: _header,
                          ),
                        ),
                        if (widget.directPartner != null &&
                            !_canDeliverNow) ...[
                          const SizedBox(height: 6),
                          const Text(
                            'To use Create Order & Delivery, set the delivery date to today.',
                          ),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          _errorCard(),
                        ],
                        const SizedBox(height: 12),
                        _card(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              CircleAvatar(
                                radius: 24,
                                backgroundColor: AppColors.deliveryGreenSoft,
                                child: const Icon(
                                  Icons.storefront_outlined,
                                  color: _green,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      widget.customer.name,
                                      style: AppTextStyles.cardTitle,
                                    ),
                                    if (address != null && address.isNotEmpty)
                                      Text(
                                        address,
                                        style: AppTextStyles.body.copyWith(
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        _card(
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceSoft,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  children: [
                                    _summaryIcon(Icons.receipt_long_outlined),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'Order Summary',
                                        style: AppTextStyles.sectionHeading
                                            .copyWith(color: AppColors.primary),
                                      ),
                                    ),
                                    Text(
                                      '${_items.length} ${_items.length == 1 ? 'item' : 'items'}',
                                      style: AppTextStyles.bodyStrong.copyWith(
                                        color: _green,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 12),
                              _productTable(),
                              const Divider(
                                height: 24,
                                color: AppColors.border,
                              ),
                              _summaryRow(
                                'Subtotal',
                                _money(_subtotal),
                                icon: Icons.sell_outlined,
                              ),
                              _summaryRow(
                                'Tax',
                                _money(_tax),
                                icon: Icons.receipt_long_outlined,
                              ),
                              _summaryRow(
                                'Discount',
                                '− ${_money(_discount)}',
                                icon: Icons.percent_rounded,
                                color: _green,
                              ),
                              const Divider(
                                height: 18,
                                color: AppColors.border,
                              ),
                              _summaryRow(
                                'Total',
                                _money(_total),
                                icon: Icons.account_balance_wallet_outlined,
                                strong: true,
                              ),
                              _summaryRow(
                                'Previous Balance',
                                '+ ${_money(_previousBalance)}',
                                icon: Icons.receipt_long_outlined,
                              ),
                              _summaryRow(
                                'Grand Total',
                                _money(_grandTotal),
                                icon: Icons.shopping_bag_outlined,
                                highlight: true,
                                color: AppColors.primary,
                                strong: true,
                              ),
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceSoft,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  children: [
                                    _summaryIcon(Icons.payments_outlined),
                                    const SizedBox(width: 10),
                                    const Expanded(
                                      child: Text(
                                        'Paid Amount',
                                        style: AppTextStyles.bodyStrong,
                                      ),
                                    ),
                                    Flexible(
                                      child: TextField(
                                        controller: _paidController,
                                        focusNode: _paidFocusNode,
                                        readOnly: _createdOrderId != null,
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                              decimal: true,
                                            ),
                                        textAlign: TextAlign.right,
                                        style: AppTextStyles.bodyStrong,
                                        decoration: InputDecoration(
                                          hintText: _paidFocusNode.hasFocus
                                              ? null
                                              : '0',
                                          prefixText: '₹ ',
                                          prefixStyle: const TextStyle(
                                            color: _green,
                                          ),
                                          filled: true,
                                          fillColor: AppColors.surface,
                                          isDense: true,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 9,
                                              ),
                                          border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                            borderSide: const BorderSide(
                                              color: AppColors.border,
                                            ),
                                          ),
                                          enabledBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                            borderSide: const BorderSide(
                                              color: AppColors.border,
                                            ),
                                          ),
                                          focusedBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                            borderSide: const BorderSide(
                                              color: _green,
                                              width: 1.5,
                                            ),
                                          ),
                                        ),
                                        onTap: () => setState(() {
                                          _error = null;
                                        }),
                                        onChanged: (_) =>
                                            setState(() => _error = null),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),
                              _summaryRow(
                                'Balance',
                                _money(_grandTotal - (_paid ?? 0)),
                                icon: Icons.account_balance_wallet_outlined,
                                color: _red,
                                strong: true,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        _card(
                          child: Column(
                            children: [
                              _detailRow('Order Date', _date(widget.orderDate)),
                              _detailRow(
                                'Delivery Date',
                                _date(widget.deliveryDate),
                              ),
                              _detailRow('Warehouse', warehouseName),
                              _detailRow('Payment Type', widget.paymentType),
                              _detailRow(
                                'Delivery Method',
                                widget.homeDelivery
                                    ? 'Home Delivery'
                                    : 'Takeaway / Self Pickup',
                              ),
                              _detailRow(
                                'Order Delivery By',
                                widget.deliveryPartner?.name ??
                                    (widget.homeDelivery
                                        ? 'Home Delivery'
                                        : 'Self Pickup'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card({required Widget child}) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.border),
    ),
    child: child,
  );

  Widget _summaryIcon(IconData icon) => Container(
    width: 34,
    height: 34,
    decoration: const BoxDecoration(
      color: AppColors.adminSidebarBg,
      shape: BoxShape.circle,
    ),
    child: Icon(icon, size: 20, color: AppColors.primary),
  );

  Widget _summaryRow(
    String label,
    String value, {
    required IconData icon,
    Color? color,
    bool strong = false,
    bool highlight = false,
  }) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    decoration: BoxDecoration(
      color: highlight ? AppColors.surfaceSoft : null,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      children: [
        _summaryIcon(icon),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style:
                (strong ? AppTextStyles.bodyStrong : AppTextStyles.fieldLabel)
                    .copyWith(color: color ?? AppColors.textPrimary),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: highlight
                  ? AppTextStyles.importantNumber.copyWith(
                      color: color ?? AppColors.textPrimary,
                    )
                  : (strong
                            ? AppTextStyles.bodyStrong
                            : AppTextStyles.fieldLabel)
                        .copyWith(color: color ?? AppColors.textPrimary),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _detailRow(String label, String value, {Color? color}) => Container(
    padding: const EdgeInsets.symmetric(vertical: 10),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: AppColors.border, width: 0.7)),
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: AppTextStyles.small.copyWith(
              color: color ?? AppColors.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: AppTextStyles.smallStrong.copyWith(
              color: color ?? AppColors.textPrimary,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _productTable() => LayoutBuilder(
    builder: (context, constraints) => constraints.maxWidth < 500
        ? _compactProducts()
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: constraints.maxWidth < 360 ? 360 : constraints.maxWidth,
              child: Column(
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 4,
                          child: Text(
                            'Product',
                            style: AppTextStyles.bodyStrong,
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            'Qty',
                            textAlign: TextAlign.center,
                            style: AppTextStyles.bodyStrong,
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            'Unit Price',
                            textAlign: TextAlign.right,
                            style: AppTextStyles.bodyStrong,
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text(
                            'Total',
                            textAlign: TextAlign.right,
                            style: AppTextStyles.bodyStrong,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: AppColors.border),
                  for (final item in _items) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 4,
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 34,
                                  height: 38,
                                  child: item.product.image.isEmpty
                                      ? const Icon(
                                          Icons.inventory_2_outlined,
                                          color: _green,
                                        )
                                      : Image(image: appImage(item.product.image),
                                          fit: BoxFit.contain,
                                          errorBuilder: (_, error, stack) =>
                                              const Icon(
                                                Icons.inventory_2_outlined,
                                                color: _green,
                                              ),
                                        ),
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.product.name,
                                        style: AppTextStyles.bodyStrong,
                                      ),
                                      if (item.product.sku.isNotEmpty)
                                        Text(
                                          'SKU: ${item.product.sku}',
                                          style: AppTextStyles.body.copyWith(
                                            color: AppColors.textMuted,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                InkWell(
                                  onTap: _createdOrderId == null
                                      ? () => _setQuantity(
                                          item,
                                          item.quantity - 1,
                                        )
                                      : null,
                                  child: const Icon(Icons.remove, size: 16),
                                ),
                                SizedBox(
                                  width: _quantityFieldWidth(item.quantity),
                                  child: TextField(
                                    controller: _quantityControllerFor(item),
                                    keyboardType: TextInputType.number,
                                    textAlign: TextAlign.center,
                                    enabled: _createdOrderId == null,
                                    cursorWidth: 1.5,
                                    style: AppTextStyles.bodyStrong,
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      isCollapsed: true,
                                      contentPadding: EdgeInsets.zero,
                                      border: InputBorder.none,
                                    ),
                                    onChanged: (value) =>
                                        _setManualQuantity(item, value),
                                    onEditingComplete: () {
                                      final value = int.tryParse(
                                        _quantityControllerFor(
                                          item,
                                        ).text.trim(),
                                      );
                                      if (value != null) {
                                        _setQuantity(item, value);
                                      }
                                      FocusScope.of(context).unfocus();
                                    },
                                  ),
                                ),
                                InkWell(
                                  onTap: _createdOrderId == null
                                      ? () => _setQuantity(
                                          item,
                                          item.quantity + 1,
                                        )
                                      : null,
                                  child: const Icon(
                                    Icons.add,
                                    size: 16,
                                    color: _green,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(
                              _money(item.unitPrice),
                              textAlign: TextAlign.right,
                              style: AppTextStyles.body,
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text(
                              _money(item.unitPrice * item.quantity),
                              textAlign: TextAlign.right,
                              style: AppTextStyles.bodyStrong,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1, color: AppColors.border),
                  ],
                  if (_items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'No products selected. Go back to add products.',
                      ),
                    ),
                ],
              ),
            ),
          ),
  );

  Widget _compactProducts() => Column(
    children: [
      if (_items.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text('No products selected. Go back to add products.'),
        ),
      for (final item in _items) ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: item.product.image.isEmpty
                        ? const Icon(
                            Icons.inventory_2_outlined,
                            size: 22,
                            color: _green,
                          )
                        : Image(image: appImage(item.product.image),
                            fit: BoxFit.contain,
                            errorBuilder: (_, error, stack) => const Icon(
                              Icons.inventory_2_outlined,
                              size: 22,
                              color: _green,
                            ),
                          ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.product.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.secondaryStrong.copyWith(
                            height: 1.2,
                          ),
                        ),
                        if (item.product.sku.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            'SKU: ${item.product.sku}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.small.copyWith(
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                        const SizedBox(height: 2),
                        Text(
                          '${_money(item.unitPrice)} / ${item.product.unit}',
                          style: AppTextStyles.small.copyWith(
                            color: AppColors.textSecondary,
                          ),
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
                    child: Text(
                      _money(item.unitPrice * item.quantity),
                      style: AppTextStyles.smallStrong.copyWith(color: _green),
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Remove one ${item.product.name}',
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.surfaceSoft,
                      foregroundColor: AppColors.primary,
                    ),
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    onPressed: _createdOrderId == null
                        ? () => _setQuantity(item, item.quantity - 1)
                        : null,
                    icon: const Icon(Icons.remove, size: 16),
                  ),
                  SizedBox(
                    width: _quantityFieldWidth(item.quantity),
                    child: TextField(
                      controller: _quantityControllerFor(item),
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      enabled: _createdOrderId == null,
                      cursorWidth: 1.5,
                      style: AppTextStyles.secondaryStrong,
                      decoration: const InputDecoration(
                        isDense: true,
                        isCollapsed: true,
                        contentPadding: EdgeInsets.zero,
                        border: InputBorder.none,
                      ),
                      onChanged: (value) => _setManualQuantity(item, value),
                      onEditingComplete: () {
                        final value = int.tryParse(
                          _quantityControllerFor(item).text.trim(),
                        );
                        if (value != null) _setQuantity(item, value);
                        FocusScope.of(context).unfocus();
                      },
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Add one ${item.product.name}',
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.deliveryGreenSoft,
                      foregroundColor: _green,
                    ),
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    onPressed: _createdOrderId == null
                        ? () => _setQuantity(item, item.quantity + 1)
                        : null,
                    icon: const Icon(Icons.add, size: 16),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: AppColors.border),
      ],
    ],
  );
}

class _OrderProduct {
  final String id, name, sku, unit, category, image;
  final double price;
  final double taxRate;
  final double? stock;
  final String? label;
  final List<_OrderProduct> variants;
  bool get isGroup => variants.isNotEmpty;
  String get productId => id.split('::').first;
  String get variantId => id.contains('::') ? id.split('::').last : '';
  static List? _variantList(Map<String, dynamic> d) {
    final raw = d['variants'] ?? d['variations'] ?? d['product_variants'];
    return raw is List ? raw : null;
  }

  static bool needsVariantDetail(Map<String, dynamic> row) {
    final count =
        int.tryParse('${row['variant_count'] ?? row['variants_count']}') ?? 0;
    final flagged =
        row['has_variants'] == true || row['hasVariants'] == true || count > 0;
    return flagged && (_variantList(row)?.isEmpty ?? true);
  }

  const _OrderProduct(
    this.id,
    this.name,
    this.sku,
    this.unit,
    this.category,
    this.image,
    this.price,
    this.stock,
    this.taxRate, {
    this.label,
    this.variants = const [],
  });

  String get availabilityLabel {
    final available = stock;
    if (available == null) return 'Availability: Checked on order';
    if (available <= 0) return 'Availability: 0';
    final quantity = available == available.truncateToDouble()
        ? available.toStringAsFixed(0)
        : available.toString();
    return 'Availability: $quantity';
  }

  Color get availabilityColor {
    final available = stock;
    if (available == null) return AppColors.textLightMuted;
    if (available <= 0) return AppColors.red;
    if (available <= 10) return Colors.deepOrange;
    return AppColors.deliveryGreen;
  }

  factory _OrderProduct.fromJson(Map<String, dynamic> json) {
    final nested = json['product'];
    final data = nested is Map<String, dynamic> ? {...json, ...nested} : json;
    final category = data['category'];
    final base = _OrderProduct(
      _text(data, ['id', '_id', 'product_id']),
      _text(data, ['name', 'product_name', 'title']),
      _text(data, ['sku', 'SKU', 'product_sku']),
      _text(data, ['uom', 'unit', 'base_unit'], fallback: 'unit'),
      category is Map<String, dynamic>
          ? _text(category, ['name'])
          : _text(data, ['category_name', 'category']),
      productImageUrlFromJson(data) ?? '',
      double.tryParse(
            _text(data, [
              'selling_price',
              'price',
              'sellingPrice',
              'unit_price',
              'mrp',
            ]),
          ) ??
          0,
      readStock(data),
      readTaxRate(data),
    );
    final raw = _variantList(data);
    if (raw == null) return base;
    final kids = <_OrderProduct>[];
    for (final item in raw.whereType<Map>()) {
      final v = Map<String, dynamic>.from(item);
      if (v['is_active'] == false || v['status'] == 'inactive') continue;
      final vid = _text(v, ['id', '_id', 'variant_id']);
      if (vid.isEmpty) continue;
      final code = _text(v, ['variant_id', 'variant_code', 'code']);
      final title = _text(v, [
        'variant_name',
        'name',
        'label',
        'size',
        'title',
        'value',
      ], fallback: code.isEmpty ? vid : code);
      final sku = _text(v, ['variant_sku', 'sku', 'SKU']);
      kids.add(
        _OrderProduct(
          '${base.id}::$vid',
          '${base.name} / $title',
          [
            sku,
            if (code.isNotEmpty && code != sku && code != vid) code,
          ].where((t) => t.isNotEmpty).join(' · '),
          _text(v, ['uom', 'unit'], fallback: base.unit),
          base.category,
          productImageUrlFromJson(v) ?? base.image,
          double.tryParse(
                _text(v, [
                  'selling_price',
                  'sellingPrice',
                  'price',
                  'unit_price',
                  'mrp',
                ]),
              ) ??
              base.price,
          readStock(v),
          readTaxRate(v) > 0 ? readTaxRate(v) : base.taxRate,
          label: title,
        ),
      );
    }
    if (kids.isEmpty) return base;
    return _OrderProduct(
      base.id,
      base.name,
      base.sku,
      base.unit,
      base.category,
      base.image,
      base.price,
      base.stock,
      base.taxRate,
      variants: kids,
    );
  }

  static double readTaxRate(Map<String, dynamic> data) {
    for (final key in const ['tax', 'tax_rate', 'taxRate', 'gst', 'gst_rate']) {
      final rate = double.tryParse(data[key]?.toString() ?? '');
      if (rate != null && rate.isFinite && rate >= 0) return rate;
    }
    return 0;
  }

  static double? readStock(Map<String, dynamic> data) {
    for (final key in const [
      'available_stock',
      'available_quantity',
      'stock_quantity',
      'stock',
      'current_stock',
      'currentStock',
      'inventory',
      'total_inventory',
      'totalInventory',
      'total_stock',
      'totalStock',
    ]) {
      final value = double.tryParse(data[key]?.toString() ?? '');
      if (value != null && value.isFinite) return value;
    }
    return null;
  }
}

String _text(
  Map<String, dynamic> data,
  List<String> keys, {
  String fallback = '',
}) {
  for (final key in keys) {
    final value = data[key];
    if (value != null && value is! Map && value.toString().trim().isNotEmpty) {
      return value.toString().trim();
    }
  }
  return fallback;
}
