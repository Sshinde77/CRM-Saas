import 'package:flutter/material.dart';

import '../../../models/field_work.dart';

import '../../../core/theme/app_text_styles.dart';
import '../../../constants/app_colors.dart';
import '../../../models/end_of_day_return_models.dart';
import '../../../providers/api_provider.dart';
import '../../../routes/app_router.dart';
import '../../../widgets/delivery/delivery_bottom_navigation.dart';
import '../../../widgets/delivery/delivery_partner_sidebar.dart';
import '../../../widgets/delivery/delivery_top_bar.dart';
import 'widgets/end_of_day_empty_state.dart';
import 'widgets/end_of_day_shared.dart';
import 'widgets/reconciliation_summary.dart';
import 'widgets/stock_reconciliation_form.dart';
import 'widgets/stock_return_form.dart';

enum _EndOfDayStep { returnStock, reconcile, summary }

class EndOfDayReturnScreen extends StatefulWidget {
  /// A specific load to close, such as one left open on an earlier day. When
  /// null the signed-in partner's current load is used.
  final Map<String, dynamic>? sessionData;

  const EndOfDayReturnScreen({super.key, this.sessionData});

  @override
  State<EndOfDayReturnScreen> createState() => _EndOfDayReturnScreenState();
}

class _EndOfDayReturnScreenState extends State<EndOfDayReturnScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  Future<EndOfDaySession?>? _future;
  EndOfDaySession? _session;
  _EndOfDayStep _step = _EndOfDayStep.returnStock;
  bool _isSavingReturn = false;
  bool _isSavingReconciliation = false;
  String? _returnError;
  String? _reconciliationError;
  List<ReconciliationLine> _summaryLines = const [];
  Map<String, double> _pendingReturns = const {};
  Set<String> _editedReturns = {};
  List<ClosureLine> _submittedLines = const [];
  final _attempt = ClosingAttempt();
  bool _didStartLoad = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didStartLoad) {
      _future = _load();
      _didStartLoad = true;
    }
  }

  /// `draft` / `pending` while the load is not confirmed, else null.
  String? _unconfirmedState;

  bool get _isPushed => widget.sessionData != null;

  Future<EndOfDaySession?> _load() async {
    final data = widget.sessionData;
    if (data != null) return _show(EndOfDaySession.fromJson(data));
    final provider = ApiProviderScope.of(context);
    final authMe = await provider.fetchAuthMe();
    final currentUser = provider.currentUser ?? authMe?.user;
    final deliveryPartnerId = currentUser?.id?.trim();
    if (deliveryPartnerId == null || deliveryPartnerId.isEmpty) {
      throw const _EndOfDayException('Delivery partner id is missing.');
    }

    final rawSession = await provider.fetchCurrentVehicleStock(
      deliveryPartnerId,
    );
    if (rawSession == null) return null;
    return _show(EndOfDaySession.fromJson(rawSession));
  }

  EndOfDaySession _show(EndOfDaySession session) {
    _unconfirmedState =
        session.loadStatus == 'draft' || session.loadStatus == 'pending'
        ? session.loadStatus
        : null;
    if (mounted) {
      setState(() => _session = session);
    }
    return session;
  }

  Future<void> _refresh() async {
    final request = _load();
    setState(() { _future = request; });
    await request;
  }

  Future<void> _saveReturn(
    Map<String, double> returns,
    Set<String> edited,
  ) async {
    final session = _session;
    if (session == null) return;
    setState(() {
      _returnError = null;
      _pendingReturns = Map<String, double>.from(returns);
      _editedReturns = edited;
      _attempt.reset();
      _step = _EndOfDayStep.reconcile;
    });
  }

  Future<void> _saveReconciliation({
    required Map<String, double> physicalCounts,
    required String notes,
  }) async {
    final session = _session;
    if (session == null ||
        _isSavingReconciliation ||
        _step == _EndOfDayStep.summary)
      return;
    if (_attempt.reconciled &&
        !_attempt.canRetry(session.id, physicalCounts, notes.trim())) {
      setState(
        () => _reconciliationError = 'Counts already reconciled. Restore the original counts and notes to retry only the return.',
      );
      return;
    }
    setState(() {
      _reconciliationError = null;
      _isSavingReconciliation = true;
    });

    try {
      final payloadItems = session.items.map((item) {
        return {
          'loading_item_id': item.id,
          'product_id': item.productId,
          'variant_id': item.variantId,
          'physical_qty': physicalCounts[item.id] ?? 0,
        };
      }).toList();
      final provider = ApiProviderScope.of(context);
      if (!_attempt.reconciled) {
        await provider.reconcileVehicleStock(
          sessionId: session.id,
          payload: {'notes': notes.trim(), 'items': payloadItems},
        );
        _attempt.remember(session.id, physicalCounts, notes.trim());
        if (!mounted) return;
      }

      // Only quantities the partner typed are sent. For every other line the
      // server returns what is left less what open deliveries still need.
      final returnItems = [
        for (final item in session.items)
          if (_editedReturns.contains(item.id))
            {
              'product_id': item.productId,
              if (item.variantId.isNotEmpty) 'variant_id': item.variantId,
              'returned_qty': _pendingReturns[item.id] ?? 0,
            },
      ];
      final response = await provider.submitEndOfDayReturn(
        sessionId: session.id,
        items: returnItems,
      );
      final nextSession =
          _sessionFromResponse(response) ??
          session.copyWithItems(
            session.items
                .map(
                  (item) => item.copyWithReturn(_pendingReturns[item.id] ?? 0),
                )
                .toList(),
          );

      final lines = session.items.map((item) {
        return ReconciliationLine(
          item: item,
          expected: item.expectedClosingQuantity,
          physical: physicalCounts[item.id] ?? 0,
        );
      }).toList();

      if (!mounted) return;
      setState(() {
        _session = nextSession;
        _summaryLines = lines;
        _submittedLines = ClosureLine.fromSession(response);
        _step = _EndOfDayStep.summary;
      });
      // Say only what the server reports: it decides whether approval is due.
      _showSnack(
        nextSession.isPendingApproval
            ? 'Submitted. Waiting for Admin/Accountant approval.'
            : 'Reconciliation saved and return submitted.',
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _reconciliationError = _attempt.reconciled
            ? 'Counts saved. Return not confirmed. Verify stock before retrying the return.'
            : 'Reconciliation not confirmed. Check stock before retrying.';
      });
    } finally {
      if (mounted) {
        setState(() => _isSavingReconciliation = false);
      }
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.deliveryGreen,
          content: Text(message),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: const Color(0xFFF8FAF9),
      drawer: _isPushed
          ? null
          : const DeliveryPartnerSidebar(
              currentRoute: AppRoutes.deliveryEndOfDay,
            ),
      bottomNavigationBar: _isPushed
          ? null
          : const DeliveryBottomNavigation(currentIndex: -1),
      body: SafeArea(
        bottom: false,
        child: FutureBuilder<EndOfDaySession?>(
          future: _future,
          builder: (context, snapshot) {
            final session = _session ?? snapshot.data;
            final isLoading =
                snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData;

            return Column(
              children: [
                DeliveryTopBar(
                  title: _title,
                  subtitle: _subtitle,
                  leadingIcon:
                      _step == _EndOfDayStep.returnStock && !_isPushed
                      ? Icons.menu_rounded
                      : Icons.arrow_back_rounded,
                  onLeadingTap: _handleLeadingTap,
                ),
                Expanded(
                  child: RefreshIndicator(
                    color: AppColors.deliveryGreen,
                    onRefresh: _refresh,
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(
                        parent: BouncingScrollPhysics(),
                      ),
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 116),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 820),
                          child: isLoading
                              ? const EndOfDayLoadingState()
                              : snapshot.hasError
                              ? Column(
                                  children: [
                                    EndOfDayErrorBanner(
                                      message: _cleanError(snapshot.error),
                                      onDismiss: () {},
                                    ),
                                    const SizedBox(height: 12),
                                    const EndOfDayEmptyState(),
                                  ],
                                )
                              : session != null &&
                                    session.items.isNotEmpty &&
                                    _unconfirmedState != null
                              ? EndOfDayEmptyState(
                                  title: _unconfirmedState == 'draft'
                                      ? 'Load is still in Draft'
                                      : 'Load is Pending confirmation',
                                  message:
                                      'Confirm your vehicle load before closing the day.',
                                  buttonLabel: 'Confirm Load',
                                )
                              : session == null || session.items.isEmpty
                              ? const EndOfDayEmptyState()
                              : session.isPendingApproval &&
                                    _step != _EndOfDayStep.summary
                              ? const _ApprovalNotice(
                                  title: 'Pending Approval',
                                  message:
                                      'This load is waiting for an Admin or '
                                      'Accountant to approve the closure.',
                                )
                              : Column(
                                  children: [
                                    if (session.isRejected &&
                                        _step != _EndOfDayStep.summary) ...[
                                      _ApprovalNotice(
                                        title: 'Closure rejected',
                                        message:
                                            session.rejectionReason.isEmpty
                                            ? 'Check the quantities and submit '
                                                  'again.'
                                            : session.rejectionReason,
                                      ),
                                      const SizedBox(height: 12),
                                    ],
                                    _EndOfDayProgress(
                                      step: _step,
                                      session: session,
                                    ),
                                    const SizedBox(height: 12),
                                    _buildStep(session),
                                  ],
                                ),
                        ),
                      ),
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

  Widget _buildStep(EndOfDaySession session) {
    return switch (_step) {
      _EndOfDayStep.returnStock => StockReturnForm(
        session: session,
        error: _returnError,
        isSaving: _isSavingReturn,
        onDismissError: () => setState(() => _returnError = null),
        onSubmit: _saveReturn,
      ),
      _EndOfDayStep.reconcile => StockReconciliationForm(
        session: session,
        error: _reconciliationError,
        isSaving: _isSavingReconciliation,
        onDismissError: () => setState(() => _reconciliationError = null),
        onSubmit: _saveReconciliation,
      ),
      _EndOfDayStep.summary => Column(
        children: [
          if (_submittedLines.isNotEmpty) ...[
            _ApprovalNotice(
              title: 'Submitted for return',
              message: [
                for (final line in _submittedLines)
                  '${line.productName}: ${qty(line.returned ?? 0)}'
                      '${(line.held ?? 0) > 0 ? ' (${qty(line.held!)} kept for open orders)' : ''}',
              ].join('\n'),
            ),
            const SizedBox(height: 12),
          ],
          if (session.isPendingApproval) ...[
            const _ApprovalNotice(
              title: 'Pending Approval',
              message:
                  'The load closes and returns reach inventory only after '
                  'an Admin or Accountant approves.',
            ),
            const SizedBox(height: 12),
          ],
          ReconciliationSummary(
            lines: _summaryLines,
            onDone: _isPushed ? () => Navigator.of(context).pop(true) : null,
          ),
        ],
      ),
    };
  }

  void _handleLeadingTap() {
    if (_isSavingReconciliation) return;
    if (_step == _EndOfDayStep.summary ||
        _step == _EndOfDayStep.returnStock ||
        _attempt.reconciled) {
      if (_isPushed) {
        Navigator.of(context).pop(_step == _EndOfDayStep.summary);
      } else {
        _scaffoldKey.currentState?.openDrawer();
      }
      return;
    }
    setState(() {
      _step = _step == _EndOfDayStep.summary
          ? _EndOfDayStep.reconcile
          : _EndOfDayStep.returnStock;
    });
  }

  String get _title {
    return switch (_step) {
      _EndOfDayStep.returnStock => 'End of Day Return',
      _EndOfDayStep.reconcile => 'Stock Reconciliation',
      _EndOfDayStep.summary => 'Reconciliation Summary',
    };
  }

  String get _subtitle {
    return switch (_step) {
      _EndOfDayStep.returnStock =>
        'Record returned stock against what was loaded this morning',
      _EndOfDayStep.reconcile =>
        'Count physical stock against expected closing quantity.',
      _EndOfDayStep.summary =>
        'Physical count variance against expected closing stock.',
    };
  }
}

class _ApprovalNotice extends StatelessWidget {
  final String title;
  final String message;

  const _ApprovalNotice({required this.title, required this.message});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: EndOfDayCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: AppTextStyles.sectionHeading),
            const SizedBox(height: 6),
            Text(message, style: AppTextStyles.smallStrong),
          ],
        ),
      ),
    );
  }
}

class _EndOfDayProgress extends StatelessWidget {
  final _EndOfDayStep step;
  final EndOfDaySession session;

  const _EndOfDayProgress({required this.step, required this.session});

  int get _stepIndex => switch (step) {
    _EndOfDayStep.returnStock => 0,
    _EndOfDayStep.reconcile => 1,
    _EndOfDayStep.summary => 2,
  };

  @override
  Widget build(BuildContext context) {
    final loaded = session.items.fold<double>(
      0,
      (sum, item) => sum + item.loadedQuantity,
    );
    final delivered = session.items.fold<double>(
      0,
      (sum, item) => sum + item.deliveredQuantity,
    );
    final expected = session.items.fold<double>(
      0,
      (sum, item) => sum + item.expectedClosingQuantity,
    );

    return EndOfDayCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const _EndOfDayIconBox(icon: Icons.assignment_return_rounded),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      session.vehicleNumber.trim().isEmpty
                          ? 'End of Day Session'
                          : session.vehicleNumber,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.cardTitle.copyWith(
                        color: AppColors.deliveryInk,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${session.items.length} products to close',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.smallStrong,
                    ),
                  ],
                ),
              ),
              _StepPill(step: step),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _EndOfDayMetric(
                  label: 'Loaded',
                  value: qty(loaded),
                  color: AppColors.deliveryBlue,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _EndOfDayMetric(
                  label: 'Delivered',
                  value: qty(delivered),
                  color: AppColors.deliveryOrange,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _EndOfDayMetric(
                  label: 'Expected',
                  value: qty(expected),
                  color: AppColors.deliveryGreen,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _StepDot(label: 'Return', active: _stepIndex >= 0),
              const _StepLine(),
              _StepDot(label: 'Count', active: _stepIndex >= 1),
              const _StepLine(),
              _StepDot(label: 'Summary', active: _stepIndex >= 2),
            ],
          ),
        ],
      ),
    );
  }
}

class _EndOfDayMetric extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _EndOfDayMetric({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.16)),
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

class _EndOfDayIconBox extends StatelessWidget {
  final IconData icon;

  const _EndOfDayIconBox({required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: AppColors.deliveryGreenSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: AppColors.deliveryGreen.withValues(alpha: 0.12),
        ),
      ),
      child: Icon(icon, color: AppColors.deliveryGreen, size: 20),
    );
  }
}

class _StepPill extends StatelessWidget {
  final _EndOfDayStep step;

  const _StepPill({required this.step});

  @override
  Widget build(BuildContext context) {
    final label = switch (step) {
      _EndOfDayStep.returnStock => 'Return',
      _EndOfDayStep.reconcile => 'Count',
      _EndOfDayStep.summary => 'Done',
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.deliveryGreenSoft,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: AppColors.deliveryGreen.withValues(alpha: 0.18),
        ),
      ),
      child: Text(
        label,
        style: AppTextStyles.smallStrong.copyWith(
          color: AppColors.deliveryGreen,
        ),
      ),
    );
  }
}

class _StepDot extends StatelessWidget {
  final String label;
  final bool active;

  const _StepDot({required this.label, required this.active});

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.deliveryGreen : AppColors.textMuted;
    return Column(
      children: [
        Icon(
          active ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
          color: color,
          size: 18,
        ),
        const SizedBox(height: 3),
        Text(label, style: AppTextStyles.smallStrong.copyWith(color: color)),
      ],
    );
  }
}

class _StepLine extends StatelessWidget {
  const _StepLine();

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        height: 1,
        margin: const EdgeInsets.fromLTRB(6, 0, 6, 18),
        color: AppColors.deliverySurfaceBorder,
      ),
    );
  }
}

EndOfDaySession? _sessionFromResponse(Map<String, dynamic> response) {
  for (final key in const [
    'data',
    'session',
    'vehicle_stock',
    'vehicleStock',
  ]) {
    final value = response[key];
    if (value is Map<String, dynamic>) {
      return EndOfDaySession.fromJson(value);
    }
  }
  return null;
}

String _cleanError(Object? error) {
  final text = error?.toString().trim() ?? '';
  if (text.isEmpty) return 'Something went wrong.';
  return text.replaceFirst('ApiException: ', '');
}

class _EndOfDayException implements Exception {
  final String message;

  const _EndOfDayException(this.message);

  @override
  String toString() => message;
}
