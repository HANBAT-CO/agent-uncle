import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../app_services.dart';
import '../domain/models.dart';
import 'common.dart';
import 'billing.dart';
import 'delivery.dart';
import 'requests.dart';
import 'order_history.dart';

enum UncleOrderFilter {
  all,
  incoming,
  awaitingReply,
  inProgress,
  awaitingDelivery,
  awaitingReceipt,
  backorder,
  recheck,
  issues,
  delivered,
  completed,
}

extension UncleOrderFilterInfo on UncleOrderFilter {
  String get label => switch (this) {
    UncleOrderFilter.all => '전체 내역',
    UncleOrderFilter.incoming => '사입 요청',
    UncleOrderFilter.awaitingReply => '답변 대기',
    UncleOrderFilter.inProgress => '사입 중',
    UncleOrderFilter.awaitingDelivery => '전달 대기',
    UncleOrderFilter.awaitingReceipt => '수령 대기',
    UncleOrderFilter.backorder => '미송',
    UncleOrderFilter.recheck => '재확인',
    UncleOrderFilter.issues => '재확인',
    UncleOrderFilter.delivered => '배송 완료',
    UncleOrderFilter.completed => '입금 완료',
  };

  TdsBadgeColor get color => switch (this) {
    UncleOrderFilter.incoming => TdsBadgeColor.yellow,
    UncleOrderFilter.inProgress => TdsBadgeColor.green,
    UncleOrderFilter.awaitingDelivery => TdsBadgeColor.green,
    UncleOrderFilter.awaitingReceipt => TdsBadgeColor.teal,
    UncleOrderFilter.recheck || UncleOrderFilter.issues => TdsBadgeColor.red,
    UncleOrderFilter.all ||
    UncleOrderFilter.completed => TdsBadgeColor.elephant,
    _ => TdsBadgeColor.blue,
  };

  String get emptyTitle => switch (this) {
    UncleOrderFilter.all => '아직 사입 요청이 없어요',
    UncleOrderFilter.incoming => '확인할 새 요청이 없어요',
    UncleOrderFilter.awaitingReply => '상대방 확인을 기다리는 요청이 없어요',
    UncleOrderFilter.inProgress => '진행 중인 사입이 없어요',
    UncleOrderFilter.awaitingDelivery => '지금 전달할 물품이 없어요',
    UncleOrderFilter.awaitingReceipt => '수령을 기다리는 물품이 없어요',
    UncleOrderFilter.backorder => '남아 있는 미송이 없어요',
    UncleOrderFilter.recheck || UncleOrderFilter.issues => '다시 확인할 사입이 없어요',
    UncleOrderFilter.delivered => '배송 완료한 사입이 아직 없어요',
    UncleOrderFilter.completed => '입금 완료한 사입이 아직 없어요',
  };
}

bool uncleNeedsRecheck(RequestRecord request) =>
    request.overdue ||
    request.needsReply ||
    request.n('held') > 0 ||
    request.n('openIssues') > 0 ||
    request.s('proposalId').isNotEmpty;

/// 홈과 목록에서 같은 재확인 조건을 사용하며 일반 진행 목록과 분리한다.
bool uncleMatchesOrderFilter(RequestRecord request, UncleOrderFilter filter) {
  if (filter == UncleOrderFilter.all) return true;
  if (filter == UncleOrderFilter.delivered) return request.receiptComplete;
  if (filter == UncleOrderFilter.completed) {
    return request.receiptComplete && request.b('paymentConfirmed');
  }
  if (request.receiptComplete ||
      ['cancelled', 'rejected'].contains(request.s('status'))) {
    return false;
  }
  return switch (filter) {
    UncleOrderFilter.incoming => request.s('status') == 'pending',
    UncleOrderFilter.awaitingReply => request.needsReply,
    UncleOrderFilter.inProgress =>
      ['accepted', 'completed'].contains(request.s('status')) &&
          !uncleNeedsRecheck(request),
    UncleOrderFilter.awaitingDelivery => request.available > 0,
    UncleOrderFilter.awaitingReceipt => request.delivered > request.received,
    UncleOrderFilter.backorder => request.backorder > 0,
    UncleOrderFilter.recheck ||
    UncleOrderFilter.issues => uncleNeedsRecheck(request),
    _ => false,
  };
}

List<RequestRecord> filterUncleOrders(
  Iterable<RequestRecord> requests,
  UncleOrderFilter filter,
) => requests
    .where((request) => uncleMatchesOrderFilter(request, filter))
    .toList();

int uncleOrderPriority(RequestRecord request) {
  if (request.awaitingCompletionConfirmation) return -1;
  if (request.receiptComplete ||
      ['cancelled', 'rejected'].contains(request.s('status'))) {
    return 7;
  }
  if (request.n('openIssues') > 0 || request.s('proposalId').isNotEmpty) {
    return 0;
  }
  if (request.s('status') == 'pending') return 1;
  if (request.overdue) return 2;
  if (request.available > 0) return 3;
  if (request.needsReply) return 5;
  if (request.delivered > request.received && request.remaining == 0) return 6;
  return 4;
}

int compareUncleOrders(RequestRecord a, RequestRecord b) {
  final priority = uncleOrderPriority(a).compareTo(uncleOrderPriority(b));
  return priority != 0
      ? priority
      : b.s('createdAt').compareTo(a.s('createdAt'));
}

class UncleOrdersSection extends StatefulWidget {
  const UncleOrdersSection({
    this.initialFilter = UncleOrderFilter.all,
    this.afterSearch,
    super.key,
  });

  final UncleOrderFilter initialFilter;
  final Widget? afterSearch;

  @override
  State<UncleOrdersSection> createState() => UncleOrdersSectionState();
}

class UncleOrdersSectionState extends State<UncleOrdersSection> {
  late UncleOrderFilter filter = widget.initialFilter;
  String query = '';
  bool byWholesaler = false;
  final _headingKey = GlobalKey();

  void showFilter(UncleOrderFilter value) {
    setState(() {
      filter = value;
      query = '';
    });
    scrollToSection(_headingKey);
  }

  @override
  void didUpdateWidget(covariant UncleOrdersSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialFilter != widget.initialFilter) {
      filter = widget.initialFilter;
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (app.session.current?.role != AppRole.uncle) {
      return const EmptyState('사입삼촌 전용 화면이에요', '사입삼촌 계정에서 업무를 확인해 주세요.');
    }
    final all = app.workspace
        .records('requests')
        .map((record) => RequestRecord(record.id, record.data));
    final search = query.trim().toLowerCase();
    final matching = all.where((request) {
      final peer = app.workspace.profile(request.s('retailerId'));
      return [
        peer?.name ?? '',
        peer?.displayName ?? '',
        for (final entry in orderHistoryWholesalers(request)) ...[
          textOf(entry, 'wholesaler'),
          textOf(entry, 'location'),
        ],
      ].join(' ').toLowerCase().contains(search);
    }).toList()..sort(compareUncleOrders);
    final rows = filterUncleOrders(matching, filter);
    final filters = [
      UncleOrderFilter.all,
      UncleOrderFilter.incoming,
      UncleOrderFilter.inProgress,
      UncleOrderFilter.recheck,
      UncleOrderFilter.delivered,
      UncleOrderFilter.completed,
    ];
    final selectedFilter = filter == UncleOrderFilter.issues
        ? UncleOrderFilter.recheck
        : filter;
    if (!filters.contains(selectedFilter)) filters.add(selectedFilter);
    final available = filterUncleOrders(all, UncleOrderFilter.awaitingDelivery);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSearchField(
          key: _headingKey,
          placeholder: '도매처·거래처 검색',
          value: query,
          onChanged: (value) => setState(() => query = value),
        ),
        ?widget.afterSearch,
        OrderHistoryFilters(
          compact: true,
          selectedIndex: filters.indexOf(selectedFilter),
          items: [
            for (final candidate in filters)
              (
                label: candidate.label,
                count: filterUncleOrders(matching, candidate).length,
              ),
          ],
          onChanged: (index) => setState(() => filter = filters[index]),
        ),
        OrderHistoryGroupingPicker(
          peerLabel: '거래처별',
          byWholesaler: byWholesaler,
          onChanged: (value) => setState(() => byWholesaler = value),
        ),
        if (available.isNotEmpty)
          FigmaSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            children: [
              Item(
                '전달 가능',
                trailing: TdsText(
                  '${available.length}',
                  typography: TdsTypography.t7,
                  textAlign: TextAlign.right,
                ),
                verticalPadding: TdsListRowVerticalPadding.small,
                leading: const FigmaIcon('bag'),
                onTap: () => openPage(
                  context,
                  const PageFrame(title: '상품 전달', children: [DeliveryList()]),
                ),
              ),
            ],
          ),
        if (rows.isEmpty)
          EmptyState.titleOnly(
            search.isEmpty ? filter.emptyTitle : '검색 결과가 없어요',
          )
        else
          OrderHistoryList(
            requests: rows,
            role: AppRole.uncle,
            byWholesaler: byWholesaler,
            badgesFor: _badgesFor,
            onOpen: (request) => openPage(
              context,
              request.receiptComplete &&
                      (isWholesalerOnlyRequest(request.data) ||
                          request.list('paymentInvoiceIds').isNotEmpty)
                  ? OrderInvoicePage(requestId: request.id)
                  : RequestDetailPage(request.id),
            ),
          ),
      ],
    );
  }

  List<OrderHistoryBadge> _badgesFor(RequestRecord request) {
    if (request.s('status') == 'cancelled') {
      return [(color: TdsBadgeColor.elephant, label: '취소 종료')];
    }
    if (request.s('status') == 'rejected') {
      return [(color: TdsBadgeColor.red, label: '거절')];
    }
    if (uncleMatchesOrderFilter(request, UncleOrderFilter.completed)) {
      return [(color: TdsBadgeColor.blue, label: '입금 완료')];
    }
    if (request.receiptComplete) {
      return [
        (color: TdsBadgeColor.teal, label: '배송 완료'),
        if (request.paymentComplete)
          (color: TdsBadgeColor.elephant, label: request.paymentLabel),
      ];
    }
    return [
      if (request.s('status') == 'pending')
        (color: TdsBadgeColor.yellow, label: '사입 요청')
      else if (uncleNeedsRecheck(request))
        (color: TdsBadgeColor.red, label: '재확인')
      else
        (color: TdsBadgeColor.green, label: '사입 중'),
      if (request.available > 0) (color: TdsBadgeColor.green, label: '전달 대기'),
      if (request.backorder > 0) (color: TdsBadgeColor.blue, label: '미송'),
      if (request.s('proposalId').isNotEmpty)
        (color: TdsBadgeColor.elephant, label: '협의 중'),
    ];
  }
}
