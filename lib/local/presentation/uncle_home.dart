import 'package:flutter/widgets.dart';

import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';
import 'dashboard_counts.dart';
import '../app_services.dart';
import '../domain/models.dart';
import 'billing_summary.dart';
import 'order_import.dart';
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
    CountEntry entry(UncleOrderFilter status) => (
      label: status.label,
      count: filterUncleOrders(requests, status).length,
      key: ValueKey('uncle-status-${status.name}'),
      open: () => onOpenOrders(status),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DashboardCounts(
          title: '내 업무 현황',
          entries: [
            entry(UncleOrderFilter.incoming),
            entry(UncleOrderFilter.inProgress),
            entry(UncleOrderFilter.delivered),
            entry(UncleOrderFilter.completed),
          ],
          recheck: entry(UncleOrderFilter.recheck),
          openAll: () => onOpenOrders(UncleOrderFilter.all),
        ),
        const OrderImport(),
        const BillingHistorySection(showAllLink: false),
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
      UncleOrdersSection(
        key: ordersKey,
        afterSearch: const OrderImport(compact: true),
      ),
      const WorkflowSyncNotice(),
      const TdsSpacing(32),
    ],
  );
}
