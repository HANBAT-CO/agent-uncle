import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../../features/order_summary/order_candidate.dart';
import '../../features/order_summary/summary_app.dart';
import '../../features/order_summary/summary_service.dart';
import '../../features/order_summary/summary_review.dart';
import '../app_services.dart';
import '../domain/models.dart';
import 'common.dart';
import 'capture_review.dart';
import 'requests.dart';

class OrderImport extends StatelessWidget {
  const OrderImport({this.compact = false, super.key});
  final bool compact;
  Future<void> open(BuildContext context, AppServices app, Account user) async {
    final history = app.summaryHistory;
    final access = app.summaryFor;
    bool current() => context.mounted && identical(history, app.summaryHistory);
    Future<void> review(List<OrderSummary> summaries) async {
      if (!current()) return;
      final items = history.candidates(summaries);
      if (items.isNotEmpty) {
        await openPage(context, _ReviewList(items, history));
      }
    }

    Future<void> analyze(OrderInputSource? source) async {
      if (!current() || access == null) return;
      await openPage(
        context,
        OrderSummaryApp(
          history: history,
          terms: app.personalTerms,
          picker: app.orderPicker,
          transport: access(user.id),
          autoOpen: source != null,
          initialSource: source,
          retailerLabel:
              user.role == AppRole.retailer && user.name.trim().isNotEmpty
              ? user.name.trim()
              : null,
          onClose: () => Navigator.of(context).pop(),
          onReview: user.role == AppRole.retailer ? review : null,
        ),
      );
    }

    await openPage(
      context,
      CaptureReview(
        picker: app.orderPicker,
        store: app.personalTerms,
        session: history,
        onAnalyze: access == null ? null : analyze,
        allowPhotos: canReadCapturePhotos,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final user = app.session.current;
    if (user == null || !user.complete || user.b('deletionPending')) {
      return const SizedBox.shrink();
    }
    final routeKey = ValueKey(
      app.summaryFor == null ? 'order-local-screen' : 'order-ai-workspace',
    );
    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
        child: TdsButton(
          key: routeKey,
          size: TdsButtonSize.medium,
          display: TdsButtonDisplay.block,
          onPressed: () => open(context, app, user),
          child: const Text('AI 주문서'),
        ),
      );
    }
    final large = TdsTheme.of(context).platform.fontScale > 130;
    const title = TdsText(
      'AI 주문서',
      typography: TdsTypography.t5,
      fontWeight: TdsFontWeight.bold,
    );
    final button = TdsButton(
      key: routeKey,
      size: TdsButtonSize.medium,
      display: large ? TdsButtonDisplay.block : TdsButtonDisplay.inline,
      onPressed: () => open(context, app, user),
      child: const Text('주문서 가져오기'),
    );
    return FigmaSurface(
      radius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      children: [
        if (large)
          title
        else
          Row(
            children: [
              const Expanded(child: title),
              button,
            ],
          ),
        const TdsSpacing(4),
        Text(
          app.summaryFor != null || canReadCapturePhotos
              ? '사진 · 텍스트 · 엑셀'
              : '텍스트 · 엑셀',
        ),
        if (large) ...[const TdsSpacing(8), button],
      ],
    );
  }
}

class _ReviewList extends StatefulWidget {
  const _ReviewList(this.items, this.session);
  final SummaryHistory session;
  final List<OrderCandidate> items;
  @override
  State<_ReviewList> createState() => _ReviewListState();
}

class _ReviewListState extends State<_ReviewList> {
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (!identical(app.summaryHistory, widget.session)) {
      return const PageFrame(
        title: '주문서 검토',
        children: [Info('계정이 바뀌었어요. 다시 열어 주세요.')],
      );
    }
    final items = widget.items;
    final user = app.session.current;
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
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Item(
                "$index. ${candidate.title} · ${sent ? '요청 완료' : candidate.kind}",
                key: ValueKey('order-row-$index'),
                subtitle: [
                  row['market'] ?? '시장 미확인',
                  row['vendor'] ?? '도매처 미확인',
                  candidate.displayRetailer(user?.name) ?? '소매처 미확인',
                  if (candidate.option.isNotEmpty) candidate.option,
                  row['quantity'] == null ? '수량 확인 필요' : "${row['quantity']}개",
                  row['address'] ?? '주소 확인 필요',
                  candidate.evidence,
                ].join(' · '),
                onTap: sent
                    ? () => openPage(context, RequestDetailPage(candidate.id))
                    : candidate.canOrder
                    ? () =>
                          openPage(context, RequestEditor(candidate: candidate))
                    : null,
              ),
              if (!sent)
                Align(
                  alignment: Alignment.centerRight,
                  child: Inset(
                    child: TdsTextButton(
                      key: ValueKey('order-names-$index'),
                      size: TdsTextButtonSize.medium,
                      onPressed: () async {
                        final saved = await editSummaryNames(
                          context,
                          candidate,
                          retailerLabel: user?.name,
                        );
                        if (saved && mounted) setState(() {});
                      },
                      child: const Text('시장·도매처·소매처 수정'),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      children: const [],
    );
  }
}
