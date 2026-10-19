import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../../core/theme/app_theme.dart';
import '../app_services.dart';
import '../domain/models.dart';
import 'common.dart';

typedef OrderHistoryBadge = ({TdsBadgeColor color, String label});

/// 전체 취소한 요청도 마지막 도매처를 기준으로 찾을 수 있다.
List<Data> orderHistoryWholesalers(RequestRecord request) {
  final entries = requestWholesalers(request.data);
  return entries.isEmpty && request.data['cancelledWholesalers'] is List
      ? requestWholesalers({
          'wholesalers': request.data['cancelledWholesalers'],
        })
      : entries;
}

String orderHistoryWholesalerLabel(Data entry) => [
  textOf(entry, 'wholesaler'),
  textOf(entry, 'location'),
].where((value) => value.isNotEmpty).join(' · ');

class OrderHistoryGroup {
  OrderHistoryGroup({this.wholesaler, this.peerId});

  final Data? wholesaler;
  final String? peerId;
  final List<RequestRecord> requests = [];
}

/// 입력 순서(완료 확인 대기·업무 우선순위)를 유지한다. 도매처명과 위치가
/// 모두 같을 때만 묶고, 같은 요청 안의 중복 도매처는 한 번만 포함한다.
List<OrderHistoryGroup> groupOrderHistory(
  Iterable<RequestRecord> requests, {
  required String peerField,
  required bool byWholesaler,
}) {
  final groups = <(String, String), OrderHistoryGroup>{};
  String normalize(String value) =>
      value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  for (final request in requests) {
    if (!byWholesaler) {
      final id = request.s(peerField);
      groups
          .putIfAbsent((id, ''), () => OrderHistoryGroup(peerId: id))
          .requests
          .add(request);
      continue;
    }
    final entries = orderHistoryWholesalers(request);
    final seen = <(String, String)>{};
    for (final entry in entries.isEmpty ? [<String, Object?>{}] : entries) {
      final key = (
        normalize(textOf(entry, 'wholesaler')),
        normalize(textOf(entry, 'location')),
      );
      if (!seen.add(key)) continue;
      groups
          .putIfAbsent(key, () => OrderHistoryGroup(wholesaler: entry))
          .requests
          .add(request);
    }
  }
  return groups.values.toList(growable: false);
}

class OrderHistoryGroupingPicker extends StatelessWidget {
  const OrderHistoryGroupingPicker({
    required this.peerLabel,
    required this.byWholesaler,
    required this.onChanged,
    super.key,
  });

  final String peerLabel;
  final bool byWholesaler;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Inset(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: TdsSegmentedControl(
      semanticLabel: '사입 내역 묶음 기준',
      size: TdsSegmentedControlSize.large,
      value: byWholesaler ? 'wholesaler' : 'peer',
      items: [
        const TdsSegmentedControlItem(value: 'wholesaler', text: '도매처별'),
        TdsSegmentedControlItem(value: 'peer', text: peerLabel),
      ],
      onChanged: (value) => onChanged(value == 'wholesaler'),
    ),
  );
}

/// 제목과 개수에 서로 다른 TDS 글자 크기를 적용하는 공통 내역 필터.
class OrderHistoryFilters extends StatefulWidget {
  const OrderHistoryFilters({
    required this.items,
    required this.selectedIndex,
    required this.onChanged,
    this.semanticLabel = '사입 내역 필터',
    this.compact = false,
    super.key,
  });

  final List<({String label, int count})> items;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final String semanticLabel;
  final bool compact;

  @override
  State<OrderHistoryFilters> createState() => _OrderHistoryFiltersState();
}

class _OrderHistoryFiltersState extends State<OrderHistoryFilters> {
  late List<GlobalKey> _itemKeys;

  @override
  void initState() {
    super.initState();
    _itemKeys = List.generate(widget.items.length, (_) => GlobalKey());
    _revealSelected();
  }

  @override
  void didUpdateWidget(OrderHistoryFilters oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items.length != widget.items.length) {
      _itemKeys = List.generate(widget.items.length, (_) => GlobalKey());
    }
    if (oldWidget.selectedIndex != widget.selectedIndex ||
        oldWidget.items.length != widget.items.length) {
      _revealSelected();
    }
  }

  void _revealSelected() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          widget.selectedIndex < 0 ||
          widget.selectedIndex >= _itemKeys.length) {
        return;
      }
      final selectedContext = _itemKeys[widget.selectedIndex].currentContext;
      final target = selectedContext?.findRenderObject();
      if (selectedContext == null || target == null) return;
      // 홈 현황에서 선택한 필터도 보이게 하되 바깥 세로 위치는 유지한다.
      Scrollable.of(
        selectedContext,
        axis: Axis.horizontal,
      ).position.ensureVisible(target, alignment: .5);
    });
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.semanticLabel,
    explicitChildNodes: true,
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: widget.compact ? 0 : 8),
      child: TdsChip(
        margin: TdsChipMargin.small,
        children: [
          for (var index = 0; index < widget.items.length; index++)
            TdsChipItem(
              key: _itemKeys[index],
              text: widget.items[index].label,
              selected: index == widget.selectedIndex,
              onPressed: () => widget.onChanged(index),
              right: Padding(
                padding: const EdgeInsets.only(left: 4, right: 13),
                child: Builder(
                  builder: (context) => TdsText(
                    '${widget.items[index].count}',
                    typography: TdsTypography.t7,
                    color: controlForeground(context),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

/// 양쪽 역할의 내역은 같은 표면·행·진행 요약을 사용한다.
class OrderHistoryList extends StatelessWidget {
  const OrderHistoryList({
    required this.requests,
    required this.role,
    required this.byWholesaler,
    required this.badgesFor,
    required this.onOpen,
    super.key,
  });

  final List<RequestRecord> requests;
  final AppRole role;
  final bool byWholesaler;
  final List<OrderHistoryBadge> Function(RequestRecord) badgesFor;
  final ValueChanged<RequestRecord> onOpen;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final peerField = role == AppRole.retailer ? 'uncleId' : 'retailerId';
    final peerFallback = role == AppRole.retailer ? '사입삼촌' : '소매 거래처';
    final waiting = requests
        .where((request) => request.awaitingCompletionConfirmation)
        .toList(growable: false);
    final remaining = requests
        .where((request) => !request.awaitingCompletionConfirmation)
        .toList(growable: false);

    List<Widget> groups(
      List<RequestRecord> source, {
      bool showPeerHeader = true,
    }) => [
      for (final group in groupOrderHistory(
        source,
        peerField: peerField,
        byWholesaler: byWholesaler,
      ))
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (byWholesaler || showPeerHeader)
              Section(
                byWholesaler
                    ? (orderHistoryWholesalerLabel(group.wholesaler!).isEmpty
                          ? '도매처 미지정'
                          : orderHistoryWholesalerLabel(group.wholesaler!))
                    : app.workspace.profile(group.peerId!)?.name ??
                          peerFallback,
                count: '${group.requests.length}',
                typography: TdsTypography.t6,
                countTypography: TdsTypography.t7,
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
              ),
            for (final request in group.requests)
              _OrderHistoryCard(
                key: ValueKey('${role.name}-order-${request.id}'),
                request: request,
                role: role,
                title: byWholesaler
                    ? app.workspace.profile(request.s(peerField))?.name ??
                          peerFallback
                    : orderHistoryWholesalers(request)
                          .map(orderHistoryWholesalerLabel)
                          .where((label) => label.isNotEmpty)
                          .toSet()
                          .join('\n'),
                peerName: !byWholesaler && !showPeerHeader
                    ? app.workspace.profile(request.s(peerField))?.name ??
                          peerFallback
                    : null,
                badges: badgesFor(request),
                onTap: () => onOpen(request),
              ),
          ],
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (waiting.isNotEmpty) ...[
          Section(
            '완료 확인 대기',
            count: '${waiting.length}',
            countTypography: TdsTypography.t7,
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
          ),
          ...groups(waiting, showPeerHeader: false),
        ],
        ...groups(remaining),
      ],
    );
  }
}

class _OrderHistoryCard extends StatelessWidget {
  const _OrderHistoryCard({
    required this.request,
    required this.role,
    required this.title,
    required this.badges,
    required this.onTap,
    this.peerName,
    super.key,
  });

  final RequestRecord request;
  final AppRole role;
  final String title;
  final String? peerName;
  final List<OrderHistoryBadge> badges;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final completionHint = request.completionHintFor(role);
    final theme = TdsTheme.of(context);
    return FigmaSurface(
      padding: EdgeInsets.zero,
      children: [
        TdsListRow(
          left: const FigmaIcon('store'),
          leftAlignment: TdsListRowAlignment.top,
          verticalPadding: TdsListRowVerticalPadding.large,
          contents: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (badges.isNotEmpty) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final badge in badges)
                      TdsBadge(
                        size: TdsBadgeSize.xsmall,
                        color: badge.color,
                        variant: TdsBadgeVariant.weak,
                        child: Text(badge.label),
                      ),
                  ],
                ),
                const TdsSpacing(8),
              ],
              TdsText(
                title.isEmpty ? '도매처 미지정' : title,
                typography: TdsTypography.t6,
                fontWeight: TdsFontWeight.bold,
              ),
              const TdsSpacing(4),
              TdsText(
                [
                  ?peerName,
                  '요청 ${displayTime(request.s('createdAt'))}',
                ].join(' · '),
                typography: TdsTypography.t7,
                color: theme.color('grey600'),
              ),
              if (completionHint.isNotEmpty) ...[
                const TdsSpacing(8),
                TdsText(
                  completionHint,
                  typography: TdsTypography.t7,
                  fontWeight: TdsFontWeight.semibold,
                  color: theme.color('blue600'),
                ),
              ],
              if (!isWholesalerOnlyRequest(request.data)) ...[
                const TdsSpacing(8),
                TdsText(
                  '확보 ${request.acquired} · ${request.b('resultShared') ? '미송 ${request.backorder}' : '미확인 ${request.remaining}'} · 전달 ${request.delivered} · 수령 ${request.received}',
                  typography: TdsTypography.t7,
                  color: theme.color('grey600'),
                ),
              ],
              if (!request.ended && request.s('recheck').isNotEmpty) ...[
                const TdsSpacing(4),
                TdsText(
                  '${request.s('recheck')} 재확인',
                  typography: TdsTypography.t7,
                  color: theme.color('grey600'),
                ),
              ],
            ],
          ),
          onPressed: onTap,
          withArrow: true,
        ),
      ],
    );
  }
}
