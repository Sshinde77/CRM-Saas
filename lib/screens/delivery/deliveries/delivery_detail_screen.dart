import '../../../widgets/app_image.dart';
import 'package:flutter/material.dart';

import '../../../widgets/app_skeleton.dart';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../constants/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../models/delivery_detail_model.dart';
import '../../../providers/api_provider.dart';
import '../../../services/api_service.dart';
import '../../../utils/product_image_url.dart';
import '../../../widgets/delivery/delivery_image_upload_field.dart';
import '../../../widgets/delivery/order_progress_tracker.dart';
import '../../../widgets/delivery/delivery_top_bar.dart';

class DeliveryDetailScreen extends StatefulWidget {
  final String deliveryId;

  final Future<XFile?> Function()? pickProof;
  const DeliveryDetailScreen({
    super.key,
    required this.deliveryId,
    this.pickProof,
  });

  @override
  State<DeliveryDetailScreen> createState() => _DeliveryDetailScreenState();
}

class _DeliveryDetailScreenState extends State<DeliveryDetailScreen> {
  final ImagePicker _imagePicker = ImagePicker();
  final TextEditingController _paidAmountController = TextEditingController();
  Future<DeliveryDetail>? _future;
  DeliveryDetail? _delivery;
  DeliveryCapacity? _capacity;
  String _customerProfileImageUrl = '';
  String _paymentType = 'Cash';
  Uint8List? _deliveryConfirmation;
  Uint8List? _paymentConfirmation;
  String? _deliveryConfirmationName;
  String? _paymentConfirmationName;
  bool _isActionBusy = false;
  final Map<String, int> _deliveryQuantities = {};
  bool _sendingInvoice = false;
  final Set<String> _resendingPaymentIds = {};
  List<Map<String, dynamic>> _orderPayments = [];
  bool _hasInvoice = false;
  bool _whatsAppAvailable = true;
  String _whatsAppUnavailableReason = '';

  @override
  void dispose() {
    _paidAmountController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _future ??= _load();
  }

  Future<DeliveryDetail> _load() async {
    final provider = ApiProviderScope.of(context);
    final detail = await provider.fetchDeliveryById(widget.deliveryId);
    DeliveryCapacity? capacity;
    if (detail.status == 'in_transit' ||
        detail.status == 'partially_delivered') {
      capacity = await provider.fetchDeliveryCapacity(detail.id);
    }
    final customerProfileImageUrl = detail.customerProfileImageUrl.isNotEmpty
        ? detail.customerProfileImageUrl
        : await _resolveCustomerProfileImageUrl(provider, detail);
    if (mounted) {
      setState(() {
        _delivery = detail;
        _capacity = capacity;
        _customerProfileImageUrl = customerProfileImageUrl;
        final isCompleted =
            detail.status == 'delivered' || detail.status == 'completed';
        for (final item in detail.items) {
          _deliveryQuantities[item.id] = isCompleted
              ? item.delivered
              : capacity?.itemsById[item.id]?.ownRemaining ??
                    mathMax(0, item.loaded - item.delivered);
        }
      });
      _loadWhatsAppData(detail);
    }
    return detail;
  }

  Future<void> _loadWhatsAppData(DeliveryDetail delivery) async {
    final orderNumber = delivery.orderNumber.trim();
    if (orderNumber.isEmpty) return;
    if (delivery.status != 'delivered' && delivery.status != 'completed')
      return;

    final provider = ApiProviderScope.of(context);
    List<Map<String, dynamic>> historyPayments = [];

    // Step 1: WhatsApp history — get available flag + payment IDs from past sends.
    try {
      final history = await provider.fetchOrderWhatsAppHistory(orderNumber);
      if (!mounted) return;
      final available = history['available'] == true;
      final unavailableReason = (history['unavailable_reason'] ?? '')
          .toString();
      final messages = history['messages'];
      final msgList = messages is List ? messages : <dynamic>[];

      final seenIds = <String>{};
      for (final msg in msgList) {
        if (msg is! Map) continue;
        if ((msg['kind'] ?? '').toString() != 'receipt') continue;
        final pid = (msg['payment_id'] ?? '').toString().trim();
        if (pid.isEmpty || seenIds.contains(pid)) continue;
        seenIds.add(pid);
        historyPayments.add({'id': pid, 'payment_id': pid});
      }

      if (mounted) {
        setState(() {
          _whatsAppAvailable = available;
          _whatsAppUnavailableReason = unavailableReason;
          _hasInvoice = true;
          if (_orderPayments.isEmpty) _orderPayments = historyPayments;
        });
      }
    } catch (_) {
      // History fetch failed — keep defaults (available=true, show card).
    }

    // Step 2: Order detail — enrich with payment amounts and methods.
    try {
      final response = await provider.fetchOrderById(orderNumber);
      if (!mounted) return;
      final nested = _readMap(response, const [
        'order',
        'sales_order',
        'salesOrder',
        'data',
      ]);
      final order = nested.isEmpty
          ? response
          : <String, dynamic>{...response, ...nested};
      final orderId = _readString(order, const ['id', 'order_id']);
      final invoiceId = _readString(order, const ['invoice_id', 'invoiceId']);
      final rawPayments = order['payments'];
      final allPayments = rawPayments is List ? rawPayments : <dynamic>[];
      final filtered = allPayments
          .where((p) {
            if (p is! Map) return false;
            final pOrderId = (p['order_id'] ?? '').toString().trim();
            return pOrderId.isEmpty ||
                pOrderId == orderId ||
                pOrderId == orderNumber;
          })
          .map((p) => Map<String, dynamic>.from(p as Map))
          .toList();
      if (!mounted) return;
      setState(() {
        if (invoiceId.isNotEmpty) _hasInvoice = true;
        // Prefer order-detail payments (richer data); fall back to history.
        if (filtered.isNotEmpty) _orderPayments = filtered;
      });
    } catch (_) {
      // Order detail is optional — history payments are already loaded above.
    }
  }

  Future<void> _sendInvoice() async {
    final delivery = _delivery;
    if (delivery == null || _sendingInvoice) return;
    setState(() => _sendingInvoice = true);
    try {
      final result = await ApiProviderScope.of(
        context,
      ).resendDeliveryOrderInvoice(orderId: delivery.orderNumber);
      if (!mounted) return;
      final status = (result['status'] ?? '').toString().toLowerCase();
      _showSnack(
        switch (status) {
          'sent' => 'Invoice sent on WhatsApp.',
          'queued' => 'Invoice queued — it will be sent shortly.',
          _ => result['error']?.toString().isNotEmpty == true
              ? result['error'].toString()
              : 'Invoice was not sent.',
        },
        isError: status != 'sent' && status != 'queued',
      );
    } on ApiException catch (e) {
      if (mounted) {
        _showSnack(
          e.code == 'RESEND_TOO_SOON' || e.statusCode == 429
              ? 'Invoice was just sent. Please wait a few seconds before sending again.'
              : e.message,
          isError: true,
        );
      }
    } catch (e) {
      if (mounted) _showSnack(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _sendingInvoice = false);
    }
  }

  Future<void> _resendReceipt(String paymentId) async {
    final delivery = _delivery;
    if (delivery == null || _resendingPaymentIds.contains(paymentId)) return;
    setState(() => _resendingPaymentIds.add(paymentId));
    try {
      final result = await ApiProviderScope.of(
        context,
      ).resendOrderReceipt(orderId: delivery.orderNumber, paymentId: paymentId);
      if (!mounted) return;
      final status = (result['status'] ?? '').toString().toLowerCase();
      _showSnack(switch (status) {
        'sent' => 'Receipt sent on WhatsApp.',
        'queued' => 'Receipt queued — it will be sent shortly.',
        _ =>
          result['error']?.toString().isNotEmpty == true
              ? result['error'].toString()
              : 'Receipt was not sent.',
      }, isError: status != 'sent' && status != 'queued');
    } on ApiException catch (e) {
      if (mounted) _showSnack(e.message, isError: true);
    } catch (e) {
      if (mounted) _showSnack(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _resendingPaymentIds.remove(paymentId));
    }
  }

  Future<String> _resolveCustomerProfileImageUrl(
    ApiProvider provider,
    DeliveryDetail detail,
  ) async {
    final orderNumber = detail.orderNumber.trim();
    if (orderNumber.isEmpty) return '';

    final List<Map<String, dynamic>> orders;
    try {
      orders = await provider.fetchOrders(search: orderNumber);
    } catch (_) {
      return '';
    }
    for (final order in orders) {
      final orderMap = _readMap(order, const [
        'order',
        'order_details',
        'orderDetails',
      ]);
      final source = orderMap.isEmpty
          ? order
          : <String, dynamic>{...order, ...orderMap};
      final foundOrderNumber = _readString(source, const [
        'order_number',
        'orderNumber',
        'orderNo',
        'number',
        'sales_order_number',
      ]);
      if (foundOrderNumber != orderNumber) continue;

      final customer = _readMap(source, const [
        'customer',
        'customer_details',
        'customerDetails',
      ]);
      final photoUrl = _customerPhotoUrlFromMaps(source, customer);
      if (photoUrl.isNotEmpty) return photoUrl;
    }
    return '';
  }

  Future<void> _refresh() async {
    final request = _load();
    setState(() {
      _future = request;
    });
    await request;
  }

  Future<void> _downloadChallan() async {
    final delivery = _delivery;
    if (delivery == null || _isActionBusy) return;
    setState(() => _isActionBusy = true);
    try {
      final bytes = await ApiProviderScope.of(
        context,
      ).downloadDeliveryChallan(delivery.id);
      _showSnack('Delivery challan downloaded (${bytes.length} bytes).');
    } catch (error) {
      _showSnack(_cleanError(error), isError: true);
    } finally {
      if (mounted) setState(() => _isActionBusy = false);
    }
  }

  Future<void> _runPrimaryAction() async {
    final provider = ApiProviderScope.of(context);
    final delivery = _delivery;
    if (delivery == null || _isActionBusy) return;
    switch (delivery.status) {
      case 'pending':
      case 'planned':
      case 'assigned':
        await _runStatusAction(
          title: 'Accept Delivery',
          message: 'Accept this delivery assignment?',
          action: (provider) => provider.acceptDelivery(delivery.id),
          successMessage: 'Delivery accepted.',
        );
        return;
      case 'accepted':
        switch (delivery.internalStatus) {
          case 'loaded':
            await _runStatusAction(
              title: 'Start Delivery',
              message: 'Start this delivery and mark it in transit?',
              action: (provider) => provider.dispatchDelivery(delivery.id),
              successMessage: 'Delivery is now in transit.',
            );
            return;
          case 'ready':
            await _runStatusAction(
              title: 'Load Delivery',
              message: 'Confirm that all items are loaded in the vehicle?',
              action: (provider) => provider.loadDelivery(delivery.id),
              successMessage: 'Delivery loaded.',
            );
            return;
          default:
            await _runStatusAction(
              title: 'Ready for Delivery',
              message:
                  'Confirm that the items are picked and ready for delivery?',
              action: (provider) async {
                final remaining = delivery.items
                    .where((item) => item.planned > item.picked)
                    .toList();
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
                return provider.markDeliveryReady(delivery.id);
              },
              successMessage: 'Delivery is ready.',
            );
            return;
        }
      case 'ready':
        await _runStatusAction(
          title: 'Load Delivery',
          message: 'Confirm that all items are loaded in the vehicle?',
          action: (provider) => provider.loadDelivery(delivery.id),
          successMessage: 'Delivery loaded.',
        );
        return;
      case 'loaded':
        await _runStatusAction(
          title: 'Start Delivery',
          message: 'Start this delivery and mark it in transit?',
          action: (provider) => provider.dispatchDelivery(delivery.id),
          successMessage: 'Delivery is now in transit.',
        );
        return;
    }
    if (delivery.status != 'in_transit' &&
        delivery.status != 'partially_delivered') {
      return;
    }
    // Guard: backend transitions on internal_status, not status.
    // If the vehicle was loaded but never dispatched, dispatch first.
    if (delivery.internalStatus == 'loaded') {
      await _runStatusAction(
        title: 'Start Delivery',
        message:
            'The vehicle has been loaded but not yet dispatched. Start the delivery first?',
        action: (provider) => provider.dispatchDelivery(delivery.id),
        successMessage: 'Delivery is now in transit.',
      );
      return;
    }
    if (delivery.items.isEmpty ||
        delivery.items.any((item) => item.id.isEmpty) ||
        !delivery.items.any((item) => item.loaded > 0)) {
      _showSnack(
        'This delivery has no loaded items to confirm.',
        isError: true,
      );
      return;
    }
    final raw = _paidAmountController.text.trim();
    final paidAmount = raw.isEmpty ? 0.0 : double.tryParse(raw);
    if (paidAmount == null ||
        !paidAmount.isFinite ||
        paidAmount < 0 ||
        (raw.isNotEmpty && !RegExp(r'^\d+(?:\.\d{1,2})?$').hasMatch(raw)) ||
        (delivery.hasAmountDue &&
            paidAmount > 0 &&
            paidAmount > delivery.amountDue)) {
      _showSnack(
        'Enter a valid payment within the outstanding balance.',
        isError: true,
      );
      return;
    }
    if (!_deliveryQuantities.values.any((q) => q > 0)) {
      _showSnack('Enter at least one delivered quantity.', isError: true);
      return;
    }
    if (_deliveryConfirmation == null ||
        (paidAmount > 0 && _paymentConfirmation == null)) {
      _showSnack(
        _deliveryConfirmation == null
            ? 'Add delivery confirmation first.'
            : 'Add proof of payment first.',
        isError: true,
      );
      return;
    }
    final ok = await _confirmDialog(
      title: 'Confirm Delivery',
      message: 'Confirm this delivery and update delivered item quantities?',
    );
    if (ok != true || !mounted || _isActionBusy) return;

    setState(() => _isActionBusy = true);
    try {
      final deliveryProof = await provider.uploadGenericFile(
        fileBytes: _deliveryConfirmation!,
        fileName: _deliveryConfirmationName ?? 'delivery-proof.jpg',
      );
      final paymentProof = paidAmount == 0
          ? null
          : await provider.uploadGenericFile(
              fileBytes: _paymentConfirmation!,
              fileName: _paymentConfirmationName ?? 'payment-proof.jpg',
            );

      await _submitDeliveryAction(
        delivery,
        payload: {
          'pod_photo_file_ids': [deliveryProof.fileId],
          'delivery_proof_url': deliveryProof.url ?? deliveryProof.fileId,
          if (paymentProof != null)
            'payment_proof_url': paymentProof.url ?? paymentProof.fileId,
          'payment_amount': paidAmount,
          'payment_method': _paymentType,
          'items': [
            for (final item in delivery.items)
              {
                'delivery_item_id': item.id,
                'delivered_quantity':
                    _deliveryQuantities[item.id] ?? item.delivered,
                if (_capacity?.itemsById[item.id] case final itemCapacity?)
                  'expected_max': itemCapacity.maxAllowedDelivery,
              },
          ],
        },
        successMessage: 'Delivery confirmed.',
        successMessageBuilder: (response) {
          final collection =
              response['collection'] ??
              response['payment_collection'] ??
              response['payment'];
          if (paidAmount > 0 && collection == null) {
            return 'Delivery confirmed. Payment was submitted but not recorded — contact support.';
          }
          if (collection != null) {
            return 'Delivery confirmed. Payment ${_formatMoney(paidAmount)} collected. Check Completed for final confirmation.';
          }
          return 'Delivery confirmed.';
        },
      );
    } catch (error) {
      _showSnack(_cleanError(error), isError: true);
    } finally {
      if (mounted) setState(() => _isActionBusy = false);
    }
  }

  Future<void> _runStatusAction({
    required String title,
    required String message,
    required Future<Map<String, dynamic>> Function(ApiProvider provider) action,
    required String successMessage,
  }) async {
    final provider = ApiProviderScope.of(context);
    final delivery = _delivery;
    if (delivery == null) return;
    if (await _confirmDialog(title: title, message: message) != true) return;
    setState(() => _isActionBusy = true);
    try {
      await action(provider);
      if (!mounted) return;
      await _refresh();
      _showSnack(successMessage);
    } catch (error) {
      _showSnack(_cleanError(error), isError: true);
    } finally {
      if (mounted) setState(() => _isActionBusy = false);
    }
  }

  Future<void> _pickConfirmation({required bool deliveryProof}) async {
    final image = widget.pickProof != null
        ? await widget.pickProof!()
        : await showDeliveryImageSourcePicker(
            context: context,
            picker: _imagePicker,
            title: 'Add confirmation image',
          );
    if (image == null) return;
    try {
      final bytes = await image.readAsBytes();
      if (!mounted) return;
      setState(() {
        if (deliveryProof) {
          _deliveryConfirmation = bytes;
          _deliveryConfirmationName = image.name;
        } else {
          _paymentConfirmation = bytes;
          _paymentConfirmationName = image.name;
        }
      });
    } catch (error) {
      _showSnack('Could not add image: ${_cleanError(error)}', isError: true);
    }
  }

  Future<void> _markFailed() async {
    final delivery = _delivery;
    if (delivery == null || _isActionBusy) return;
    final reason = await _failureReasonDialog();
    if (reason == null || reason.trim().isEmpty) return;

    await _submitDeliveryAction(
      delivery,
      payload: {
        'failed': true,
        'failure_reason': reason.trim(),
        'notes': reason.trim(),
      },
      successMessage: 'Delivery marked as failed.',
    );
  }

  Future<void> _submitDeliveryAction(
    DeliveryDetail delivery, {
    required Map<String, dynamic> payload,
    required String successMessage,
    String Function(Map<String, dynamic> response)? successMessageBuilder,
  }) async {
    setState(() => _isActionBusy = true);
    try {
      final result = await ApiProviderScope.of(
        context,
      ).confirmDelivery(deliveryId: delivery.id, payload: payload);
      if (!mounted) return;
      _paidAmountController.clear();
      _deliveryConfirmation = null;
      _paymentConfirmation = null;
      _deliveryQuantities.clear();
      try {
        await _refresh();
      } catch (_) {
        if (mounted) {
          _showSnack(
            'Delivery saved. Reopen the delivery to check its new status before continuing.',
          );
          Navigator.of(context).pop(true);
        }
        return;
      }
      if (!mounted) return;
      _showSnack(
        successMessageBuilder != null
            ? successMessageBuilder(result)
            : successMessage,
      );
    } catch (error) {
      if (delivery.status == 'in_transit' ||
          delivery.status == 'partially_delivered') {
        try {
          await _refresh();
        } catch (_) {
          // Keep the original confirmation error visible to the user.
        }
      }
      final message = error is ApiException && error.statusCode == 409
          ? 'Available quantity changed. Limits were refreshed; please review and confirm again.'
          : _cleanError(error);
      _showSnack(message, isError: true);
    } finally {
      if (mounted) setState(() => _isActionBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7FAF8),
      body: SafeArea(
        bottom: false,
        child: FutureBuilder<DeliveryDetail>(
          future: _future,
          builder: (context, snapshot) {
            final delivery = snapshot.data ?? _delivery;
            return Column(
              children: [
                DeliveryTopBar(
                  title: 'Delivery Details',
                  subtitle: delivery?.orderNumber ?? 'View delivery status',
                  leadingIcon: Icons.arrow_back_rounded,
                  onLeadingTap: () => Navigator.of(context).maybePop(),
                  actions: [
                    DeliveryTopBarAction(
                      icon: Icons.download_outlined,
                      tooltip: 'Download delivery challan',
                      onTap: delivery == null || _isActionBusy
                          ? null
                          : _downloadChallan,
                    ),
                  ],
                ),
                Expanded(
                  child:
                      delivery == null &&
                          snapshot.connectionState == ConnectionState.waiting
                      ? const AppPageSkeleton(rows: 6)
                      : delivery == null && snapshot.hasError
                      ? _ErrorState(
                          message: _cleanError(snapshot.error),
                          onRetry: _refresh,
                        )
                      : RefreshIndicator(
                          color: AppColors.deliveryGreen,
                          onRefresh: _refresh,
                          child: _Body(
                            delivery: delivery!,
                            customerProfileImageUrl: _customerProfileImageUrl,
                            isActionBusy: _isActionBusy,
                            paymentType: _paymentType,
                            paidAmountController: _paidAmountController,
                            deliveryConfirmation: _deliveryConfirmation,
                            paymentConfirmation: _paymentConfirmation,
                            deliveryQuantities: _deliveryQuantities,
                            capacity: _capacity,
                            onDeliveryQuantityChanged: (itemId, quantity) {
                              setState(
                                () => _deliveryQuantities[itemId] = quantity,
                              );
                            },
                            onPaymentTypeChanged: (value) =>
                                setState(() => _paymentType = value),
                            onPickDeliveryConfirmation: () =>
                                _pickConfirmation(deliveryProof: true),
                            onPickPaymentConfirmation: () =>
                                _pickConfirmation(deliveryProof: false),
                            onConfirm: _hasPrimaryAction(delivery.status)
                                ? _runPrimaryAction
                                : null,
                            onFailed: delivery.canConfirm ? _markFailed : null,
                            sendingInvoice: _sendingInvoice,
                            resendingPaymentIds: _resendingPaymentIds,
                            orderPayments: _orderPayments,
                            hasInvoice: _hasInvoice,
                            whatsAppAvailable: _whatsAppAvailable,
                            whatsAppUnavailableReason:
                                _whatsAppUnavailableReason,
                            onSendInvoice: _sendInvoice,
                            onSendReceipt: _resendReceipt,
                          ),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<bool?> _confirmDialog({
    required String title,
    required String message,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
  }

  Future<String?> _failureReasonDialog() {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mark as Failed'),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 3,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Failure reason',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.deliveryRed,
            ),
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Submit'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: isError
              ? AppColors.deliveryRed
              : AppColors.deliveryGreen,
          content: Text(message),
        ),
      );
  }
}

class _Body extends StatelessWidget {
  final DeliveryDetail delivery;
  final String customerProfileImageUrl;
  final bool isActionBusy;
  final String paymentType;
  final TextEditingController paidAmountController;
  final Uint8List? deliveryConfirmation;
  final Uint8List? paymentConfirmation;
  final Map<String, int> deliveryQuantities;
  final DeliveryCapacity? capacity;
  final void Function(String itemId, int quantity) onDeliveryQuantityChanged;
  final ValueChanged<String> onPaymentTypeChanged;
  final VoidCallback onPickDeliveryConfirmation;
  final VoidCallback onPickPaymentConfirmation;
  final VoidCallback? onConfirm;
  final VoidCallback? onFailed;
  final bool sendingInvoice;
  final Set<String> resendingPaymentIds;
  final List<Map<String, dynamic>> orderPayments;
  final bool hasInvoice;
  final bool whatsAppAvailable;
  final String whatsAppUnavailableReason;
  final VoidCallback? onSendInvoice;
  final void Function(String paymentId)? onSendReceipt;

  const _Body({
    required this.delivery,
    required this.customerProfileImageUrl,
    required this.isActionBusy,
    required this.paymentType,
    required this.paidAmountController,
    required this.deliveryConfirmation,
    required this.paymentConfirmation,
    required this.deliveryQuantities,
    required this.capacity,
    required this.onDeliveryQuantityChanged,
    required this.onPaymentTypeChanged,
    required this.onPickDeliveryConfirmation,
    required this.onPickPaymentConfirmation,
    required this.onConfirm,
    required this.onFailed,
    required this.sendingInvoice,
    required this.resendingPaymentIds,
    required this.orderPayments,
    required this.hasInvoice,
    required this.whatsAppAvailable,
    required this.whatsAppUnavailableReason,
    this.onSendInvoice,
    this.onSendReceipt,
  });

  @override
  Widget build(BuildContext context) {
    final orderAmount = delivery.items.fold<double>(0, (total, item) {
      final quantity = deliveryQuantities[item.id] ?? item.delivered;
      return total + (item.effectiveUnitPrice * quantity);
    });
    final preTaxSubtotal = delivery.items.fold<double>(0, (total, item) {
      final quantity = deliveryQuantities[item.id] ?? item.delivered;
      return total +
          (item.unitPrice * (1 - item.discountPercent / 100) * quantity);
    });
    final orderTaxAmount = orderAmount - preTaxSubtotal;

    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: MediaQuery.textScalerOf(
          context,
        ).clamp(minScaleFactor: 0.9, maxScaleFactor: 1.2),
      ),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          16 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: DefaultTextStyle(
                style: AppTextStyles.body.copyWith(
                  color: AppColors.deliveryInk,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: _cardDecoration(),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              _CustomerAvatar(
                                imageUrl: customerProfileImageUrl.isEmpty
                                    ? delivery.customerProfileImageUrl
                                    : customerProfileImageUrl,
                                radius: 28,
                                backgroundColor: AppColors.deliveryBlueSoft,
                                foregroundColor: AppColors.deliveryInk,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      delivery.customerName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.cardTitle.copyWith(
                                        color: AppColors.deliveryInk,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      delivery.customerContactName.isNotEmpty
                                          ? delivery.customerContactName
                                          : delivery.customerPhone,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTextStyles.secondary.copyWith(
                                        color: AppColors.deliveryInk,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              InkWell(
                                borderRadius: BorderRadius.circular(9),
                                onTap: delivery.orderNumber.trim().isEmpty
                                    ? null
                                    : () async {
                                        await Clipboard.setData(
                                          ClipboardData(
                                            text: delivery.orderNumber,
                                          ),
                                        );
                                        if (!context.mounted) return;
                                        ScaffoldMessenger.of(context)
                                          ..hideCurrentSnackBar()
                                          ..showSnackBar(
                                            const SnackBar(
                                              behavior:
                                                  SnackBarBehavior.floating,
                                              content: Text('Order ID copied.'),
                                            ),
                                          );
                                      },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFE1F6EA),
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Order Id',
                                        style: AppTextStyles.smallStrong
                                            .copyWith(
                                              color: const Color(0xFF356B4B),
                                            ),
                                      ),
                                      Row(
                                        children: [
                                          Text(
                                            delivery.orderNumber,
                                            style: AppTextStyles.smallStrong
                                                .copyWith(
                                                  color: const Color(
                                                    0xFF123D28,
                                                  ),
                                                ),
                                          ),
                                          const SizedBox(width: 6),
                                          const Icon(
                                            Icons.copy_outlined,
                                            size: 16,
                                            color: AppColors.deliveryGreen,
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              if (delivery.customerPhone.isNotEmpty)
                                InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () => _launchPhone(
                                    context,
                                    delivery.customerPhone,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.phone_rounded,
                                          size: 17,
                                          color: AppColors.deliveryGreen,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          delivery.customerPhone,
                                          style: AppTextStyles.small.copyWith(
                                            color: const Color(0xFF40536A),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              if (delivery.customerPhone.isNotEmpty &&
                                  delivery.deliveryAddress.isNotEmpty)
                                const SizedBox(width: 12),
                              if (delivery.deliveryAddress.isNotEmpty)
                                Expanded(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: () => _launchMap(
                                      context,
                                      delivery.deliveryAddress,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 8,
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.end,
                                        children: [
                                          const Icon(
                                            Icons.location_on_rounded,
                                            size: 18,
                                            color: AppColors.deliveryGreen,
                                          ),
                                          const SizedBox(width: 5),
                                          Flexible(
                                            child: Text(
                                              delivery.deliveryAddress,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              textAlign: TextAlign.right,
                                              style: AppTextStyles.small
                                                  .copyWith(
                                                    color: const Color(
                                                      0xFF40536A,
                                                    ),
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    OrderProgressTracker(status: delivery.status),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                      decoration: _cardDecoration(),
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            child: Row(
                              children: [
                                const CircleAvatar(
                                  radius: 16,
                                  backgroundColor: AppColors.primary,
                                  child: Icon(
                                    Icons.inventory_2_rounded,
                                    color: Colors.white,
                                    size: 17,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Delivery Summary',
                                    style: AppTextStyles.sectionHeading
                                        .copyWith(color: AppColors.deliveryInk),
                                  ),
                                ),
                                Text(
                                  '${delivery.items.length} ${delivery.items.length == 1 ? 'item' : 'items'}',
                                  style: AppTextStyles.smallStrong.copyWith(
                                    color: AppColors.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const _ItemColumns(
                            product: Text('Product'),
                            planned: Text('Order Quantity'),
                            delivered: Text('Delivery Quantity'),
                            pending: Text('Amount'),
                            heading: true,
                          ),
                          if (delivery.items.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 24),
                              child: Text(
                                'No items in this delivery.',
                                textAlign: TextAlign.center,
                                style: AppTextStyles.body.copyWith(
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ),
                          for (final item in delivery.items)
                            _ItemRow(
                              item: item,
                              unitPrice: _itemUnitPrice(item),
                              quantity:
                                  deliveryQuantities[item.id] ?? item.delivered,
                              capacity: capacity?.itemsById[item.id],
                              isEditable: delivery.canConfirm,
                              onQuantityChanged: (quantity) =>
                                  onDeliveryQuantityChanged(item.id, quantity),
                            ),
                          const SizedBox(height: 8),
                          _AmountStrip(
                            label: 'Previous Balance',
                            value: _formatMoney(
                              delivery.previousPendingBalance,
                            ),
                            strong: false,
                          ),
                          const SizedBox(height: 4),
                          _AmountStrip(
                            label: 'Order Amount',
                            value: _formatMoney(orderAmount),
                            strong: true,
                          ),
                          if ((delivery.status == 'delivered' ||
                                  delivery.status == 'completed') &&
                              delivery.paidAmount > 0) ...[
                            const SizedBox(height: 4),
                            _AmountStrip(
                              label: delivery.paymentMethod.isNotEmpty
                                  ? 'Paid (${delivery.paymentMethod})'
                                  : 'Paid Amount',
                              value: _formatMoney(delivery.paidAmount),
                              strong: false,
                              color: AppColors.deliveryGreen,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: _cardDecoration(),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              const CircleAvatar(
                                radius: 16,
                                backgroundColor: AppColors.deliveryGreen,
                                child: Icon(
                                  Icons.local_shipping_rounded,
                                  color: Colors.white,
                                  size: 17,
                                ),
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  'Delivery Details',
                                  style: AppTextStyles.sectionHeading.copyWith(
                                    color: AppColors.deliveryInk,
                                  ),
                                ),
                              ),
                              _StatusPill(status: delivery.status),
                            ],
                          ),
                          const SizedBox(height: 10),
                          _DetailRow(
                            label: 'Delivery Id',
                            value: delivery.deliveryNumber,
                            icon: Icons.description_outlined,
                          ),
                          if (delivery.partialDelivery)
                            const _DetailRow(
                              label: 'Delivery Type',
                              value: 'Partial Delivery',
                              icon: Icons.call_split_rounded,
                            ),
                          _DetailRow(
                            label: 'Delivery Date',
                            value: _formatDate(delivery.scheduledDate),
                            icon: Icons.calendar_month_outlined,
                          ),
                          _DetailRow(
                            label: 'Warehouse',
                            value: delivery.warehouseName,
                            icon: Icons.warehouse_outlined,
                          ),
                          _DetailRow(
                            label: 'Delivery By',
                            value: delivery.partnerName,
                            icon: Icons.person_outline_rounded,
                          ),
                          if (delivery.partnerPhone.isNotEmpty)
                            _DetailRow(
                              label: 'Partner Phone',
                              value: delivery.partnerPhone,
                              icon: Icons.phone_outlined,
                            ),
                          if (delivery.vehicleNumber.isNotEmpty)
                            _DetailRow(
                              label: 'Vehicle',
                              value: delivery.vehicleNumber,
                              icon: Icons.local_shipping_outlined,
                            ),
                          Container(
                            margin: const EdgeInsets.only(top: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFECF8F2),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: ExpansionTile(
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              childrenPadding: EdgeInsets.zero,
                              shape: const Border(),
                              collapsedShape: const Border(),
                              iconColor: AppColors.primary,
                              collapsedIconColor: AppColors.primary,
                              title: Text(
                                'More delivery details',
                                style: AppTextStyles.bodyStrong.copyWith(
                                  color: AppColors.primary,
                                ),
                              ),
                              leading: const Icon(
                                Icons.list_alt_rounded,
                                size: 20,
                                color: AppColors.deliveryGreen,
                              ),
                              children: [
                                if (delivery.customerEmail.isNotEmpty)
                                  _DetailRow(
                                    label: 'Customer Email',
                                    value: delivery.customerEmail,
                                  ),
                                if (delivery.partnerEmail.isNotEmpty)
                                  _DetailRow(
                                    label: 'Partner Email',
                                    value: delivery.partnerEmail,
                                  ),
                                _DetailRow(
                                  label: 'Vehicle Type',
                                  value: delivery.vehicleType,
                                ),
                                _DetailRow(
                                  label: 'Capacity',
                                  value: delivery.capacity,
                                ),
                                _DetailRow(
                                  label: 'Dispatched At',
                                  value: _formatDate(
                                    delivery.dispatchedAt,
                                    includeTime: true,
                                  ),
                                ),
                                _DetailRow(
                                  label: 'Confirmed At',
                                  value: _formatDate(
                                    delivery.confirmedAt,
                                    includeTime: true,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (delivery.failureReason.isNotEmpty)
                            _DetailRow(
                              label: 'Failure Reason',
                              value: delivery.failureReason,
                              color: AppColors.deliveryRed,
                            ),
                          if (delivery.notes.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Notes',
                              style: AppTextStyles.bodyStrong.copyWith(
                                color: AppColors.deliveryInk,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(delivery.notes),
                          ],
                        ],
                      ),
                    ),
                    if (delivery.podPhotos.isNotEmpty ||
                        delivery.signatureUrl.isNotEmpty ||
                        delivery.deliveryProofUrl.isNotEmpty ||
                        delivery.paymentProofUrl.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _ProofOfDeliveryCard(delivery: delivery),
                    ],
                    if (delivery.status == 'delivered' ||
                        delivery.status == 'completed') ...[
                      const SizedBox(height: 14),
                      _DeliveredBillingCard(delivery: delivery),
                      const SizedBox(height: 14),
                      _WhatsAppDeliveryCard(
                        orderPayments: orderPayments,
                        sendingInvoice: sendingInvoice,
                        resendingPaymentIds: resendingPaymentIds,
                        whatsAppAvailable: whatsAppAvailable,
                        unavailableReason: whatsAppUnavailableReason,
                        onSendInvoice: onSendInvoice,
                        onSendReceipt: onSendReceipt,
                      ),
                    ],
                    if ((delivery.status == 'in_transit' ||
                            delivery.status == 'partially_delivered') &&
                        delivery.internalStatus != 'loaded') ...[
                      const SizedBox(height: 14),
                      _PaymentConfirmationCard(
                        subtotal: preTaxSubtotal,
                        taxAmount: orderTaxAmount,
                        previousBalance: delivery.previousPendingBalance,
                        amountDue: delivery.hasAmountDue
                            ? delivery.amountDue
                            : null,
                        itemCount: delivery.items.length,
                        deliveryDate: delivery.scheduledDate,
                        paymentType: paymentType,
                        paidAmountController: paidAmountController,
                        deliveryConfirmation: deliveryConfirmation,
                        paymentConfirmation: paymentConfirmation,
                        onPaymentTypeChanged: onPaymentTypeChanged,
                        onPickDeliveryConfirmation: onPickDeliveryConfirmation,
                        onPickPaymentConfirmation: onPickPaymentConfirmation,
                      ),
                    ],
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: isActionBusy ? null : onConfirm,
                      icon: isActionBusy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.local_shipping_outlined, size: 19),
                      label: Text(
                        _primaryActionLabel(
                          delivery.status,
                          internalStatus: delivery.internalStatus,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: AppTextStyles.bodyStrong.copyWith(
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if (onFailed != null)
                      TextButton.icon(
                        onPressed: isActionBusy ? null : onFailed,
                        icon: const Icon(Icons.cancel_outlined, size: 17),
                        label: const Text('Mark as Failed'),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.deliveryRed,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PaymentConfirmationCard extends StatelessWidget {
  final double subtotal;
  final double taxAmount;
  final double previousBalance;
  final double? amountDue;
  final int itemCount;
  final DateTime? deliveryDate;
  final String paymentType;
  final TextEditingController paidAmountController;
  final Uint8List? deliveryConfirmation;
  final Uint8List? paymentConfirmation;
  final ValueChanged<String> onPaymentTypeChanged;
  final VoidCallback onPickDeliveryConfirmation;
  final VoidCallback onPickPaymentConfirmation;

  const _PaymentConfirmationCard({
    required this.subtotal,
    this.taxAmount = 0,
    required this.previousBalance,
    this.amountDue,
    required this.itemCount,
    required this.deliveryDate,
    required this.paymentType,
    required this.paidAmountController,
    required this.deliveryConfirmation,
    required this.paymentConfirmation,
    required this.onPaymentTypeChanged,
    required this.onPickDeliveryConfirmation,
    required this.onPickPaymentConfirmation,
  });

  @override
  Widget build(BuildContext context) {
    final orderTotal = subtotal + taxAmount;
    final grandTotal = orderTotal + previousBalance;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFEAF5E9),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.receipt_long_outlined,
                  size: 17,
                  color: Color(0xFF246936),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'Billing Summary',
                    style: AppTextStyles.secondaryStrong.copyWith(
                      color: const Color(0xFF174F28),
                    ),
                  ),
                ),
                Text(
                  '$itemCount ${itemCount == 1 ? 'item' : 'items'}',
                  style: AppTextStyles.smallStrong.copyWith(
                    color: const Color(0xFF24713A),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _BillingRow(
            icon: Icons.sell_outlined,
            label: 'Subtotal',
            value: _formatMoney(subtotal),
          ),
          _BillingRow(
            icon: Icons.account_balance_wallet_outlined,
            label: 'Tax',
            value: '+ ${_formatMoney(taxAmount)}',
          ),
          const _BillingRow(
            icon: Icons.percent_rounded,
            label: 'Discount',
            value: '− ₹ 0.00',
            valueColor: Color(0xFF21854A),
          ),
          const Divider(height: 8, color: AppColors.border),
          _BillingRow(
            icon: Icons.payments_outlined,
            label: 'Total',
            value: _formatMoney(orderTotal),
            strong: true,
          ),
          _BillingRow(
            icon: Icons.receipt_outlined,
            label: 'Previous Balance',
            value: '+ ${_formatMoney(previousBalance)}',
          ),
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFFEAF5E9),
              borderRadius: BorderRadius.circular(10),
            ),
            child: _BillingRow(
              icon: Icons.shopping_bag_outlined,
              label: 'Grand Total',
              value: _formatMoney(grandTotal),
              valueColor: const Color(0xFF19652D),
              strong: true,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: const Color(0xFFF0F7ED),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.money_outlined,
                  size: 18,
                  color: Color(0xFF246936),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Paid Amount',
                    style: AppTextStyles.smallStrong.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                SizedBox(
                  width: 120,
                  height: 34,
                  child: TextField(
                    controller: paidAmountController,
                    textAlign: TextAlign.right,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: AppTextStyles.secondaryStrong.copyWith(
                      color: AppColors.textPrimary,
                    ),
                    decoration: InputDecoration(
                      prefixText: '₹ ',
                      hintText: '0.00',
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(7),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: paidAmountController,
            builder: (context, value, _) {
              final paid = double.tryParse(value.text.trim()) ?? 0;
              // Start from API amount_due so prior invoice payments are reflected.
              final effectiveDue = amountDue ?? grandTotal;
              final balance = (effectiveDue - paid).clamp(0.0, double.infinity);
              return _BillingRow(
                icon: Icons.account_balance_wallet_outlined,
                label: 'Balance',
                value: _formatMoney(balance),
                labelColor: AppColors.deliveryRed,
                valueColor: AppColors.deliveryRed,
                strong: true,
              );
            },
          ),
          const Divider(height: 20, color: AppColors.border),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Payment Type',
                  style: AppTextStyles.smallStrong.copyWith(
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              SizedBox(
                width: 150,
                height: 40,
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: paymentType,
                  decoration: InputDecoration(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                  style: AppTextStyles.small.copyWith(
                    color: AppColors.deliveryInk,
                  ),
                  items: const [
                    DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                    DropdownMenuItem(value: 'PhonePe', child: Text('Phone Pe')),
                    DropdownMenuItem(
                      value: 'Google Pay',
                      child: Text('Google Pay'),
                    ),
                    DropdownMenuItem(
                      value: 'Bank Transfer',
                      child: Text('Bank Transfer'),
                    ),
                    DropdownMenuItem(value: 'Card', child: Text('Card')),
                  ],
                  onChanged: (value) {
                    if (value != null) onPaymentTypeChanged(value);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _ConfirmationImageBox(
                  label: 'Delivery Confirmation',
                  bytes: deliveryConfirmation,
                  onTap: onPickDeliveryConfirmation,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _ConfirmationImageBox(
                  label: 'Payment Confirmation',
                  bytes: paymentConfirmation,
                  onTap: onPickPaymentConfirmation,
                ),
              ),
            ],
          ),
          const Divider(height: 20, color: AppColors.border),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Delivery Date',
                  style: AppTextStyles.smallStrong.copyWith(
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Text(
                _formatDate(deliveryDate),
                style: AppTextStyles.smallStrong.copyWith(
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BillingRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color? labelColor;
  final Color? valueColor;
  final bool strong;

  const _BillingRow({
    required this.icon,
    required this.label,
    required this.value,
    this.labelColor,
    this.valueColor,
    this.strong = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: const BoxDecoration(
              color: Color(0xFFF0F7ED),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 14, color: const Color(0xFF357343)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: (strong ? AppTextStyles.bodyStrong : AppTextStyles.small)
                  .copyWith(color: labelColor ?? AppColors.deliveryInk),
            ),
          ),
          Text(
            value,
            style: strong
                ? AppTextStyles.bodyStrong.copyWith(
                    color: valueColor ?? AppColors.deliveryInk,
                  )
                : AppTextStyles.small.copyWith(
                    color: valueColor ?? AppColors.deliveryInk,
                  ),
          ),
        ],
      ),
    );
  }
}

class _ProofOfDeliveryCard extends StatelessWidget {
  final DeliveryDetail delivery;
  const _ProofOfDeliveryCard({required this.delivery});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const CircleAvatar(
                radius: 16,
                backgroundColor: AppColors.deliveryGreen,
                child: Icon(
                  Icons.photo_camera_rounded,
                  color: Colors.white,
                  size: 17,
                ),
              ),
              const SizedBox(width: 9),
              Text(
                'Delivery Proof',
                style: AppTextStyles.sectionHeading.copyWith(
                  color: AppColors.deliveryInk,
                ),
              ),
            ],
          ),
          if (delivery.podPhotos.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Photos',
              style: AppTextStyles.fieldLabel.copyWith(
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final url in delivery.podPhotos)
                  _DeliveryImage(url: url, size: 80),
              ],
            ),
          ],
          if (delivery.deliveryProofUrl.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Delivery Confirmation',
              style: AppTextStyles.fieldLabel.copyWith(
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 8),
            _DeliveryImage(url: delivery.deliveryProofUrl, size: 120),
          ],
          if (delivery.paymentProofUrl.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Payment Confirmation',
              style: AppTextStyles.fieldLabel.copyWith(
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 8),
            _DeliveryImage(url: delivery.paymentProofUrl, size: 120),
          ],
          if (delivery.signatureUrl.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Signature',
              style: AppTextStyles.fieldLabel.copyWith(
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 8),
            _DeliveryImage(url: delivery.signatureUrl, size: 120),
          ],
        ],
      ),
    );
  }
}

class _DeliveredBillingCard extends StatelessWidget {
  final DeliveryDetail delivery;
  const _DeliveredBillingCard({required this.delivery});

  @override
  Widget build(BuildContext context) {
    final baseAmount = delivery.items.fold<double>(0, (total, item) {
      return total +
          (item.unitPrice * (1 - item.discountPercent / 100) * item.delivered);
    });
    final taxAmount = delivery.items.fold<double>(0, (total, item) {
      return total +
          (item.unitPrice *
              (1 - item.discountPercent / 100) *
              item.taxRate /
              100 *
              item.delivered);
    });
    final discountAmount = delivery.items.fold<double>(0, (total, item) {
      return total +
          (item.unitPrice * item.discountPercent / 100 * item.delivered);
    });
    final orderTotal = baseAmount + taxAmount;
    final grandTotal = orderTotal + delivery.previousPendingBalance;
    // Use API amount_due as balance — it reflects actual invoice payments.
    final balance = delivery.amountDue.clamp(0.0, double.infinity);
    final paidAmount = (grandTotal - balance).clamp(0.0, double.infinity);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFEAF5E9),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.receipt_long_outlined,
                  size: 17,
                  color: Color(0xFF246936),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'Billing Summary',
                    style: AppTextStyles.secondaryStrong.copyWith(
                      color: const Color(0xFF174F28),
                    ),
                  ),
                ),
                Text(
                  '${delivery.items.length} ${delivery.items.length == 1 ? 'item' : 'items'}',
                  style: AppTextStyles.smallStrong.copyWith(
                    color: const Color(0xFF24713A),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _BillingRow(
            icon: Icons.sell_outlined,
            label: 'Subtotal',
            value: _formatMoney(baseAmount),
          ),
          _BillingRow(
            icon: Icons.account_balance_wallet_outlined,
            label: 'Tax',
            value: '+ ${_formatMoney(taxAmount)}',
          ),
          _BillingRow(
            icon: Icons.percent_rounded,
            label: 'Discount',
            value: '− ${_formatMoney(discountAmount)}',
            valueColor: const Color(0xFF21854A),
          ),
          const Divider(height: 8, color: AppColors.border),
          _BillingRow(
            icon: Icons.payments_outlined,
            label: 'Total',
            value: _formatMoney(orderTotal),
            strong: true,
          ),
          _BillingRow(
            icon: Icons.receipt_outlined,
            label: 'Previous Balance',
            value: '+ ${_formatMoney(delivery.previousPendingBalance)}',
          ),
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFFEAF5E9),
              borderRadius: BorderRadius.circular(10),
            ),
            child: _BillingRow(
              icon: Icons.shopping_bag_outlined,
              label: 'Grand Total',
              value: _formatMoney(grandTotal),
              valueColor: const Color(0xFF19652D),
              strong: true,
            ),
          ),
          const SizedBox(height: 4),
          _BillingRow(
            icon: Icons.money_outlined,
            label: 'Paid Amount',
            value: _formatMoney(paidAmount),
          ),
          _BillingRow(
            icon: Icons.account_balance_wallet_outlined,
            label: 'Balance',
            value: _formatMoney(balance.toDouble()),
            labelColor: balance > 0
                ? AppColors.deliveryRed
                : AppColors.deliveryGreen,
            valueColor: balance > 0
                ? AppColors.deliveryRed
                : AppColors.deliveryGreen,
            strong: true,
          ),
          if (delivery.paymentMethod.isNotEmpty) ...[
            const Divider(height: 16, color: AppColors.border),
            Row(
              children: [
                const Icon(
                  Icons.credit_card_rounded,
                  size: 16,
                  color: AppColors.deliveryGreen,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Payment Method',
                    style: AppTextStyles.smallStrong.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                Text(
                  delivery.paymentMethod,
                  style: AppTextStyles.smallStrong.copyWith(
                    color: AppColors.deliveryInk,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _AmountStrip extends StatelessWidget {
  final String label;
  final String value;
  final bool strong;
  final Color? color;

  const _AmountStrip({
    required this.label,
    required this.value,
    required this.strong,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: strong ? const Color(0xFFFFEEF0) : const Color(0xFFFFF5F6),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: const BoxDecoration(
              color: Color(0xFFFF4358),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                '₹',
                style: AppTextStyles.smallStrong.copyWith(color: Colors.white),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: AppTextStyles.smallStrong.copyWith(
                color:
                    color ??
                    (strong ? AppColors.deliveryRed : const Color(0xFF31536B)),
              ),
            ),
          ),
          Container(
            padding: strong
                ? const EdgeInsets.symmetric(horizontal: 10, vertical: 5)
                : EdgeInsets.zero,
            decoration: strong
                ? BoxDecoration(
                    color: const Color(0xFFFFE4E8),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFFFD2D8)),
                  )
                : null,
            child: Text(
              value,
              style:
                  (strong
                          ? AppTextStyles.bodyStrong
                          : AppTextStyles.smallStrong)
                      .copyWith(
                        color:
                            color ??
                            (strong
                                ? AppColors.deliveryRed
                                : const Color(0xFF213B50)),
                      ),
            ),
          ),
        ],
      ),
    );
  }
}

// ignore: unused_element
class _OrderProgressCard extends StatelessWidget {
  const _OrderProgressCard({required this.status});

  final String status;

  static const _steps = <String>[
    'Ordered',
    'Pending',
    'Accepted',
    'In Transit',
    'Delivered',
  ];

  @override
  Widget build(BuildContext context) {
    final normalized = status.trim().toLowerCase().replaceAll(' ', '_');
    final isCancelled = const {
      'cancelled',
      'canceled',
      'rejected',
      'failed',
    }.contains(normalized);
    final currentStep = _stepForStatus(normalized);

    return Semantics(
      label: isCancelled
          ? 'Order progress. Order cancelled.'
          : 'Order progress. Current status ${_steps[currentStep]}.',
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
        decoration: _cardDecoration(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.route_rounded,
                  size: 20,
                  color: AppColors.deliveryGreen,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Order Progress',
                    style: AppTextStyles.sectionHeading,
                  ),
                ),
                if (isCancelled)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.deliveryRed.withValues(alpha: 0.09),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Cancelled',
                      style: AppTextStyles.smallStrong.copyWith(
                        color: AppColors.deliveryRed,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: List.generate(_steps.length, (index) {
                final isCancelledStep = isCancelled && index == currentStep;
                final isCompleted =
                    !isCancelled && index <= currentStep ||
                    isCancelled && index < currentStep;
                final connectorCompleted = isCancelled
                    ? index < currentStep
                    : index <= currentStep;

                return Expanded(
                  child: _ProgressStep(
                    number: index + 1,
                    label: isCancelledStep ? 'Cancelled' : _steps[index],
                    completed: isCompleted,
                    cancelled: isCancelledStep,
                    leftConnected: index > 0 && connectorCompleted,
                    rightConnected:
                        index < _steps.length - 1 && index < currentStep,
                  ),
                );
              }),
            ),
          ],
        ),
      ),
    );
  }

  int _stepForStatus(String value) => switch (value) {
    'ordered' || 'draft' => 0,
    'pending' || 'planned' || 'assigned' => 1,
    'accepted' || 'ready' || 'loaded' => 2,
    'in_transit' || 'failed' => 3,
    'delivered' || 'completed' || 'partially_delivered' => 4,
    'cancelled' || 'canceled' || 'rejected' => 1,
    _ => 0,
  };
}

class _ProgressStep extends StatelessWidget {
  const _ProgressStep({
    required this.number,
    required this.label,
    required this.completed,
    required this.cancelled,
    required this.leftConnected,
    required this.rightConnected,
  });

  final int number;
  final String label;
  final bool completed;
  final bool cancelled;
  final bool leftConnected;
  final bool rightConnected;

  @override
  Widget build(BuildContext context) {
    final stateColor = cancelled
        ? AppColors.deliveryRed
        : AppColors.deliveryGreen;
    const pendingColor = Color(0xFFD8E4DC);

    return Column(
      children: [
        SizedBox(
          height: 24,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned(
                left: 0,
                right: 0,
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 2,
                        color: number == 1
                            ? Colors.transparent
                            : leftConnected
                            ? AppColors.deliveryGreen
                            : pendingColor,
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: Container(
                        height: 2,
                        color: number == 5
                            ? Colors.transparent
                            : rightConnected
                            ? AppColors.deliveryGreen
                            : pendingColor,
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: completed ? stateColor : Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: stateColor, width: 1.5),
                  boxShadow: completed
                      ? [
                          BoxShadow(
                            color: stateColor.withValues(alpha: 0.18),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
                child: Text(
                  '$number',
                  style: AppTextStyles.smallStrong.copyWith(
                    color: completed ? Colors.white : stateColor,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style:
              (completed || cancelled
                      ? AppTextStyles.smallStrong
                      : AppTextStyles.small)
                  .copyWith(
                    color: cancelled
                        ? AppColors.deliveryRed
                        : completed
                        ? AppColors.deliveryInk
                        : AppColors.textMuted,
                    height: 1.15,
                  ),
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String status;
  const _StatusPill({required this.status});

  @override
  Widget build(BuildContext context) {
    final color = _statusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_circle_rounded, size: 15, color: color),
          const SizedBox(width: 4),
          Text(
            _statusLabel(status),
            style: AppTextStyles.smallStrong.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

class _ConfirmationImageBox extends StatelessWidget {
  final String label;
  final Uint8List? bytes;
  final VoidCallback onTap;

  const _ConfirmationImageBox({
    required this.label,
    required this.bytes,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: AppTextStyles.fieldLabel),
        const SizedBox(height: 8),
        DeliveryImageUploadField(
          key: ValueKey(label),
          bytes: bytes,
          onTap: onTap,
          aspectRatio: 1.2,
        ),
      ],
    );
  }
}

// ignore: unused_element
class _SectionIcon extends StatelessWidget {
  final IconData icon;
  const _SectionIcon({required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 32,
      height: 32,
      decoration: const BoxDecoration(
        color: AppColors.deliveryGreenSoft,
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 18, color: AppColors.deliveryGreen),
    );
  }
}

class _WhatsAppDeliveryCard extends StatelessWidget {
  const _WhatsAppDeliveryCard({
    required this.orderPayments,
    required this.sendingInvoice,
    required this.resendingPaymentIds,
    required this.whatsAppAvailable,
    required this.unavailableReason,
    required this.onSendInvoice,
    required this.onSendReceipt,
  });

  final List<Map<String, dynamic>> orderPayments;
  final bool sendingInvoice;
  final Set<String> resendingPaymentIds;
  final bool whatsAppAvailable;
  final String unavailableReason;
  final VoidCallback? onSendInvoice;
  final void Function(String paymentId)? onSendReceipt;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const CircleAvatar(
                radius: 16,
                backgroundColor: AppColors.deliveryGreenSoft,
                child: Icon(
                  Icons.send_rounded,
                  size: 17,
                  color: AppColors.deliveryGreen,
                ),
              ),
              const SizedBox(width: 9),
              Text(
                'WhatsApp',
                style: AppTextStyles.sectionHeading.copyWith(
                  color: AppColors.deliveryInk,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (!whatsAppAvailable && unavailableReason.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF3CD),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.info_outline,
                    size: 16,
                    color: Color(0xFF856404),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      unavailableReason,
                      style: AppTextStyles.small.copyWith(
                        color: const Color(0xFF664D03),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          _WhatsAppActionTile(
            icon: Icons.description_outlined,
            label: 'Invoice',
            buttonLabel: 'Send Invoice',
            isSending: sendingInvoice,
            onSend: whatsAppAvailable ? onSendInvoice : null,
          ),
          if (orderPayments.isNotEmpty)
            const Divider(height: 20, color: AppColors.border),
          for (int i = 0; i < orderPayments.length; i++) ...[
            _WhatsAppReceiptTile(
              payment: orderPayments[i],
              isSending: resendingPaymentIds.contains(
                (orderPayments[i]['id'] ?? '').toString(),
              ),
              onResend: (whatsAppAvailable && onSendReceipt != null)
                  ? () => onSendReceipt!(
                      (orderPayments[i]['id'] ?? '').toString(),
                    )
                  : null,
            ),
            if (i < orderPayments.length - 1)
              const Divider(height: 16, color: AppColors.border),
          ],
        ],
      ),
    );
  }
}

class _WhatsAppActionTile extends StatelessWidget {
  const _WhatsAppActionTile({
    required this.icon,
    required this.label,
    required this.buttonLabel,
    required this.isSending,
    required this.onSend,
  });

  final IconData icon;
  final String label;
  final String buttonLabel;
  final bool isSending;
  final VoidCallback? onSend;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: AppColors.deliveryGreen),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: AppTextStyles.secondary.copyWith(
              color: AppColors.deliveryInk,
            ),
          ),
        ),
        SizedBox(
          height: 36,
          child: OutlinedButton(
            onPressed: isSending ? null : onSend,
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: AppColors.deliveryGreen),
              foregroundColor: AppColors.deliveryGreen,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            child: isSending
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.deliveryGreen,
                    ),
                  )
                : Text(
                    buttonLabel,
                    style: AppTextStyles.smallStrong.copyWith(
                      color: AppColors.deliveryGreen,
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class _WhatsAppReceiptTile extends StatelessWidget {
  const _WhatsAppReceiptTile({
    required this.payment,
    required this.isSending,
    required this.onResend,
  });

  final Map<String, dynamic> payment;
  final bool isSending;
  final VoidCallback? onResend;

  @override
  Widget build(BuildContext context) {
    final amount =
        double.tryParse(
          (payment['amount'] ?? payment['paid_amount'] ?? 0).toString(),
        ) ??
        0;
    final method =
        (payment['payment_mode'] ??
                payment['payment_method'] ??
                payment['paymentMethod'] ??
                payment['method'] ??
                payment['type'] ??
                '')
            .toString()
            .trim();
    return Row(
      children: [
        const Icon(
          Icons.payments_outlined,
          size: 20,
          color: AppColors.deliveryGreen,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _formatMoney(amount),
                style: AppTextStyles.secondaryStrong.copyWith(
                  color: AppColors.deliveryInk,
                ),
              ),
              if (method.isNotEmpty)
                Text(
                  _statusLabel(method),
                  style: AppTextStyles.small.copyWith(
                    color: AppColors.textMuted,
                  ),
                ),
            ],
          ),
        ),
        SizedBox(
          height: 36,
          child: OutlinedButton(
            onPressed: isSending ? null : onResend,
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: AppColors.deliveryGreen),
              foregroundColor: AppColors.deliveryGreen,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            child: isSending
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.deliveryGreen,
                    ),
                  )
                : Text(
                    'Resend Receipt',
                    style: AppTextStyles.smallStrong.copyWith(
                      color: AppColors.deliveryGreen,
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

BoxDecoration _cardDecoration() => BoxDecoration(
  color: Colors.white,
  borderRadius: BorderRadius.circular(16),
  border: Border.all(color: AppColors.deliveryCardBorder),
  boxShadow: const [
    BoxShadow(color: Color(0x12063B00), blurRadius: 12, offset: Offset(0, 4)),
  ],
);

// ignore: unused_element
InputDecoration _inputDecoration(String label) => InputDecoration(
  labelText: label,
  labelStyle: AppTextStyles.secondary,
  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
  filled: true,
  fillColor: AppColors.deliveryCardSoft,
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: AppColors.border),
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: AppColors.border),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
  ),
);

class _ItemColumns extends StatelessWidget {
  final Widget product;
  final Widget planned;
  final Widget delivered;
  final Widget pending;
  final bool heading;

  const _ItemColumns({
    required this.product,
    required this.planned,
    required this.delivered,
    required this.pending,
    this.heading = false,
  });

  @override
  Widget build(BuildContext context) {
    return DefaultTextStyle(
      style: AppTextStyles.smallStrong.copyWith(
        color: heading ? AppColors.textMuted : AppColors.deliveryInk,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Expanded(flex: 5, child: product),
            Expanded(flex: 2, child: Center(child: planned)),
            Expanded(flex: 3, child: Center(child: delivered)),
            Expanded(
              flex: 2,
              child: Align(alignment: Alignment.centerRight, child: pending),
            ),
          ],
        ),
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  final DeliveryDetailItem item;
  final double unitPrice;
  final int quantity;
  final DeliveryItemCapacity? capacity;
  final ValueChanged<int> onQuantityChanged;
  final bool isEditable;

  const _ItemRow({
    required this.item,
    required this.unitPrice,
    required this.quantity,
    required this.capacity,
    required this.onQuantityChanged,
    this.isEditable = true,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ItemColumns(
            product: Row(
              children: [
                _DeliveryImage(url: item.imageUrl, size: 48, fit: BoxFit.cover),
                const SizedBox(width: 7),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.productName),
                      if (unitPrice > 0) ...[
                        const SizedBox(height: 2),
                        Text(
                          _formatMoney(unitPrice),
                          style: AppTextStyles.smallStrong.copyWith(
                            color: AppColors.deliveryInk,
                          ),
                        ),
                      ],
                      if (item.variant.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          item.variant,
                          style: AppTextStyles.body.copyWith(
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            planned: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.border),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text('${item.planned}'),
            ),
            delivered: isEditable
                ? _QuantityStepper(
                    value: quantity,
                    maxValue: capacity?.maxAllowedDelivery,
                    onChanged: onQuantityChanged,
                  )
                : Container(
                    width: 64,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border.all(color: AppColors.border),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '$quantity',
                      style: AppTextStyles.secondaryStrong.copyWith(
                        color: AppColors.deliveryInk,
                      ),
                    ),
                  ),
            pending: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  _formatMoney(item.effectiveUnitPrice * quantity),
                  style: const TextStyle(color: AppColors.deliveryRed),
                ),
                if (item.taxRate > 0 || item.discountPercent > 0)
                  Text(
                    'incl. tax',
                    style: AppTextStyles.small.copyWith(
                      color: AppColors.textMuted,
                      fontSize: 10,
                    ),
                  ),
              ],
            ),
          ),
          if ((capacity?.transferableSurplus ?? 0) > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Up to ${capacity!.transferableSurplus} extra available on this run',
                style: AppTextStyles.smallStrong.copyWith(
                  color: AppColors.deliveryGreen,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _QuantityStepper extends StatelessWidget {
  final int value;
  final int? maxValue;
  final ValueChanged<int> onChanged;

  const _QuantityStepper({
    required this.value,
    required this.maxValue,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 64,
      height: 40,
      child: TextFormField(
        key: ValueKey('$value-${maxValue ?? 'unlimited'}'),
        initialValue: '$value',
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        textAlign: TextAlign.center,
        style: AppTextStyles.secondaryStrong.copyWith(
          color: AppColors.deliveryInk,
        ),
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          if (maxValue != null) _MaximumQuantityFormatter(maxValue!),
        ],
        decoration: InputDecoration(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 10,
          ),
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppColors.borderStrong),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppColors.borderStrong),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
          ),
        ),
        onChanged: (text) => onChanged(int.tryParse(text) ?? 0),
      ),
    );
  }
}

class _MaximumQuantityFormatter extends TextInputFormatter {
  final int maximum;

  const _MaximumQuantityFormatter(this.maximum);

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final value = int.tryParse(newValue.text);
    return value != null && value > maximum ? oldValue : newValue;
  }
}

class _DeliveryImage extends StatelessWidget {
  final String url;
  final double size;
  final BoxFit fit;
  const _DeliveryImage({
    required this.url,
    required this.size,
    this.fit = BoxFit.contain,
  });

  @override
  Widget build(BuildContext context) {
    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surfaceSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Center(
        child: Icon(
          Icons.inventory_2_outlined,
          color: AppColors.textMuted,
          size: size < 40 ? 20 : 28,
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: size,
        height: size,
        child: url.trim().isEmpty
            ? placeholder
            : Image(image: appImage(url),
                fit: fit,
                errorBuilder: (_, _, _) => placeholder,
              ),
      ),
    );
  }
}

class _CustomerAvatar extends StatelessWidget {
  final String imageUrl;
  final double radius;
  final Color backgroundColor;
  final Color foregroundColor;

  const _CustomerAvatar({
    required this.imageUrl,
    required this.radius,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final url = imageUrl.trim();
    final size = radius * 2;
    final fallback = Icon(
      Icons.storefront_outlined,
      color: foregroundColor,
      size: radius + 2,
    );

    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: backgroundColor, shape: BoxShape.circle),
      child: url.isEmpty
          ? fallback
          : Image(image: appImage(url),
              fit: BoxFit.cover,
              errorBuilder: (_, error, stackTrace) => fallback,
            ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;
  final IconData? icon;
  final Color color;
  const _DetailRow({
    required this.label,
    required this.value,
    this.icon,
    this.color = AppColors.deliveryInk,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: const Color(0xFFF0F5F7),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(icon, size: 16, color: const Color(0xFF35566B)),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            flex: 5,
            child: Text(
              label,
              style: AppTextStyles.fieldLabel.copyWith(color: color),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 6,
            child: Align(
              alignment: Alignment.centerRight,
              child: Container(
                padding: EdgeInsets.zero,
                child: Text(
                  value.trim().isEmpty ? '\u2014' : value,
                  textAlign: TextAlign.right,
                  style: AppTextStyles.secondary.copyWith(color: color),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_rounded,
              size: 32,
              color: AppColors.textMuted,
            ),
            const SizedBox(height: 12),
            Text(
              'Delivery details could not load',
              style: AppTextStyles.bodyStrong.copyWith(
                color: AppColors.deliveryInk,
              ),
            ),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

String _statusLabel(String value) => value
    .split('_')
    .where((part) => part.isNotEmpty)
    .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
    .join(' ');

Color _statusColor(String status) => switch (status) {
  'delivered' => AppColors.deliveryGreen,
  'failed' || 'cancelled' || 'rejected' => AppColors.deliveryRed,
  _ => AppColors.primary,
};

bool _hasPrimaryAction(String status) => const {
  'pending',
  'planned',
  'assigned',
  'accepted',
  'ready',
  'loaded',
  'in_transit',
  'partially_delivered',
}.contains(status);

String _primaryActionLabel(String status, {String internalStatus = ''}) {
  if (status == 'accepted') {
    return switch (internalStatus) {
      'loaded' => 'Start Delivery',
      'ready' => 'Load Delivery',
      _ => 'Ready for Delivery',
    };
  }
  if ((status == 'in_transit' || status == 'partially_delivered') &&
      internalStatus == 'loaded') {
    return 'Start Delivery';
  }
  return switch (status) {
    'pending' || 'planned' || 'assigned' => 'Accept Delivery',
    'ready' => 'Load Delivery',
    'loaded' => 'Start Delivery',
    'in_transit' || 'partially_delivered' => 'Complete Order',
    'delivered' || 'completed' => 'Order Completed',
    _ => 'No Action Available',
  };
}

String _formatDate(DateTime? value, {bool includeTime = false}) {
  if (value == null) return '\u2014';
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
  final date = '${value.day} ${months[value.month - 1]} ${value.year}';
  if (!includeTime) return date;
  final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
  return '$date, $hour:${value.minute.toString().padLeft(2, '0')} ${value.hour >= 12 ? 'PM' : 'AM'}';
}

// ignore: unused_element
String _formatLooseDate(String value) {
  final date = DateTime.tryParse(value);
  return date == null ? value : _formatDate(date);
}

String _formatMoney(double value) {
  final parts = value.abs().toStringAsFixed(2).split('.');
  final chars = parts.first.split('').reversed.toList();
  final grouped = <String>[];
  for (var i = 0; i < chars.length; i++) {
    if (i == 3 || (i > 3 && (i - 3) % 2 == 0)) grouped.add(',');
    grouped.add(chars[i]);
  }
  return '${value < 0 ? '-' : ''}\u20b9 ${grouped.reversed.join()}.${parts.last}';
}

/// Returns the per-unit display price (pre-tax, pre-discount) for [item].
/// Falls back to [item.amount] when [item.unitPrice] is absent:
///   - uses [item.delivered] as divisor when delivery is complete
///   - falls back to [item.planned] during transit (delivered == 0)
///   - returns 0 when both are 0 to avoid division by zero
double _itemUnitPrice(DeliveryDetailItem item) {
  if (item.unitPrice > 0) return item.unitPrice;
  final divisor = item.delivered > 0
      ? item.delivered
      : item.planned > 0
      ? item.planned
      : 0;
  return divisor > 0 ? item.amount / divisor : 0;
}

Future<void> _launchPhone(BuildContext context, String phone) async {
  final normalized = phone.replaceAll(RegExp(r'[^0-9+]'), '');
  final uri = Uri(scheme: 'tel', path: normalized);
  if (normalized.isEmpty || !await launchUrl(uri)) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open the phone app.')),
    );
  }
}

Future<void> _launchMap(BuildContext context, String address) async {
  final uri = Uri.https('www.google.com', '/maps/search/', {
    'api': '1',
    'query': address,
  });
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open Google Maps.')),
    );
  }
}

Map<String, dynamic> _readMap(Map<String, dynamic> source, List<String> keys) {
  for (final key in keys) {
    final value = source[key];
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
  }
  return const {};
}

String _readString(Map<String, dynamic> source, List<String> keys) {
  for (final key in keys) {
    final value = source[key];
    final text = value?.toString().trim() ?? '';
    if (text.isNotEmpty && text.toLowerCase() != 'null') return text;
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

String _customerPhotoUrlFromMaps(
  Map<String, dynamic> source,
  Map<String, dynamic> customer,
) {
  return normalizeProductImageUrl(
        _firstNonEmpty([
          _readString(customer, const [
            'profile_photo',
            'profilePhoto',
            'profile_image_url',
            'profileImageUrl',
            'profile_image_id',
            'profileImageId',
            'avatar',
            'image',
          ]),
          _readString(source, const [
            'customer_profile_photo',
            'customerProfilePhoto',
            'customer_profile_image_url',
            'customerProfileImageUrl',
            'profile_photo',
            'profilePhoto',
            'profile_image_url',
            'profileImageUrl',
            'profile_image_id',
            'profileImageId',
          ]),
        ]),
      ) ??
      '';
}

String _cleanError(Object? error) {
  return (error?.toString() ?? 'Unknown error')
      .replaceFirst('ApiException: ', '')
      .replaceFirst(RegExp(r'ApiException\(\d+\): '), '')
      .trim();
}
