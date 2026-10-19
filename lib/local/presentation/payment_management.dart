import 'dart:math' show max;

import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../app_services.dart';
import '../domain/billing_models.dart';
import '../domain/models.dart';
import '../domain/order_payment.dart';
import 'bank_account.dart';
import 'billing.dart';
import 'common.dart';

class PaymentManagementPage extends StatelessWidget {
  const PaymentManagementPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final account = app.session.current;
    if (account?.role == null) {
      return const PageFrame(
        title: '결제 관리',
        children: [EmptyState.titleOnly('로그인 후 확인해 주세요')],
      );
    }
    final retailer = account!.role == AppRole.retailer;
    final invoices = app.workspace.invoices.where(
      (invoice) =>
          invoice.status != 'draft' &&
          (retailer
              ? invoice.retailerId == account.id
              : invoice.list('managerIds').contains(account.id)),
    );
    final pendingAmount = invoices.fold<int>(
      0,
      (sum, invoice) =>
          sum +
          max(0, invoice.adjustedTotalAmount - invoice.reportedReceiptAmount),
    );
    final awaitingAmount = invoices.fold<int>(
      0,
      (sum, invoice) => sum + invoice.pendingReceiptAmount,
    );
    final theme = TdsTheme.of(context);

    return PageFrame(
      title: '결제 관리',
      children: [
        const TdsSpacing(8),
        FigmaSurface(
          children: [
            Inset(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TdsText(
                    retailer ? '입금할 금액' : '입금 전 청구 금액',
                    typography: TdsTypography.t6,
                    color: theme.color('grey600'),
                  ),
                  const TdsSpacing(8),
                  TdsText(
                    billingMoney(pendingAmount),
                    typography: TdsTypography.t2,
                    fontWeight: TdsFontWeight.bold,
                  ),
                ],
              ),
            ),
            if (awaitingAmount > 0)
              QuantityRow('입금 확인 대기', billingMoney(awaitingAmount)),
          ],
        ),
        Section(retailer ? '결제 내역' : '청구·입금 내역'),
        FigmaSurface(
          children: [
            for (final tab in billingHistoryTabsForRole(account.role!))
              TdsListRow(
                contents: TdsListRowTexts(
                  type: TdsListRowTextType.row1TypeA,
                  top: Text(tab.label),
                ),
                right: TdsText(
                  '${billingHistoryCount(app, tab)}건',
                  typography: TdsTypography.t5,
                  fontWeight: TdsFontWeight.semibold,
                ),
                withArrow: true,
                onPressed: () =>
                    openPage(context, InvoiceListPage(initialTab: tab)),
              ),
          ],
        ),
        if (retailer) ...[
          const Section('결제 수단'),
          FigmaSurface(
            children: [
              const Item('계좌이체'),
              const QuantityRow('은행', platformBankName),
              const PlatformBankAccount(),
              const QuantityRow('예금주', platformBankHolder),
              const TdsSpacing(8),
              Inset(
                child: TdsButton(
                  display: TdsButtonDisplay.block,
                  variant: TdsButtonVariant.weak,
                  onPressed: () => openPage(
                    context,
                    const InvoiceListPage(
                      initialTab: BillingHistoryTab.retailerPendingTransfer,
                    ),
                  ),
                  child: const Text('입금할 청구서 보기'),
                ),
              ),
            ],
          ),
          FigmaSurface(
            children: [
              const Item(
                '카드 결제',
                trailing: TdsBadge(
                  size: TdsBadgeSize.xsmall,
                  color: TdsBadgeColor.elephant,
                  variant: TdsBadgeVariant.weak,
                  child: Text('준비 중'),
                ),
              ),
              const Inset(
                child: TdsButton(
                  display: TdsButtonDisplay.block,
                  variant: TdsButtonVariant.weak,
                  disabled: true,
                  child: Text('카드 결제 준비 중'),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
