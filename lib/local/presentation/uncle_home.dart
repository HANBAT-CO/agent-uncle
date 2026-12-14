import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../../core/theme/app_theme.dart';
import '../app_services.dart';
import '../domain/models.dart';
import 'common.dart';
import 'order_import.dart';
import 'billing_summary.dart';
import 'workflow_sync.dart';
import 'update_notice.dart';
import 'uncle_orders.dart';

class UncleDashboard extends StatelessWidget {
  const UncleDashboard({required this.onOpenOrders, super.key});
  final ValueChanged<UncleOrderFilter> onOpenOrders;

  @override
  Widget build(BuildContext context) {
    final requests = AppScope.of(context).workspace
        .records('requests')
        .map((record) => RequestRecord(record.id, record.data))
        .toList();
    Widget statusRow(UncleOrderFilter filter, {TdsBadgeColor? badgeColor}) {
      final rows = filterUncleOrders(requests, filter);
      return TdsListRow(
        key: ValueKey('uncle-status-${filter.name}'),
        semanticLabel: filter.label,
        verticalPadding: TdsListRowVerticalPadding.small,
        a11yLeftAlignment: TdsListRowAlignment.center,
        left: OrderStatusChipTheme(
          badgeColor: badgeColor ?? filter.color,
          child: TdsChip(
            kind: TdsChipKind.action,
            margin: TdsChipMargin.none,
            children: [TdsChipItem(text: filter.label, inert: true)],
          ),
        ),
        contents: TdsText(
          '${rows.length}',
          textAlign: TextAlign.right,
          typography: TdsTypography.t3,
          fontWeight: TdsFontWeight.bold,
        ),
        onPressed: () => onOpenOrders(filter),
      );
    }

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
                child: const TdsText(
                  '내 업무 현황',
                  typography: TdsTypography.t4,
                  fontWeight: TdsFontWeight.bold,
                ),
              ),
            ),
            statusRow(UncleOrderFilter.incoming),
            statusRow(UncleOrderFilter.inProgress),
            statusRow(
              UncleOrderFilter.delivered,
              badgeColor: TdsBadgeColor.elephant,
            ),
            statusRow(
              UncleOrderFilter.completed,
              badgeColor: TdsBadgeColor.blue,
            ),
            const TdsBorder(),
            statusRow(UncleOrderFilter.recheck),
          ],
        ),
        const BillingHistorySection(),
        const WorkflowSyncNotice(),
        const UpdateNotice(),
      ],
    );
  }
}

class UncleWorkTab extends StatelessWidget {
  const UncleWorkTab({this.ordersKey, super.key});
  final GlobalKey<UncleOrdersSectionState>? ordersKey;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      UncleOrdersSection(key: ordersKey),
      const WorkflowSyncNotice(),
      const TdsSpacing(32),
    ],
  );
}
