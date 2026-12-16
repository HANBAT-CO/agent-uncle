import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../../features/order_summary/order_candidate.dart';
import '../../features/order_summary/summary_app.dart';
import '../../features/order_summary/summary_service.dart';
import '../app_services.dart';
import '../domain/models.dart';
import 'common.dart';
import 'requests.dart';

class OrderImport extends StatelessWidget {
  const OrderImport({super.key});
  Future<void> open(BuildContext context, AppServices app, Account user) async {
    final access = app.summaryFor!(user.id);
    final history = app.summaryHistory;
    void review(List<OrderSummary> summaries) {
      if (!context.mounted || history != app.summaryHistory) return;
      final items = history.candidates(summaries);
      if (items.isNotEmpty) openPage(context, _ReviewList(items));
    }

    await openPage(
      context,
      OrderSummaryApp(
        history: history,
        picker: app.orderPicker,
        transport: access,
        autoOpen: false,
        retailerLabel:
            user.role == AppRole.retailer && user.name.trim().isNotEmpty
            ? user.name.trim()
            : null,
        onClose: () => Navigator.of(context).pop(),
        onReview: user.complete && user.role == AppRole.retailer
            ? review
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final user = app.session.current;
    if (user == null ||
        !user.complete ||
        user.b('deletionPending') ||
        app.summaryFor == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 12),
      child: FigmaSurface(
        radius: 20,
        tinted: true,
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TdsBadge(
                size: TdsBadgeSize.medium,
                color: TdsBadgeColor.teal,
                variant: TdsBadgeVariant.weak,
                child: Text('AI 주문서'),
              ),
            ),
          ),
          const Section(
            '사진으로 사입 시작',
            typography: TdsTypography.t3,
            fontWeight: TdsFontWeight.bold,
            padding: EdgeInsets.fromLTRB(12, 10, 12, 4),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Text('주문서 요약에서 사진과 엑셀을 추가하세요.'),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: TdsButton(
              key: const ValueKey('order-ai-workspace'),
              size: TdsButtonSize.large,
              display: TdsButtonDisplay.block,
              onPressed: () => open(context, app, user),
              child: const Text('주문서 요약 열기'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReviewList extends StatelessWidget {
  const _ReviewList(this.items);
  final List<OrderCandidate> items;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return PageFrame(
      title: '주문서 검토',
      body: ListView.builder(
        itemCount: items.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return const Info(
              '원본과 대조해 한 품목씩 수정하고 요청하세요. 취소·반품 등은 새 주문으로 전송되지 않아요.',
            );
          }
          final candidate = items[index - 1];
          final row = candidate.row;
          final sent =
              candidate.sent || app.workspace.request(candidate.id) != null;
          final canOrder = row['kind'] == 'order' || row['kind'] == null;
          return Item(
            "$index. ${row['product'] ?? '품명 미확인'} · ${sent ? '요청 완료' : candidate.kind}",
            key: ValueKey('order-row-$index'),
            subtitle: [
              row['vendor'] ?? '도매처 미확인',
              if (candidate.option.isNotEmpty) candidate.option,
              row['quantity'] == null ? '수량 확인 필요' : "${row['quantity']}개",
              if (row['address'] == null) '주소 확인 필요',
              candidate.evidence,
            ].join(' · '),
            onTap: sent
                ? () => openPage(context, RequestDetailPage(candidate.id))
                : canOrder
                ? () => openPage(context, RequestEditor(candidate: candidate))
                : null,
          );
        },
      ),
      children: const [],
    );
  }
}
