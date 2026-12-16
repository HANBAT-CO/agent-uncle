import 'package:flutter/widgets.dart';

import 'dashboard_counts.dart';
import '../app_services.dart';
import 'billing_summary.dart';
import 'order_import.dart';
import '../domain/models.dart';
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

    CountEntry entry(RetailerHomeStatus status) => (
      label: status.label,
      count: retailerHomeCount(requests, status, now: now),
      key: ValueKey('retailer-status-${status.name}'),
      open: () => onOpenOrders(status.filter),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DashboardCounts(
          title: '내 사입 현황',
          entries: [
            entry(RetailerHomeStatus.pendingConfirmation),
            entry(RetailerHomeStatus.inProgress),
            entry(RetailerHomeStatus.received),
            entry(RetailerHomeStatus.completed),
          ],
          recheck: entry(RetailerHomeStatus.recheck),
          openAll: () => onOpenOrders(RetailerOrderFilter.all),
        ),
        const OrderImport(),
        const BillingHistorySection(showAllLink: false),
        const WorkflowSyncNotice(),
        const UpdateNotice(),
      ],
    );
  }
}
