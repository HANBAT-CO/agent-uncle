import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';

import 'package:flutter/material.dart';

import 'package:tds_mobile_flutter/tds_mobile_flutter.dart'
    show TdsTextButton, TdsTextButtonSize;
import '../../core/theme/app_theme.dart' show AppTheme;
import '../../local/presentation/common.dart'
    show FigmaSurface, StatusBadge, openPage;
import 'summary_review.dart';
import 'summary_statement.dart';
import '../auth/data/summary_account.dart';
import 'account_settings.dart';
import 'import_dialog.dart';
import 'order_candidate.dart';
import 'summary_service.dart';
import 'personal_term_store.dart';
import 'personal_terms.dart';
import 'summary_terms.dart';
import 'summary_style.dart';

class OrderSummaryApp extends StatelessWidget {
  const OrderSummaryApp({
    required this.transport,
    this.picker = pickOrderFiles,
    this.signOut,
    this.account,
    this.history,
    this.terms,
    this.onClose,
    this.initialSource,
    this.autoOpen = true,
    this.retailerLabel,
    this.onReview,
    super.key,
  });
  final SummaryHistory? history;
  final PersonalTermStore? terms;
  final VoidCallback? onClose;
  final OrderInputSource? initialSource;
  final bool autoOpen;
  final String? retailerLabel;
  final Future<void> Function(List<OrderSummary>)? onReview;
  final SummaryAccount? account;
  final Future<void> Function()? signOut;
  final SummaryTransport transport;
  final FilePicker picker;
  Route<void> homeRoute() => MaterialPageRoute<void>(
    settings: const RouteSettings(name: '/'),
    builder: (_) => _SummaryHome(
      transport: transport,
      picker: picker,
      signOut: signOut,
      account: account,
      history: history,
      terms: terms,
      onClose: onClose,
      initialSource: initialSource,
      autoOpen: autoOpen,
      retailerLabel: retailerLabel,
      onReview: onReview,
    ),
  );
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '사입삼춘',
    debugShowCheckedModeBanner: false,
    // 중첩 Navigator의 검토·입력 화면도 앱 글꼴과 색상을 상속한다.
    builder: (context, navigator) => AppTheme(child: navigator!),
    theme: ThemeData(
      fontFamily: 'Paperlogy',
      scaffoldBackgroundColor: paper,
      colorScheme: ColorScheme.fromSeed(seedColor: green),
    ),
    onGenerateInitialRoutes: (_) => [homeRoute()],
    onGenerateRoute: (route) => route.name == '/' ? homeRoute() : null,
    onUnknownRoute: (route) => MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        appBar: AppBar(),
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.popUntil(context, (r) => r.isFirst),
            child: const Text('주문서 요약으로 돌아가기'),
          ),
        ),
      ),
    ),
  );
}

class _SummaryHome extends StatefulWidget {
  const _SummaryHome({
    required this.transport,
    required this.picker,
    this.signOut,
    this.account,
    this.history,
    this.terms,
    this.onClose,
    this.initialSource,
    required this.autoOpen,
    this.retailerLabel,
    this.onReview,
  });
  final SummaryHistory? history;
  final PersonalTermStore? terms;
  final VoidCallback? onClose;
  final OrderInputSource? initialSource;
  final bool autoOpen;
  final String? retailerLabel;
  final Future<void> Function(List<OrderSummary>)? onReview;
  final SummaryAccount? account;
  final Future<void> Function()? signOut;
  final SummaryTransport transport;
  final FilePicker picker;
  @override
  State<_SummaryHome> createState() => _SummaryHomeState();
}

typedef _AddressGroup = ({
  String market,
  String vendor,
  String address,
  String? isolated,
});

String _vendorCaption(List<Json> rows) {
  final vendors = rows.map((row) => row['vendor'] ?? '도매처 미확인').toSet();
  return vendors.length == 1
      ? vendors.first
      : '${vendors.first} 외 ${vendors.length - 1}곳';
}

class _SummaryHomeState extends State<_SummaryHome> {
  late final service = widget.transport;
  late final history = widget.history ?? SummaryHistory();
  DateTime day = DateUtils.dateOnly(DateTime.now());
  final closedMarkets = <String>{};
  final expandedVendors = <_AddressGroup>{};
  bool showing = false;
  final _list = ScrollController();
  String? notice;

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  Future<void> _review(List<OrderSummary> daily) async {
    await widget.onReview?.call(daily);
    if (mounted) setState(() => notice = null);
  }

  Future<void> _queue(List<OrderCandidate> items, {required bool bulk}) async {
    await openPage<void>(
      context,
      SummaryReviewPage(
        items: items,
        bulk: bulk,
        retailerLabel: widget.retailerLabel,
      ),
    );
    if (mounted) setState(() => notice = null);
  }

  Future<void> _edit(OrderCandidate item) async {
    final changed = await editSummaryNames(
      context,
      item,
      retailerLabel: widget.retailerLabel,
    );
    if (mounted && changed) {
      setState(() {
        closedMarkets.remove(item.row['market']);
        notice = item.confirmed ? '주문을 확인했어요.' : '이 주문의 정보를 수정했어요.';
      });
    }
  }

  Future<void> _copy(List<OrderCandidate> items) async {
    final lines = items
        .map((item) => item.confirmedLine(widget.retailerLabel))
        .whereType<String>()
        .toList();
    if (lines.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: lines.join('\n')));
      if (mounted) setState(() => notice = '확인한 ${lines.length}건을 복사했어요.');
    } catch (_) {
      if (mounted) setState(() => notice = '복사하지 못했어요. 다시 시도해 주세요.');
    }
  }

  Object? _editingAmount;
  ValueChanged<int>? _addAmount;

  void _amountFocus(Object row, ValueChanged<int>? add) {
    // Focus can change during layout (e.g. switching dates).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || (add == null && !identical(_editingAmount, row))) return;
      setState(() {
        _editingAmount = add == null ? null : row;
        _addAmount = add;
      });
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.autoOpen) open(widget.initialSource);
    });
  }

  Future<void> open([OrderInputSource? source]) async {
    if (showing) return;
    showing = true;
    final submittedDay = day;
    final id = ++history.batch;
    final summary = await showDialog<OrderSummary>(
      context: context,
      useRootNavigator: false,
      barrierDismissible: false,
      barrierColor: Colors.transparent,
      builder: (_) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 2, sigmaY: 2),
        child: ColoredBox(
          color: const Color(0x73000000),
          child: ImportDialog(
            service: service,
            pick: widget.picker,
            batch: id,
            initialSource: source,
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (summary != null && !history.containsJob(summary)) {
      var terms = const PersonalTerms();
      try {
        terms = await widget.terms?.load() ?? terms;
      } catch (_) {
        // 사전이 잠기면 개인 규칙을 적용하지 않는다. 다른 계정의 규칙을 재사용하지 않는다.
      }
      if (!mounted) return;
      applySummaryTerms(summary, terms);
      setState(() {
        notice = null;
        history.record(submittedDay, summary, DateTime.now());
      });
      if (_list.hasClients) _list.jumpTo(0);
      if (summary.rows.isNotEmpty && widget.onReview != null) {
        await _review([summary]);
      }
    }
    showing = false;
  }

  void changeDay(DateTime next) => setState(() {
    day = DateUtils.dateOnly(next);
    notice = null;
    if (_list.hasClients) _list.jumpTo(0);
    closedMarkets.clear();
    expandedVendors.clear();
  });
  @override
  Widget build(BuildContext context) {
    final daily = history.results[day] ?? [];
    final items = history.candidates(daily);
    final byRow = {for (final item in items) item.row: item};
    final flagged = <OrderCandidate>[];
    final ordinary = <OrderCandidate>[];
    final confirmed = <OrderCandidate>[];
    for (final item in items) {
      if (item.confirmed) {
        confirmed.add(item);
      } else if (item.batchEligible) {
        ordinary.add(item);
      } else {
        flagged.add(item);
      }
    }
    final flaggedRows = {for (final item in flagged) item.row};
    final groups = <String, Map<_AddressGroup, List<Json>>>{};
    for (final summary in daily) {
      for (final row in summary.rows) {
        final market = row['market'] as String? ?? '시장 미확인';
        final group = (
          market: market,
          vendor: row['address'] == null || row['market'] == null
              ? (row['vendor'] as String? ?? '도매처 미확인').trim()
              : '',
          address: (row['address'] as String? ?? '').trim(),
          // 미확인 상가끼리는 같은 호수여도 하나의 방문지로 합치지 않는다.
          isolated:
              row['market'] == null ||
                  (row['vendor'] == null && row['address'] == null)
              ? byRow[row]!.id
              : null,
        );
        ((groups[market] ??= {})[group] ??= []).add(row);
      }
    }
    final emptySources = [
      for (final summary in daily)
        for (final source in summary.sources)
          if (!summary.rows.any((row) => row['source_id'] == source['id']))
            summary.sourceLabel(source['id']),
    ];
    final uncertainAddresses = daily
        .expand((s) => s.sources)
        .where(
          (source) =>
              (source['notes'] as List).contains('사진의 일부 주소는 원본 대조가 필요함'),
        )
        .length;
    final now = DateTime.now();
    final time = history.updatedAt[day];
    String two(int value) => value.toString().padLeft(2, '0');
    return Scaffold(
      body: SafeArea(
        minimum: const EdgeInsets.only(top: 50, bottom: 34),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Color(0xFFC2BABA))),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (widget.onClose != null)
                    IconButton(
                      onPressed: widget.onClose,
                      tooltip: '돌아가기',
                      icon: artwork('figma_back', 24),
                    )
                  else
                    const SizedBox(width: 48, height: 48),
                  if (widget.signOut == null)
                    Expanded(
                      child: Text(
                        'AI 주문서 요약',
                        textAlign: TextAlign.center,
                        style: type(17, bold: true),
                      ),
                    )
                  else
                    PopupMenuButton<String>(
                      tooltip: '계정',
                      onSelected: (choice) async {
                        if (choice == 'settings' && widget.account != null) {
                          await Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) => AccountSettingsPage(
                                account: widget.account!,
                                signOut: widget.signOut!,
                              ),
                            ),
                          );
                        } else {
                          await signOutAccount(context, widget.signOut!);
                        }
                      },
                      itemBuilder: (_) => [
                        if (widget.account != null)
                          const PopupMenuItem(
                            value: 'settings',
                            child: Text('내 설정'),
                          ),
                        const PopupMenuItem(
                          value: 'logout',
                          child: Text('로그아웃'),
                        ),
                      ],
                      child: Text('AI 주문서 요약', style: type(16, bold: true)),
                    ),
                  const SizedBox(width: 48, height: 48),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: _list,
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
                children: [
                  if (daily.isEmpty) Text('분석 기록', style: type(20, bold: true)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _dateArrow(
                        '이전 날짜',
                        'day_previous',
                        () => changeDay(
                          DateTime(day.year, day.month, day.day - 1),
                        ),
                      ),
                      Flexible(
                        child: TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: Size.zero,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () async {
                            final chosen = await showDatePicker(
                              context: context,
                              useRootNavigator: false,
                              initialDate: day,
                              firstDate: DateTime(1900),
                              lastDate: DateTime(now.year + 100),
                            );
                            if (chosen != null && mounted) changeDay(chosen);
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  '${day.year}년 ${day.month}월 ${day.day}일',
                                  style: type(18, bold: true, height: 1.2),
                                ),
                              ),
                              const SizedBox(width: 6),
                              artwork('summary_calendar'),
                            ],
                          ),
                        ),
                      ),
                      _dateArrow(
                        '다음 날짜',
                        'day_next',
                        () => changeDay(
                          DateTime(day.year, day.month, day.day + 1),
                        ),
                      ),
                    ],
                  ),
                  if (time != null)
                    Text(
                      '전체 ${items.length}건 · 확인 ${confirmed.length}건 · ${two(time.hour)}:${two(time.minute)} 분석',
                      textAlign: TextAlign.center,
                      style: type(14, color: muted),
                    ),
                  if (items.isNotEmpty)
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 14,
                      children: [
                        if (flagged.isNotEmpty)
                          TdsTextButton(
                            size: TdsTextButtonSize.small,
                            colorToken: 'red600',
                            onPressed: () => _queue(flagged, bulk: false),
                            child: Text('확인 필요 ${flagged.length}건'),
                          ),
                        if (ordinary.isNotEmpty)
                          TdsTextButton(
                            size: TdsTextButtonSize.small,
                            onPressed: () => _queue(ordinary, bulk: true),
                            child: Text('일괄 확인 ${ordinary.length}건'),
                          ),
                        if (confirmed.isNotEmpty)
                          TdsTextButton(
                            size: TdsTextButtonSize.small,
                            onPressed: () => _copy(confirmed),
                            child: Text('확인한 ${confirmed.length}건 복사'),
                          ),
                      ],
                    ),
                  if (notice != null)
                    Semantics(
                      liveRegion: true,
                      child: Text(notice!, style: type(14, color: muted)),
                    ),
                  const SizedBox(height: 6),
                  if (daily.isEmpty)
                    FigmaSurface(
                      margin: 0,
                      radius: 16,
                      padding: const EdgeInsets.all(20),
                      children: [
                        Text(
                          '이 날짜에 분석한 주문서가 없어요.',
                          style: type(16, bold: true),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '사진, 텍스트 또는 엑셀을 추가하면 도매처별로 정리해 드려요.',
                          style: type(14, color: muted),
                        ),
                      ],
                    ),
                  for (final entry in groups.entries) ...[
                    InkWell(
                      onTap: () => setState(() {
                        if (!closedMarkets.remove(entry.key)) {
                          closedMarkets.add(entry.key);
                        }
                      }),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 0,
                        ),
                        child: Row(
                          children: [
                            Flexible(child: Text(entry.key, style: type(16))),
                            const SizedBox(width: 4),
                            artwork(
                              closedMarkets.contains(entry.key)
                                  ? 'group_closed'
                                  : 'group_open',
                              20,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (!closedMarkets.contains(entry.key))
                      for (final v in entry.value.entries) ...[
                        const SizedBox(height: 6),
                        Material(
                          color: expandedVendors.contains(v.key)
                              ? const Color(0xFFE2E1D8)
                              : v.value.every(history.hasSettlementAmount)
                              ? paper
                              : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              InkWell(
                                onTap: () => setState(() {
                                  if (!expandedVendors.remove(v.key)) {
                                    expandedVendors.add(v.key);
                                  }
                                }),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color:
                                        v.value.every(
                                              history.hasSettlementAmount,
                                            ) &&
                                            !expandedVendors.contains(v.key)
                                        ? paper
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '${v.key.address.isEmpty ? v.key.vendor : v.key.address} (${v.value.length})',
                                              style: type(
                                                16,
                                                bold: true,
                                                color:
                                                    v.value.every(
                                                          history
                                                              .hasSettlementAmount,
                                                        ) &&
                                                        !expandedVendors
                                                            .contains(v.key)
                                                    ? muted
                                                    : ink,
                                              ),
                                            ),
                                            if (v.key.address.isNotEmpty &&
                                                !expandedVendors.contains(
                                                  v.key,
                                                ))
                                              Text(
                                                _vendorCaption(v.value),
                                                style: type(14, color: muted),
                                              ),
                                          ],
                                        ),
                                      ),
                                      if (v.value.any(flaggedRows.contains))
                                        const StatusBadge(
                                          '확인 필요',
                                          attention: true,
                                        ),
                                      artwork(
                                        expandedVendors.contains(v.key)
                                            ? 'group_open'
                                            : 'group_closed',
                                        20,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (expandedVendors.contains(v.key)) ...[
                                const SizedBox(height: 6),
                                for (final (index, row) in v.value.indexed) ...[
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            row['vendor'] ?? '도매처 미확인',
                                            style: type(15, bold: true),
                                          ),
                                        ),
                                        if (byRow[row]!.confirmed)
                                          const StatusBadge('확인함'),
                                        const SizedBox(width: 10),
                                        TdsTextButton(
                                          size: TdsTextButtonSize.small,
                                          key: ValueKey(
                                            'summary-edit-${byRow[row]!.id}',
                                          ),
                                          onPressed: () => _edit(byRow[row]!),
                                          child: const Text('정보 수정'),
                                        ),
                                      ],
                                    ),
                                  ),
                                  _AmountRow(
                                    key: ObjectKey(row),
                                    index: index + 1,
                                    onEvidence: () =>
                                        showModalBottomSheet<void>(
                                          context: context,
                                          useRootNavigator: false,
                                          showDragHandle: true,
                                          builder: (_) => SafeArea(
                                            child: SingleChildScrollView(
                                              child: _ResultLine(
                                                item: byRow[row]!,
                                                retailer: widget.retailerLabel,
                                              ),
                                            ),
                                          ),
                                        ),
                                    onFocus: (add) => _amountFocus(row, add),
                                    label: byRow[row]!.displayRetailer(
                                      widget.retailerLabel,
                                    ),
                                    amount: history.settlementAmount(row),
                                    onAmount: (value) => setState(
                                      () => history.setSettlementAmount(
                                        row,
                                        value,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                    const SizedBox(height: 10),
                  ],
                  if (daily.isNotEmpty && groups.isEmpty)
                    Text('확인된 주문 항목이 없어요.', style: type(16)),
                  if (uncertainAddresses > 0)
                    Text('일부 주소는 원본에서 확인해 주세요.', style: type(14, color: muted)),
                  for (final source in emptySources)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '$source · 확인된 항목 없음',
                        style: type(14, color: muted),
                      ),
                    ),
                  const SizedBox(height: 4),
                ],
              ),
            ),
            if (_addAmount case final add?)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                child: SummaryAmountSteps(onAdd: add),
              )
            else if (MediaQuery.viewInsetsOf(context).bottom == 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SummaryButton(
                      daily.isEmpty ? '사입 주문서 가져오기' : '추가하기',
                      icon: artwork('result_add'),
                      fill: true,
                      onTap: () => open(),
                    ),
                    if (daily.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          if (widget.onReview != null && items.isNotEmpty) ...[
                            Expanded(
                              child: SummaryButton(
                                '사입 요청 검토',
                                onTap: () => _review(daily),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: SummaryButton(
                              '정산 내역서 발급',
                              outline: true,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => SummaryStatement(
                                    history: history,
                                    initialDay: day,
                                    retailer: widget.retailerLabel,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _dateArrow(String label, String icon, VoidCallback act) => Semantics(
    button: true,
    label: label,
    child: InkWell(
      onTap: act,
      child: Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white),
        ),
        child: artwork(icon, 20),
      ),
    ),
  );
}

class _AmountRow extends StatefulWidget {
  const _AmountRow({
    required this.label,
    required this.amount,
    required this.onAmount,
    required this.onFocus,
    required this.onEvidence,
    required this.index,
    super.key,
  });
  final String? label;
  final int? amount;
  final ValueChanged<int?> onAmount;
  final ValueChanged<ValueChanged<int>?> onFocus;
  final VoidCallback onEvidence;
  final int index;

  @override
  State<_AmountRow> createState() => _AmountRowState();
}

class _AmountRowState extends State<_AmountRow> {
  late final input = TextEditingController(text: widget.amount?.toString());
  late final focus = FocusNode()..addListener(_focusChanged);

  void _focusChanged() {
    setState(() {
      input.text = widget.amount?.toString() ?? '';
      input.selection = TextSelection.collapsed(offset: input.text.length);
    });
    widget.onFocus(focus.hasFocus ? add : null);
  }

  void add(int value) {
    if (!mounted) return;
    final next = ((int.tryParse(input.text) ?? 0) + value).clamp(
      0,
      999999999999,
    );
    input.text = next.toString();
    input.selection = TextSelection.collapsed(offset: input.text.length);
    widget.onAmount(next);
  }

  @override
  void dispose() {
    focus.removeListener(_focusChanged);
    focus.dispose();
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            button: true,
            label: '${widget.index}번 품목 원본 대조',
            child: InkWell(
              key: ValueKey('summary-evidence-${widget.index}'),
              onTap: widget.onEvidence,
              child: Text(widget.label ?? '소매처 미확인', style: type(16)),
            ),
          ),
        ),
        SizedBox(
          width: 130,
          height: 32,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Padding(
                  padding: EdgeInsets.only(
                    right: widget.amount == null || focus.hasFocus ? 0 : 22,
                  ),
                  child: TextField(
                    controller: input,
                    focusNode: focus,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(12),
                    ],
                    onChanged: (v) => widget.onAmount(int.tryParse(v)),
                    onSubmitted: (_) => focus.unfocus(),
                    textAlign: TextAlign.center,
                    style: focus.hasFocus
                        ? type(14, bold: true)
                        : const TextStyle(
                            color: Colors.transparent,
                            fontSize: 14,
                          ),
                    decoration: const InputDecoration(
                      isCollapsed: true,
                      border: InputBorder.none,
                      semanticCounterText: '정산 금액',
                    ),
                  ),
                ),
                if (!focus.hasFocus)
                  ExcludeSemantics(
                    child: IgnorePointer(
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: widget.amount == null ? 0 : 22,
                        ),
                        child: Text(
                          widget.amount == null ? '미입력' : won(widget.amount!),
                          style: type(
                            14,
                            bold: widget.amount != null,
                            color: widget.amount == null
                                ? const Color(0xFFB9B9B9)
                                : ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (widget.amount != null && !focus.hasFocus)
                  Positioned(
                    right: 3,
                    child: Semantics(
                      button: true,
                      label: '정산 금액 지우기',
                      child: InkWell(
                        onTap: () {
                          focus.unfocus();
                          input.clear();
                          widget.onAmount(null);
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: artwork('file_remove', 16),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _ResultLine extends StatelessWidget {
  const _ResultLine({required this.item, required this.retailer});
  final OrderCandidate item;
  final String? retailer;
  @override
  Widget build(BuildContext context) {
    final row = item.row;
    final name = item.displayRetailer(retailer);
    final checks = item.summaryChecks;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              row['market'] ?? '시장 미확인',
              row['address'] ?? '주소 미확인',
              row['vendor'] ?? '도매처 미확인',
            ].join(' · '),
            style: type(16, bold: true),
          ),
          Text(name == null ? '소매처 미확인' : '소매처: $name', style: type(14)),
          Text(item.evidence, style: type(14, color: muted)),
          if (!item.confirmed)
            for (final check in checks)
              Text(check, style: type(14, color: muted)),
        ],
      ),
    );
  }
}
