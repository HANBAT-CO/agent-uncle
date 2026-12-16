import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../app_services.dart';
import '../domain/models.dart';
import 'billing.dart';
import 'common.dart';

class BillingHistorySection extends StatefulWidget {
  const BillingHistorySection({this.showAllLink = true, super.key});
  final bool showAllLink;

  @override
  State<BillingHistorySection> createState() => _BillingHistorySectionState();
}

class _BillingHistorySectionState extends State<BillingHistorySection> {
  BillingHistoryTab? _selectedTab;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final role = app.session.current?.role;
    if (role == null) {
      return const EmptyState.titleOnly('청구 내역을 확인할 수 없어요');
    }
    final tabs = billingHistoryTabsForRole(role);
    final selectedTab = tabs.contains(_selectedTab)
        ? _selectedTab!
        : defaultBillingHistoryTabForRole(role);
    final groups = billingHistoryGroups(app, selectedTab);
    final count = groups.fold<int>(
      0,
      (sum, group) => sum + group.entries.length,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Section(
          role == AppRole.retailer ? '청구, 입금 현황' : '청구, 회수 현황',
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          typography: TdsTypography.t4,
          fontWeight: TdsFontWeight.bold,
        ),
        BillingHistoryFilters(
          items: [
            for (final tab in tabs)
              (label: tab.label, count: billingHistoryCount(app, tab)),
          ],
          selectedIndex: tabs.indexOf(selectedTab),
          onChanged: (index) => setState(() => _selectedTab = tabs[index]),
        ),
        if (count == 0)
          FigmaSurface(
            children: [
              Item(switch (selectedTab) {
                BillingHistoryTab.retailerPendingTransfer => '송금 전 청구서가 없어요',
                BillingHistoryTab.retailerTransferCompleted =>
                  '송금 완료한 청구서가 없어요',
                BillingHistoryTab.unclePendingInvoice => '청구 전 내역이 없어요',
                BillingHistoryTab.uncleIssued => '청구 전송 내역이 없어요',
                BillingHistoryTab.unclePaidIn => '입금 완료 내역이 없어요',
              }),
            ],
          )
        else
          for (final group in groups) ...[
            if (group.title case final title?)
              Section(
                title,
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
                typography: TdsTypography.t6,
              ),
            for (final entry in group.entries)
              switch (entry.kind) {
                BillingHistoryEntryKind.invoice => BillingInvoiceCard(
                  invoice: entry.invoice!,
                  compact: true,
                  onTap: () => openPage<void>(
                    context,
                    InvoiceDetailPage(invoiceId: entry.invoice!.id),
                  ),
                ),
                BillingHistoryEntryKind.request => BillingInvoiceRequestCard(
                  request: entry.request!,
                  compact: true,
                  onTap: () => openPage<void>(
                    context,
                    OrderInvoicePage(requestId: entry.request!.id),
                  ),
                ),
              },
          ],
        if (widget.showAllLink)
          ActionButton(
            '청구 내역 모두 보기',
            onPressed: () =>
                openPage(context, InvoiceListPage(initialTab: selectedTab)),
          ),
      ],
    );
  }
}

class InvoiceSummary extends StatelessWidget {
  const InvoiceSummary({super.key});

  @override
  Widget build(BuildContext context) => const BillingHistorySection();
}
