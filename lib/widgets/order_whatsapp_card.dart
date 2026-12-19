import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../core/theme/app_text_styles.dart';
import '../models/order_whatsapp_model.dart';
import '../providers/api_provider.dart';
import '../utils/pdf_helper.dart';

/// Full WhatsApp history card — history, Send Invoice/Receipt, View/Download PDF.
///
/// Mount it in both order-detail screens after the items/totals section.
/// Pass [refreshSignal] and increment it whenever the parent does an action
/// that triggers an automatic WhatsApp message (confirm, pickup, record payment).
class OrderWhatsAppCard extends StatefulWidget {
  const OrderWhatsAppCard({
    super.key,
    required this.orderId,
    required this.order,
    this.refreshSignal = 0,
    this.useDeliveryEndpoint = false,
  });

  final String orderId;

  /// Delivery partners use the restricted `/delivery/orders/...` invoice route.
  final bool useDeliveryEndpoint;

  /// Raw order map — used to read invoice_id and payments[].
  final Map<String, dynamic> order;

  /// Increment to trigger a reload (e.g. after confirm / pickup / payment).
  final int refreshSignal;

  @override
  State<OrderWhatsAppCard> createState() => _OrderWhatsAppCardState();
}

class _OrderWhatsAppCardState extends State<OrderWhatsAppCard> {
  OrderWhatsAppHistory? _history;
  bool _loading = true;
  String? _loadError;
  bool _sendingInvoice = false;
  final Set<String> _sendingReceipts = {};

  // Per-action result strip: null = no strip, map with status/error/kind.
  Map<String, String?>? _lastResult;

  // PDF busy state: keyed by "inv-{id}" or "rcpt-{paymentId}".
  final Map<String, bool> _pdfBusy = {};

  late ApiProvider _api;
  bool _apiReady = false;
  Timer? _delayedRefreshTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_apiReady) return;
    _api = ApiProviderScope.of(context);
    _apiReady = true;
    _load();
  }

  @override
  void didUpdateWidget(OrderWhatsAppCard old) {
    super.didUpdateWidget(old);
    if (widget.refreshSignal != old.refreshSignal) {
      _load();
      // One more reload after ~6 s — the backend sends in the background.
      _delayedRefreshTimer?.cancel();
      _delayedRefreshTimer = Timer(const Duration(seconds: 6), () {
        if (mounted) _load();
      });
    }
  }

  @override
  void dispose() {
    _delayedRefreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final raw = await _api.fetchOrderWhatsAppHistory(widget.orderId);
      if (!mounted) return;
      setState(() {
        _history = OrderWhatsAppHistory.fromJson(raw);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _sendInvoice({String? invoiceId}) async {
    if (_sendingInvoice) return;
    setState(() {
      _sendingInvoice = true;
      _lastResult = null;
    });
    try {
      final result = widget.useDeliveryEndpoint
          ? await _api.resendDeliveryOrderInvoice(
              orderId: widget.orderId,
              invoiceId: invoiceId,
            )
          : await _api.resendOrderInvoice(
              orderId: widget.orderId,
              invoiceId: invoiceId,
            );
      if (!mounted) return;
      final status = (result['status'] ?? '').toString().toLowerCase();
      final error = result['error']?.toString();
      setState(() {
        _lastResult = {'status': status, 'error': error, 'kind': 'invoice'};
      });
      _showSnack(_invoiceResultText(status, error));
      await _load();
    } catch (e) {
      if (!mounted) return;
      _showSnack(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _sendingInvoice = false);
    }
  }

  Future<void> _sendReceipt(String paymentId) async {
    if (_sendingReceipts.contains(paymentId)) return;
    setState(() {
      _sendingReceipts.add(paymentId);
      _lastResult = null;
    });
    try {
      final result = await _api.resendOrderReceipt(
        orderId: widget.orderId,
        paymentId: paymentId,
      );
      if (!mounted) return;
      final status = (result['status'] ?? '').toString().toLowerCase();
      final error = result['error']?.toString();
      setState(() {
        _lastResult = {'status': status, 'error': error, 'kind': 'receipt'};
      });
      _showSnack(_receiptResultText(status, error));
      await _load();
    } catch (e) {
      if (!mounted) return;
      _showSnack(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _sendingReceipts.remove(paymentId));
    }
  }

  Future<void> _openInvoicePdf(String invoiceId, String label) async {
    final key = 'inv-$invoiceId';
    if (_pdfBusy[key] == true) return;
    setState(() => _pdfBusy[key] = true);
    try {
      final bytes = await _api.downloadInvoicePdf(invoiceId);
      if (!mounted) return;
      await openPdfBytes(Uint8List.fromList(bytes), '$label.pdf');
    } catch (e) {
      if (mounted) _showSnack('Could not open invoice PDF: $e', isError: true);
    } finally {
      if (mounted) setState(() => _pdfBusy.remove(key));
    }
  }

  Future<void> _shareInvoicePdf(String invoiceId, String label) async {
    final key = 'inv-share-$invoiceId';
    if (_pdfBusy[key] == true) return;
    setState(() => _pdfBusy[key] = true);
    try {
      final bytes = await _api.downloadInvoicePdf(invoiceId);
      if (!mounted) return;
      await sharePdfBytes(Uint8List.fromList(bytes), '$label.pdf');
    } catch (e) {
      if (mounted) _showSnack('Could not share invoice PDF: $e', isError: true);
    } finally {
      if (mounted) setState(() => _pdfBusy.remove(key));
    }
  }

  Future<void> _openReceiptPdf(String paymentId, String label) async {
    final key = 'rcpt-$paymentId';
    if (_pdfBusy[key] == true) return;
    setState(() => _pdfBusy[key] = true);
    try {
      final bytes =
          await _api.downloadPaymentReceiptPdf(widget.orderId, paymentId);
      if (!mounted) return;
      await openPdfBytes(Uint8List.fromList(bytes), '$label.pdf');
    } catch (e) {
      if (mounted) _showSnack('Could not open receipt PDF: $e', isError: true);
    } finally {
      if (mounted) setState(() => _pdfBusy.remove(key));
    }
  }

  Future<void> _shareReceiptPdf(String paymentId, String label) async {
    final key = 'rcpt-share-$paymentId';
    if (_pdfBusy[key] == true) return;
    setState(() => _pdfBusy[key] = true);
    try {
      final bytes =
          await _api.downloadPaymentReceiptPdf(widget.orderId, paymentId);
      if (!mounted) return;
      await sharePdfBytes(Uint8List.fromList(bytes), '$label.pdf');
    } catch (e) {
      if (mounted) _showSnack('Could not share receipt PDF: $e', isError: true);
    } finally {
      if (mounted) setState(() => _pdfBusy.remove(key));
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
          content: Text(msg),
        ),
      );
  }

  String _invoiceResultText(String status, String? error) => switch (status) {
        'sent' => 'Invoice sent on WhatsApp.',
        'queued' => 'Invoice queued for WhatsApp.',
        'skipped' =>
          'Invoice was not sent. ${error?.isNotEmpty == true ? error : ''}',
        _ => error?.isNotEmpty == true ? error! : 'Invoice could not be sent.',
      };

  String _receiptResultText(String status, String? error) => switch (status) {
        'sent' => 'Receipt sent on WhatsApp.',
        'queued' => 'Receipt queued for WhatsApp.',
        'skipped' =>
          'Receipt was not sent. ${error?.isNotEmpty == true ? error : ''}',
        _ => error?.isNotEmpty == true
            ? error!
            : 'Receipt could not be sent on WhatsApp.',
      };

  // ── helpers ──────────────────────────────────────────────────────────────

  static String _s(Map<String, dynamic> m, List<String> keys,
      {String fallback = ''}) {
    for (final k in keys) {
      final v = m[k];
      if (v != null && v.toString().trim().isNotEmpty) return v.toString().trim();
    }
    return fallback;
  }

  static double _d(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v is num) return v.toDouble();
      if (v is String) {
        final p = double.tryParse(v);
        if (p != null) return p;
      }
    }
    return 0.0;
  }

  static String _money(double v) =>
      '₹${v.toStringAsFixed(2).replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+\.)'), (m) => '${m[1]},')}';

  static String _formatDate(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    final dt = DateTime.tryParse(iso);
    if (dt == null) return '';
    final local = dt.toLocal();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${local.day} ${months[local.month - 1]} ${local.year}';
  }

  // ── build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final canEdit = _api.can('sales_orders', 'edit');
    final canViewInvoices = _api.can('invoices', 'view');

    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              const _Icon(Icons.send_rounded),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'WhatsApp',
                  style: AppTextStyles.sectionHeading
                      .copyWith(color: AppColors.deliveryInk),
                ),
              ),
              _SmallButton(
                onTap: _loading ? null : _load,
                child: _loading
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: AppColors.deliveryGreen,
                        ),
                      )
                    : const Icon(
                        Icons.refresh_rounded,
                        size: 18,
                        color: AppColors.deliveryGreen,
                      ),
              ),
            ],
          ),

          // Error loading history
          if (_loadError != null) ...[
            const SizedBox(height: 10),
            _ErrorStrip(message: _loadError!, onRetry: _load),
          ],

          // Unavailable strip
          if (!_loading &&
              _loadError == null &&
              _history != null &&
              !_history!.available) ...[
            const SizedBox(height: 10),
            _StatusStrip(
              color: Colors.amber.shade700,
              message: _history!.unavailableReason ??
                  'WhatsApp sending is not available.',
            ),
          ],

          const SizedBox(height: 14),
          const Divider(height: 1, color: AppColors.border),
          const SizedBox(height: 14),

          // ── Invoice section ──────────────────────────────────────────────
          _buildInvoiceSection(canEdit, canViewInvoices),

          // ── Result strip after a manual send ─────────────────────────────
          if (_lastResult != null) ...[
            const SizedBox(height: 10),
            _buildResultStrip(_lastResult!),
          ],

          const SizedBox(height: 14),
          const Divider(height: 1, color: AppColors.border),
          const SizedBox(height: 14),

          // ── Payment Receipts ─────────────────────────────────────────────
          _buildPaymentsSection(canEdit),

          const SizedBox(height: 14),
          const Divider(height: 1, color: AppColors.border),
          const SizedBox(height: 14),

          // ── Message History ──────────────────────────────────────────────
          _buildHistorySection(),
        ],
      ),
    );
  }

  Widget _buildInvoiceSection(bool canEdit, bool canViewInvoices) {
    final order = widget.order;
    final invoiceId = _s(order, const ['invoice_id', 'invoiceId']);
    final invoiceNumber = _s(order, const [
      'invoice_number',
      'invoiceNumber',
      'invoice_no',
    ]);
    final invoiceTotal = _d(order, const [
      'invoice_total',
      'invoicetotal',
      'grand_total',
      'grandTotal',
      'total',
    ]);
    final invoiceDate = _s(order, const ['invoice_date', 'invoiceDate']);

    final history = _history;
    final available = history?.available ?? true;
    final canSend = available && canEdit;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Order Invoice',
          style: AppTextStyles.bodyStrong.copyWith(color: AppColors.deliveryInk),
        ),
        const SizedBox(height: 8),
        if (invoiceId.isEmpty) ...[
          Text(
            'Invoice not generated yet.',
            style: AppTextStyles.secondary.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          if (canSend) ...[
            const SizedBox(height: 8),
            _ActionButton(
              label: 'Send Invoice',
              isBusy: _sendingInvoice,
              onTap: () => _sendInvoice(),
            ),
          ],
        ] else ...[
          _InvoiceRow(
            invoiceId: invoiceId,
            number: invoiceNumber.isEmpty ? invoiceId : invoiceNumber,
            total: invoiceTotal > 0 ? _money(invoiceTotal) : '',
            date: invoiceDate.isEmpty
                ? ''
                : _formatDate(invoiceDate),
            canSend: canSend,
            isSending: _sendingInvoice,
            canViewPdf: canViewInvoices,
            isViewBusy: _pdfBusy['inv-$invoiceId'] == true,
            isShareBusy: _pdfBusy['inv-share-$invoiceId'] == true,
            onSend: () => _sendInvoice(invoiceId: invoiceId),
            onView: canViewInvoices
                ? () => _openInvoicePdf(
                      invoiceId,
                      invoiceNumber.isEmpty ? 'Invoice' : invoiceNumber,
                    )
                : null,
            onShare: canViewInvoices
                ? () => _shareInvoicePdf(
                      invoiceId,
                      invoiceNumber.isEmpty ? 'Invoice' : invoiceNumber,
                    )
                : null,
          ),
        ],
      ],
    );
  }

  Widget _buildPaymentsSection(bool canEdit) {
    final order = widget.order;
    final orderId = _s(order, const ['id', 'order_id']);
    final allPayments = order['payments'];
    final payments = allPayments is List
        ? allPayments.whereType<Map>().where((p) {
            final pm = Map<String, dynamic>.from(p);
            final pOid = (pm['order_id'] ?? '').toString().trim();
            return pOid.isEmpty ||
                pOid == orderId ||
                pOid == widget.orderId;
          }).toList()
        : const <Map>[];

    final history = _history;
    final available = history?.available ?? true;
    final canSend = available && canEdit;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Payment Receipts',
          style: AppTextStyles.bodyStrong.copyWith(color: AppColors.deliveryInk),
        ),
        const SizedBox(height: 8),
        if (payments.isEmpty)
          Text(
            'No payments for this order yet.',
            style: AppTextStyles.secondary.copyWith(
              color: AppColors.textSecondary,
            ),
          )
        else
          for (int i = 0; i < payments.length; i++) ...[
            _PaymentReceiptRow(
              payment: Map<String, dynamic>.from(payments[i]),
              canSend: canSend,
              isSending: _sendingReceipts.contains(
                (payments[i]['id'] ?? '').toString(),
              ),
              isViewBusy:
                  _pdfBusy['rcpt-${payments[i]['id']}'] == true,
              isShareBusy:
                  _pdfBusy['rcpt-share-${payments[i]['id']}'] == true,
              onSend: () =>
                  _sendReceipt((payments[i]['id'] ?? '').toString()),
              onView: () => _openReceiptPdf(
                (payments[i]['id'] ?? '').toString(),
                _receiptLabel(Map<String, dynamic>.from(payments[i])),
              ),
              onShare: () => _shareReceiptPdf(
                (payments[i]['id'] ?? '').toString(),
                _receiptLabel(Map<String, dynamic>.from(payments[i])),
              ),
            ),
            if (i < payments.length - 1)
              const Divider(height: 16, color: AppColors.border),
          ],
      ],
    );
  }

  String _receiptLabel(Map<String, dynamic> p) =>
      _s(p, const ['receipt_number', 'receiptNumber']).isEmpty
          ? 'Receipt'
          : _s(p, const ['receipt_number', 'receiptNumber']);

  Widget _buildHistorySection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Message History',
          style: AppTextStyles.bodyStrong.copyWith(color: AppColors.deliveryInk),
        ),
        const SizedBox(height: 8),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.deliveryGreen,
                ),
              ),
            ),
          )
        else if (_history == null || _history!.messages.isEmpty)
          Text(
            'No WhatsApp messages for this order yet.',
            style: AppTextStyles.secondary.copyWith(
              color: AppColors.textSecondary,
            ),
          )
        else
          for (final msg in _history!.messages) _HistoryRow(message: msg),
      ],
    );
  }

  Widget _buildResultStrip(Map<String, String?> result) {
    final status = result['status'] ?? '';
    final error = result['error'] ?? '';
    final kind = result['kind'] ?? '';

    Color color;
    String text;
    if (status == 'sent') {
      color = Colors.green.shade700;
      text = kind == 'invoice'
          ? 'Invoice sent on WhatsApp.'
          : 'Receipt sent on WhatsApp.';
    } else if (status == 'queued') {
      color = Colors.blue.shade700;
      text = kind == 'invoice'
          ? 'Invoice queued for WhatsApp.'
          : 'Receipt queued for WhatsApp.';
    } else if (status == 'skipped') {
      color = Colors.amber.shade700;
      text = error.isNotEmpty ? error : 'Message was not sent.';
    } else {
      color = Colors.red.shade700;
      text = error.isNotEmpty ? error : 'Message could not be sent.';
    }

    return _StatusStrip(color: color, message: text);
  }
}

// ── Private sub-widgets ────────────────────────────────────────────────────

class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.deliverySurfaceBorder),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: child,
      );
}

class _Icon extends StatelessWidget {
  const _Icon(this.icon);
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        width: 36,
        height: 36,
        decoration: const BoxDecoration(
          color: AppColors.deliveryGreenSoft,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 18, color: AppColors.deliveryGreen),
      );
}

class _SmallButton extends StatelessWidget {
  const _SmallButton({required this.child, this.onTap});
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: child,
        ),
      );
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.label,
    required this.isBusy,
    required this.onTap,
  });
  final String label;
  final bool isBusy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 34,
        child: OutlinedButton(
          onPressed: isBusy ? null : onTap,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            side: const BorderSide(color: AppColors.deliveryGreen),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          child: isBusy
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.5,
                    color: AppColors.deliveryGreen,
                  ),
                )
              : Text(
                  label,
                  style: AppTextStyles.small
                      .copyWith(color: AppColors.deliveryGreen),
                ),
        ),
      );
}

class _IconButton extends StatelessWidget {
  const _IconButton({
    required this.icon,
    required this.tooltip,
    required this.isBusy,
    required this.onTap,
  });
  final IconData icon;
  final String tooltip;
  final bool isBusy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: isBusy ? null : onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: isBusy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: AppColors.deliveryGreen,
                    ),
                  )
                : Icon(icon, size: 18, color: AppColors.deliveryGreen),
          ),
        ),
      );
}

class _StatusStrip extends StatelessWidget {
  const _StatusStrip({required this.color, required this.message});
  final Color color;
  final String message;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Text(
          message,
          style: AppTextStyles.small.copyWith(color: color),
        ),
      );
}

class _ErrorStrip extends StatelessWidget {
  const _ErrorStrip({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.red.shade50,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.red.shade200),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                message,
                style: AppTextStyles.small.copyWith(color: Colors.red.shade700),
              ),
            ),
            TextButton(
              onPressed: onRetry,
              child: Text(
                'Retry',
                style: AppTextStyles.small
                    .copyWith(color: AppColors.deliveryGreen),
              ),
            ),
          ],
        ),
      );
}

class _InvoiceRow extends StatelessWidget {
  const _InvoiceRow({
    required this.invoiceId,
    required this.number,
    required this.total,
    required this.date,
    required this.canSend,
    required this.isSending,
    required this.canViewPdf,
    required this.isViewBusy,
    required this.isShareBusy,
    required this.onSend,
    this.onView,
    this.onShare,
  });

  final String invoiceId;
  final String number;
  final String total;
  final String date;
  final bool canSend;
  final bool isSending;
  final bool canViewPdf;
  final bool isViewBusy;
  final bool isShareBusy;
  final VoidCallback onSend;
  final VoidCallback? onView;
  final VoidCallback? onShare;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(
              Icons.description_outlined,
              size: 16,
              color: AppColors.deliveryGreen,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                [number, if (total.isNotEmpty) total].join(' · '),
                style: AppTextStyles.secondary
                    .copyWith(color: AppColors.deliveryInk),
              ),
            ),
          ],
        ),
        if (date.isNotEmpty) ...[
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.only(left: 22),
            child: Text(
              date,
              style: AppTextStyles.small
                  .copyWith(color: AppColors.textSecondary),
            ),
          ),
        ],
        const SizedBox(height: 8),
        Row(
          children: [
            if (canSend) ...[
              _ActionButton(
                label: 'Send Invoice',
                isBusy: isSending,
                onTap: onSend,
              ),
              const SizedBox(width: 6),
            ],
            if (canViewPdf) ...[
              _IconButton(
                icon: Icons.visibility_outlined,
                tooltip: 'View Invoice',
                isBusy: isViewBusy,
                onTap: onView,
              ),
              _IconButton(
                icon: Icons.download_outlined,
                tooltip: 'Download / Share Invoice',
                isBusy: isShareBusy,
                onTap: onShare,
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _PaymentReceiptRow extends StatelessWidget {
  const _PaymentReceiptRow({
    required this.payment,
    required this.canSend,
    required this.isSending,
    required this.isViewBusy,
    required this.isShareBusy,
    required this.onSend,
    required this.onView,
    required this.onShare,
  });

  final Map<String, dynamic> payment;
  final bool canSend;
  final bool isSending;
  final bool isViewBusy;
  final bool isShareBusy;
  final VoidCallback onSend;
  final VoidCallback onView;
  final VoidCallback onShare;

  static String _s(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v != null && v.toString().trim().isNotEmpty) return v.toString().trim();
    }
    return '';
  }

  static double _d(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = m[k];
      if (v is num) return v.toDouble();
      if (v is String) {
        final p = double.tryParse(v);
        if (p != null) return p;
      }
    }
    return 0.0;
  }

  static String _money(double v) =>
      '₹${v.toStringAsFixed(2).replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+\.)'), (m) => '${m[1]},')}';

  static String _formatDate(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    final local = dt.toLocal();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${local.day} ${months[local.month - 1]} ${local.year}';
  }

  @override
  Widget build(BuildContext context) {
    final amount = _d(payment, const ['amount', 'paid_amount']);
    final receiptNumber = _s(payment, const ['receipt_number', 'receiptNumber']);
    final mode = _s(payment, const ['payment_mode', 'payment_method', 'mode']);
    final dateStr = _s(payment, const ['received_on', 'payment_date', 'created_at']);
    final rawStatus = _s(payment, const ['status']).toLowerCase();
    final isVoided = const {'void', 'voided', 'cancelled', 'failed', 'rejected'}
        .contains(rawStatus);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(
              Icons.receipt_outlined,
              size: 16,
              color: AppColors.deliveryGreen,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                [
                  if (amount > 0) _money(amount),
                  if (receiptNumber.isNotEmpty) receiptNumber,
                ].join(' · '),
                style: AppTextStyles.secondary
                    .copyWith(color: AppColors.deliveryInk),
              ),
            ),
            if (isVoided)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: Text(
                  'Voided',
                  style: AppTextStyles.small
                      .copyWith(color: Colors.red.shade700),
                ),
              ),
          ],
        ),
        if (dateStr.isNotEmpty || mode.isNotEmpty) ...[
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.only(left: 22),
            child: Text(
              [_formatDate(dateStr), if (mode.isNotEmpty) mode]
                  .where((s) => s.isNotEmpty)
                  .join(' · '),
              style: AppTextStyles.small
                  .copyWith(color: AppColors.textSecondary),
            ),
          ),
        ],
        if (!isVoided) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              if (canSend) ...[
                _ActionButton(
                  label: 'Send Receipt',
                  isBusy: isSending,
                  onTap: onSend,
                ),
                const SizedBox(width: 6),
              ],
              _IconButton(
                icon: Icons.visibility_outlined,
                tooltip: 'View Receipt',
                isBusy: isViewBusy,
                onTap: onView,
              ),
              _IconButton(
                icon: Icons.download_outlined,
                tooltip: 'Download / Share Receipt',
                isBusy: isShareBusy,
                onTap: onShare,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.message});
  final WhatsAppMessage message;

  static String _formatDateTime(DateTime dt) {
    final local = dt.toLocal();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    final ampm = local.hour < 12 ? 'AM' : 'PM';
    return '${local.day} ${months[local.month - 1]} ${local.year}, $hour:$minute $ampm';
  }

  Color _statusColor() => switch (message.status) {
        'sent' => Colors.green.shade700,
        'queued' => Colors.blue.shade700,
        'failed' => Colors.red.shade700,
        'skipped' => Colors.amber.shade700,
        _ => AppColors.textSecondary,
      };

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 2),
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: _statusColor(),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '${message.kindLabel} · ${message.triggerLabel}',
                      style: AppTextStyles.secondary
                          .copyWith(color: AppColors.deliveryInk),
                    ),
                    const SizedBox(width: 6),
                    _StatusChip(
                      label: message.statusLabel,
                      color: _statusColor(),
                    ),
                  ],
                ),
                if (message.toPhone?.isNotEmpty == true) ...[
                  const SizedBox(height: 2),
                  Text(
                    message.toPhone!,
                    style: AppTextStyles.small
                        .copyWith(color: AppColors.textSecondary),
                  ),
                ],
                const SizedBox(height: 2),
                Text(
                  _formatDateTime(message.createdAt),
                  style: AppTextStyles.small
                      .copyWith(color: AppColors.textSecondary),
                ),
                if (message.documentName?.isNotEmpty == true) ...[
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      const Icon(
                        Icons.picture_as_pdf_outlined,
                        size: 12,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          message.documentName!,
                          style: AppTextStyles.small
                              .copyWith(color: AppColors.textSecondary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
                if ((message.error?.isNotEmpty ?? false) &&
                    (message.status == 'failed' ||
                        message.status == 'skipped')) ...[
                  const SizedBox(height: 4),
                  Text(
                    message.error!,
                    style: AppTextStyles.small
                        .copyWith(color: _statusColor()),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          style: AppTextStyles.small.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
}
