import 'package:flutter/widgets.dart';
import 'package:agent_uncle/core/ui/app_ui.dart';

import '../../features/order_summary/order_candidate.dart';
import '../../features/order_summary/summary_app.dart';
import '../../features/order_summary/summary_service.dart';
import '../app_services.dart';
import '../domain/models.dart';
import 'common.dart';
import 'requests.dart';

class OrderImport extends StatelessWidget {
  const OrderImport({super.key, required this.onProfile});
  final VoidCallback onProfile;
  Future<void> open(BuildContext context, AppServices app, Account user) async {
    final access = app.summaryFor!(user.id);
    final history = app.summaryHistory;
    void review(List<OrderSummary> summaries) {
      if (!context.mounted || history != app.summaryHistory) return;
      if (summaries.any((summary) => summary.rows.isNotEmpty)) {
        openPage(context, _ReviewList(history, summaries));
      }
    }

    await openPage(
      context,
      OrderSummaryApp(
        history: history,
        picker: app.orderPicker,
        transport: access,
        onProfile: () {
          if (!context.mounted || history != app.summaryHistory) return;
          Navigator.of(context).pop();
          onProfile();
        },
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
    return TdsTextButton(
      size: TdsTextButtonSize.small,
      semanticLabel: 'AI 주문서 가져오기',
      onPressed: () => open(context, app, user),
      child: const Text('AI 주문서'),
    );
  }
}

class _ReviewList extends StatelessWidget {
  const _ReviewList(this.history, this.summaries);
  final SummaryHistory history;
  final List<OrderSummary> summaries;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (history != app.summaryHistory) return const SizedBox.shrink();
    return PageFrame(
      title: '주문서 검토',
      body: ListenableBuilder(
        listenable: history,
        builder: (context, _) {
          final items = history.candidates(summaries);
          return ListView.builder(
            itemCount: items.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (history.progressLabel case final label?)
                      Semantics(liveRegion: true, child: Info(label)),
                    Info('도매처 ${items.length}건을 원본과 대조해 한 곳씩 요청하세요.'),
                  ],
                );
              }
              final candidate = items[index - 1];
              final sent =
                  candidate.sent || app.workspace.request(candidate.id) != null;
              final vendor = textOf(candidate.pickup, 'wholesaler');
              final market = textOf(candidate.pickup, 'market');
              final location = textOf(candidate.pickup, 'location');
              return Item(
                "$index. ${vendor.isEmpty ? '도매처 미확인' : vendor}${sent ? ' · 요청 완료' : ''}",
                key: ValueKey('order-row-$index'),
                subtitle: [
                  if (candidate.overlaps) '중복 확인 필요',
                  market.isEmpty ? '시장 미확인' : market,
                  location.isEmpty ? '주소 확인 필요' : location,
                  candidate.evidence,
                ].join(' · '),
                onTap: sent
                    ? () => openPage(context, RequestDetailPage(candidate.id))
                    : () async {
                        await openPage(
                          context,
                          RequestEditor(candidate: candidate),
                        );
                        if (context.mounted && history == app.summaryHistory) {
                          history.refreshReview();
                        }
                      },
              );
            },
          );
        },
      ),
      children: const [],
    );
  }
}
