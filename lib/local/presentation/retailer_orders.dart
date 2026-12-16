import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../app_services.dart';
import '../domain/models.dart';
import 'common.dart';
import 'requests.dart';
import 'order_history.dart';

enum RetailerOrderFilter {
  all,
  pendingConfirmation,
  inProgress,
  recheck,
  received,
  completed,
}

extension RetailerOrderFilterLabel on RetailerOrderFilter {
  String get label => switch (this) {
    RetailerOrderFilter.all => '전체 내역',
    RetailerOrderFilter.pendingConfirmation => '사입 대기',
    RetailerOrderFilter.inProgress => '사입 중',
    RetailerOrderFilter.recheck => '재확인',
    RetailerOrderFilter.received => '수령 완료',
    RetailerOrderFilter.completed => '입금 완료',
  };

  String get emptyTitle => switch (this) {
    RetailerOrderFilter.all => '아직 사입 요청이 없어요',
    RetailerOrderFilter.pendingConfirmation => '사입 대기 요청이 없어요',
    RetailerOrderFilter.inProgress => '사입 중인 요청이 없어요',
    RetailerOrderFilter.recheck => '재확인할 요청이 없어요',
    RetailerOrderFilter.received => '수령 후 입금할 요청이 없어요',
    RetailerOrderFilter.completed => '입금 완료한 요청이 아직 없어요',
  };
}

RetailerOrderFilter retailerOrderFilterFromLabel(String label) =>
    RetailerOrderFilter.values.firstWhere((filter) => filter.label == label);

enum RetailerHomeStatus {
  pendingConfirmation,
  inProgress,
  received,
  completed,
  recheck,
}

extension RetailerHomeStatusInfo on RetailerHomeStatus {
  String get label => switch (this) {
    RetailerHomeStatus.pendingConfirmation => '사입 대기',
    RetailerHomeStatus.inProgress => '사입 중',
    RetailerHomeStatus.received => '수령 완료',
    RetailerHomeStatus.completed => '입금 완료',
    RetailerHomeStatus.recheck => '재확인',
  };

  TdsBadgeColor get badgeColor => switch (this) {
    RetailerHomeStatus.pendingConfirmation => TdsBadgeColor.yellow,
    RetailerHomeStatus.inProgress => TdsBadgeColor.green,
    RetailerHomeStatus.received => TdsBadgeColor.elephant,
    RetailerHomeStatus.completed => TdsBadgeColor.blue,
    RetailerHomeStatus.recheck => TdsBadgeColor.red,
  };

  RetailerOrderFilter get filter => switch (this) {
    RetailerHomeStatus.pendingConfirmation =>
      RetailerOrderFilter.pendingConfirmation,
    RetailerHomeStatus.inProgress => RetailerOrderFilter.inProgress,
    RetailerHomeStatus.received => RetailerOrderFilter.received,
    RetailerHomeStatus.completed => RetailerOrderFilter.completed,
    RetailerHomeStatus.recheck => RetailerOrderFilter.recheck,
  };
}

bool retailerHasPendingConfirmation(RequestRecord request) =>
    !retailerIsClosedWithoutCompletion(request) &&
    request.s('status') == 'pending';

bool retailerIsAwaitingDelivery(RequestRecord request) =>
    !retailerIsClosedWithoutCompletion(request) && request.available > 0;

bool retailerIsAwaitingReceipt(RequestRecord request) =>
    !retailerIsClosedWithoutCompletion(request) &&
    request.delivered > request.received;

bool retailerNeedsReply(RequestRecord request) =>
    !retailerIsClosedWithoutCompletion(request) &&
    (request.needsReply || request.n('openIssues') > 0);

bool retailerHasBackorder(RequestRecord request) =>
    !retailerIsClosedWithoutCompletion(request) && request.backorder > 0;

bool retailerNeedsRecheck(RequestRecord request) =>
    !retailerIsClosedWithoutCompletion(request) &&
    (request.overdue ||
        request.needsReply ||
        request.n('held') > 0 ||
        request.n('openIssues') > 0 ||
        request.s('proposalId').isNotEmpty);

bool retailerIsClosedWithoutCompletion(RequestRecord request) {
  final status = request.s('status');
  return status == 'cancelled' || status == 'rejected';
}

bool retailerIsCompleted(RequestRecord request, {DateTime? now}) =>
    request.paymentComplete;

bool retailerIsReceived(RequestRecord request, {DateTime? now}) =>
    request.receiptComplete && !request.paymentComplete;

bool retailerIsInProgress(RequestRecord request, {DateTime? now}) {
  if (retailerIsClosedWithoutCompletion(request) ||
      retailerHasPendingConfirmation(request) ||
      retailerNeedsRecheck(request) ||
      retailerIsReceived(request, now: now) ||
      retailerIsCompleted(request, now: now)) {
    return false;
  }
  return true;
}

bool retailerMatchesOrderFilter(
  RequestRecord request,
  RetailerOrderFilter filter, {
  DateTime? now,
}) => switch (filter) {
  RetailerOrderFilter.all => true,
  RetailerOrderFilter.pendingConfirmation => retailerHasPendingConfirmation(
    request,
  ),
  RetailerOrderFilter.inProgress => retailerIsInProgress(request, now: now),
  RetailerOrderFilter.recheck => retailerNeedsRecheck(request),
  RetailerOrderFilter.received => retailerIsReceived(request, now: now),
  RetailerOrderFilter.completed => retailerIsCompleted(request, now: now),
};

List<RequestRecord> filterRetailerOrders(
  Iterable<RequestRecord> requests,
  RetailerOrderFilter filter, {
  DateTime? now,
}) => requests
    .where((request) => retailerMatchesOrderFilter(request, filter, now: now))
    .toList(growable: false);

int retailerHomeCount(
  Iterable<RequestRecord> requests,
  RetailerHomeStatus status, {
  DateTime? now,
}) => filterRetailerOrders(requests, status.filter, now: now).length;

int retailerOrderPriority(RequestRecord request, {DateTime? now}) {
  if (request.awaitingCompletionConfirmation) return -1;
  if (retailerHasPendingConfirmation(request)) return 0;
  if (retailerNeedsRecheck(request)) return 1;
  if (retailerIsReceived(request, now: now)) return 2;
  if (retailerHasBackorder(request)) return 3;
  if (retailerIsAwaitingDelivery(request)) return 4;
  if (retailerIsInProgress(request, now: now)) return 5;
  if (retailerIsCompleted(request, now: now)) return 6;
  if (retailerIsClosedWithoutCompletion(request)) return 7;
  return 8;
}

int compareRetailerOrders(RequestRecord a, RequestRecord b, {DateTime? now}) {
  final priority = retailerOrderPriority(
    a,
    now: now,
  ).compareTo(retailerOrderPriority(b, now: now));
  return priority != 0
      ? priority
      : b.s('updatedAt').compareTo(a.s('updatedAt'));
}

class RetailerOrdersSection extends StatefulWidget {
  const RetailerOrdersSection({
    this.initialFilter = RetailerOrderFilter.all,
    this.afterSearch,
    super.key,
  });

  final RetailerOrderFilter initialFilter;
  final Widget? afterSearch;

  @override
  State<RetailerOrdersSection> createState() => RetailerOrdersSectionState();
}

class RetailerOrdersSectionState extends State<RetailerOrdersSection> {
  static const _filters = [
    RetailerOrderFilter.all,
    RetailerOrderFilter.pendingConfirmation,
    RetailerOrderFilter.inProgress,
    RetailerOrderFilter.recheck,
    RetailerOrderFilter.received,
    RetailerOrderFilter.completed,
  ];

  late RetailerOrderFilter filter = widget.initialFilter;
  String query = '';
  bool byWholesaler = false;
  final _headingKey = GlobalKey();

  void showFilter(RetailerOrderFilter value) {
    setState(() {
      filter = value;
      query = '';
    });
    scrollToSection(_headingKey);
  }

  @override
  void didUpdateWidget(covariant RetailerOrdersSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialFilter != widget.initialFilter) {
      filter = widget.initialFilter;
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final current = app.session.current;
    if (current?.role != AppRole.retailer) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: const [
          EmptyState('소매업자 전용 화면이에요', '현재 계정에서는 사입 내역을 열 수 없어요.'),
        ],
      );
    }

    final now = DateTime.now();
    final all =
        app.workspace
            .records('requests')
            .map((record) => RequestRecord(record.id, record.data))
            .toList(growable: false)
          ..sort((a, b) => compareRetailerOrders(a, b, now: now));

    final search = query.trim().toLowerCase();
    final matching = all
        .where((request) => _searchText(app, request).contains(search))
        .toList(growable: false);
    final rows = filterRetailerOrders(matching, filter, now: now);
    final drafts = app.workspace.records('drafts').length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSearchField(
          key: _headingKey,
          placeholder: '도매처·사입삼촌 검색',
          value: query,
          onChanged: (value) => setState(() => query = value),
        ),
        ?widget.afterSearch,
        OrderHistoryFilters(
          compact: true,
          selectedIndex: _filters.indexOf(filter),
          items: [
            for (final candidate in _filters)
              (
                label: candidate.label,
                count: filterRetailerOrders(
                  matching,
                  candidate,
                  now: now,
                ).length,
              ),
          ],
          onChanged: (index) => setState(() => filter = _filters[index]),
        ),
        OrderHistoryGroupingPicker(
          peerLabel: '사입삼촌별',
          byWholesaler: byWholesaler,
          onChanged: (value) => setState(() => byWholesaler = value),
        ),
        if (drafts > 0)
          FigmaSurface(
            padding: const EdgeInsets.symmetric(vertical: 4),
            children: [
              Item(
                '임시저장',
                trailing: TdsText(
                  '$drafts',
                  typography: TdsTypography.t7,
                  textAlign: TextAlign.right,
                ),
                verticalPadding: TdsListRowVerticalPadding.small,
                leading: const FigmaIcon('clock'),
                onTap: () => openPage(
                  context,
                  const PageFrame(title: '요청 작성', children: [RequestHub()]),
                ),
              ),
            ],
          ),
        if (rows.isEmpty && search.isNotEmpty)
          const EmptyState.titleOnly('검색 결과가 없어요')
        else if (rows.isEmpty)
          EmptyState.titleOnly(filter.emptyTitle)
        else
          OrderHistoryList(
            requests: rows,
            role: AppRole.retailer,
            byWholesaler: byWholesaler,
            badgesFor: (request) => _badgesFor(request, now),
            onOpen: (request) =>
                openPage(context, RequestDetailPage(request.id)),
          ),
      ],
    );
  }

  String _searchText(AppServices app, RequestRecord request) {
    final peer = app.workspace.profile(request.s('uncleId'));
    return [
      for (final wholesaler in orderHistoryWholesalers(request)) ...[
        textOf(wholesaler, 'wholesaler'),
        textOf(wholesaler, 'location'),
      ],
      peer?.name ?? '',
      peer?.displayName ?? '',
      request.stageLabelFor(AppRole.retailer),
      request.statusLabel,
    ].join(' ').toLowerCase();
  }

  List<({TdsBadgeColor color, String label})> _badgesFor(
    RequestRecord request,
    DateTime now,
  ) {
    if (request.s('status') == 'cancelled') {
      return [(color: TdsBadgeColor.elephant, label: '취소 종료')];
    }
    if (request.s('status') == 'rejected') {
      return [(color: TdsBadgeColor.red, label: '거절')];
    }
    if (retailerIsCompleted(request, now: now)) {
      return [
        (color: TdsBadgeColor.blue, label: '입금 완료'),
        (color: TdsBadgeColor.elephant, label: request.paymentLabel),
      ];
    }
    final badges = <({TdsBadgeColor color, String label})>[];
    if (retailerHasPendingConfirmation(request)) {
      badges.add((color: TdsBadgeColor.yellow, label: '사입 대기'));
    }
    if (retailerIsReceived(request, now: now)) {
      badges.add((color: TdsBadgeColor.teal, label: '수령 완료'));
    } else {
      if (retailerNeedsRecheck(request)) {
        badges.add((color: TdsBadgeColor.red, label: '재확인'));
      }
      if (retailerIsAwaitingDelivery(request)) {
        badges.add((color: TdsBadgeColor.green, label: '전달 대기'));
      }
      if (retailerIsInProgress(request, now: now)) {
        badges.add((color: TdsBadgeColor.green, label: '사입 중'));
      }
    }
    if (retailerHasBackorder(request)) {
      badges.add((color: TdsBadgeColor.blue, label: '미송'));
    }
    if (request.s('proposalId').isNotEmpty) {
      badges.add((color: TdsBadgeColor.elephant, label: '협의 중'));
    }
    return badges.isEmpty
        ? [(color: TdsBadgeColor.yellow, label: request.statusLabel)]
        : badges;
  }
}
