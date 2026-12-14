import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../../core/theme/app_theme.dart';
import '../app_services.dart';
import 'billing_summary.dart';
import '../domain/models.dart';
import 'common.dart';
import 'order_import.dart';
import 'workflow_sync.dart';
import 'update_notice.dart';
import 'retailer_orders.dart';

class RetailerDashboard extends StatelessWidget {
  const RetailerDashboard({required this.onOpenOrders, super.key});

  final ValueChanged<RetailerOrderFilter> onOpenOrders;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final now = DateTime.now();
    final requests = app.workspace
        .records('requests')
        .map((record) => RequestRecord(record.id, record.data))
        .toList();

    Widget statusRow(RetailerHomeStatus status) => TdsListRow(
      semanticLabel: status.label,
      verticalPadding: TdsListRowVerticalPadding.small,
      a11yLeftAlignment: TdsListRowAlignment.center,
      left: OrderStatusChipTheme(
        badgeColor: status.badgeColor,
        child: TdsChip(
          kind: TdsChipKind.action,
          margin: TdsChipMargin.none,
          children: [TdsChipItem(text: status.label, inert: true)],
        ),
      ),
      contents: TdsText(
        '${retailerHomeCount(requests, status, now: now)}',
        textAlign: TextAlign.right,
        typography: TdsTypography.t3,
        fontWeight: TdsFontWeight.bold,
      ),
      onPressed: () => onOpenOrders(status.filter),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const OrderImport(),
        FigmaSurface(
          margin: 16,
          padding: const EdgeInsets.symmetric(vertical: 8),
          style: FigmaSurfaceStyle.glass,
          grouped: true,
          children: [
            TdsListRow(
              verticalPadding: TdsListRowVerticalPadding.small,
              contents: Semantics(
                header: true,
                child: TdsText(
                  '내 사입 현황',
                  typography: TdsTypography.t4,
                  fontWeight: TdsFontWeight.bold,
                ),
              ),
            ),
            statusRow(RetailerHomeStatus.pendingConfirmation),
            statusRow(RetailerHomeStatus.inProgress),
            statusRow(RetailerHomeStatus.received),
            statusRow(RetailerHomeStatus.completed),
            const TdsBorder(),
            statusRow(RetailerHomeStatus.recheck),
          ],
        ),
        const BillingHistorySection(),
        const WorkflowSyncNotice(),
        const UpdateNotice(),
      ],
    );
  }
}
