import 'dart:ui' show ImageFilter;
import 'package:flutter/services.dart';

import 'package:flutter/material.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';
import '../../local/presentation/common.dart' show ActionButton;
import 'summary_statement.dart';
import '../auth/data/summary_account.dart';
import 'account_settings.dart';
import 'import_dialog.dart';
import 'order_candidate.dart';
import 'summary_service.dart';
import 'summary_style.dart';

class OrderSummaryApp extends StatelessWidget {
  const OrderSummaryApp({
    required this.transport,
    this.picker = pickOrderFiles,
    this.signOut,
    this.account,
    this.history,
    this.onClose,
    this.onProfile,
    this.profileLabel,
    this.retailerLabel,
    this.onReview,
    super.key,
  });
  final SummaryHistory? history;
  final VoidCallback? onClose;
  final VoidCallback? onProfile;
  final String? profileLabel;
  final String? retailerLabel;
  final ValueChanged<List<OrderSummary>>? onReview;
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
      onClose: onClose,
      onProfile: onProfile,
      profileLabel: profileLabel,
      retailerLabel: retailerLabel,
      onReview: onReview,
    ),
  );
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '사입삼춘',
    debugShowCheckedModeBanner: false,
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
    this.onClose,
    this.onProfile,
    this.profileLabel,
    this.retailerLabel,
    this.onReview,
  });
  final SummaryHistory? history;
  final VoidCallback? onClose;
  final VoidCallback? onProfile;
  final String? profileLabel;
  final String? retailerLabel;
  final ValueChanged<List<OrderSummary>>? onReview;
  final SummaryAccount? account;
  final Future<void> Function()? signOut;
  final SummaryTransport transport;
  final FilePicker picker;
  @override
  State<_SummaryHome> createState() => _SummaryHomeState();
}

class _SummaryHomeState extends State<_SummaryHome> {
  late final service = widget.transport;
  late final history = widget.history ?? SummaryHistory();
  DateTime day = DateUtils.dateOnly(DateTime.now());
  final closedMarkets = <String>{};
  final expandedVendors = <({String market, String vendor, String address})>{};
  bool showing = false;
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
      if (mounted) open();
    });
  }

  Future<void> open() async {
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
          child: ImportDialog(service: service, pick: widget.picker, batch: id),
        ),
      ),
    );
    if (!mounted) return;
    showing = false;
    if (summary != null) {
      setState(() => history.record(submittedDay, summary, DateTime.now()));
      if (summary.rows.isNotEmpty) widget.onReview?.call([summary]);
    }
  }

  void changeDay(DateTime next) => setState(() {
    day = DateUtils.dateOnly(next);
    closedMarkets.clear();
    expandedVendors.clear();
  });
  @override
  Widget build(BuildContext context) {
    final daily = history.results[day] ?? [];
    final groups =
        <
          String,
          Map<({String market, String vendor, String address}), List<Json>>
        >{};
    for (final summary in daily) {
      for (final row in summary.rows) {
        final market = row['market'] as String? ?? '시장 미확인';
        final group = (
          market: market,
          vendor: row['vendor'] as String? ?? '도매처 미확인',
          address: row['address'] as String? ?? '',
        );
        ((groups[market] ??= {})[group] ??= []).add(row);
      }
    }
    final notes = [
      for (final s in daily)
        for (final source in s.sources)
          for (final note in source['notes'])
            '${s.sourceLabel(source['id'])} · $note',
    ];
    final now = DateTime.now();
    final time = history.updatedAt[day] ?? now;
    String two(int value) => value.toString().padLeft(2, '0');
    return Scaffold(
      body: SafeArea(
        minimum: const EdgeInsets.only(top: 50, bottom: 34),
        child: Column(
          children: [
            Container(
              height: 50,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Color(0xFFC2BABA))),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Semantics(
                    button: widget.onClose != null,
                    label: '돌아가기',
                    child: InkWell(
                      onTap: widget.onClose,
                      child: Image.asset(
                        'assets/images/summary_brand.png',
                        width: 40,
                        height: 25,
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                  ),
                  if (widget.onProfile != null)
                    Flexible(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: TdsTextButton(
                          size: TdsTextButtonSize.small,
                          key: const ValueKey('summary-profile'),
                          semanticLabel: '내 정보',
                          onPressed: widget.onProfile,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  widget.profileLabel ?? '내 정보',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: type(16, bold: true),
                                ),
                              ),
                              const SizedBox(width: 8),
                              artwork('figma_chevron', 20),
                            ],
                          ),
                        ),
                      ),
                    )
                  else if (widget.signOut == null)
                    Text('AI 주문서 요약', style: type(16, bold: true))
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
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 24, 19, 30),
                children: [
                  Center(
                    child: Text(
                      '${two(time.hour)}시 ${two(time.minute)}분 ${two(time.second)}초',
                      style: type(16, color: muted),
                    ),
                  ),
                  const SizedBox(height: 2),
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
                                  style: type(24, bold: true, height: 1.2),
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
                  const SizedBox(height: 28),
                  SizedBox(
                    height:
                        (MediaQuery.sizeOf(context).height -
                                (MediaQuery.viewInsetsOf(context).bottom > 0
                                    ? MediaQuery.viewInsetsOf(context).bottom +
                                          205
                                    : 381))
                            .clamp(110.0, 399.0),
                    child: ListView(
                      padding: EdgeInsets.zero,
                      children: [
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
                                  Flexible(
                                    child: Text(entry.key, style: type(16)),
                                  ),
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
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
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
                                                  !expandedVendors.contains(
                                                    v.key,
                                                  )
                                              ? paper
                                              : Colors.white,
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 20,
                                          vertical: 12,
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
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
                                      for (final (index, row)
                                          in v.value.indexed)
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
                                                      row: row,
                                                      source: daily
                                                          .firstWhere(
                                                            (s) => s.rows
                                                                .contains(row),
                                                          )
                                                          .sourceLabel(
                                                            row['source_id'],
                                                          ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          onFocus: (add) =>
                                              _amountFocus(row, add),
                                          label: widget.retailerLabel,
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
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],
                          const SizedBox(height: 10),
                        ],
                        if (daily.isNotEmpty && groups.isEmpty)
                          Text('확인된 주문 항목이 없어요.', style: type(16)),
                        for (final note in notes)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              note,
                              style: type(14, color: failureRed),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (_addAmount == null)
                    SummaryButton(
                      daily.isEmpty ? '사입 주문서 가져오기' : '추가하기',
                      icon: artwork('result_add'),
                      fill: true,
                      onTap: open,
                    ),
                  if (_addAmount == null && daily.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SummaryButton(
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
                  ],
                  if (_addAmount == null &&
                      widget.onReview != null &&
                      groups.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: ActionButton(
                        '사입 요청 검토',
                        onPressed: () => widget.onReview!(daily),
                      ),
                    ),
                ],
              ),
            ),
            if (_addAmount case final add?)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                child: SummaryAmountSteps(onAdd: add),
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
                          won(widget.amount ?? 0),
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
  const _ResultLine({required this.row, required this.source});
  final Json row;
  final String source;
  @override
  Widget build(BuildContext context) {
    final variants = [
      row['color'],
      row['size'],
    ].whereType<String>().join(' · ');
    const kinds = {
      'order': '주문',
      'return': '반품',
      'pending': '미송',
      'cancel': '취소',
      'sample': '샘플',
      'change': '변경',
    };
    const fields = {
      'market': '시장',
      'vendor': '도매처',
      'address': '위치',
      'product': '품명',
      'color': '색상',
      'size': '사이즈',
      'quantity': '수량',
      'unit_price': '단가',
      'amount': '금액',
      'kind': '거래 구분',
      'source': '원본',
      'overlap': '겹치는 행',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${row['product'] ?? '품명 미확인'}${variants.isEmpty ? '' : ' · $variants'}',
            style: type(16, bold: true),
          ),
          Text(
            '${row['vendor'] ?? '도매처 미확인'} · ${kinds[row['kind']] ?? '구분 미확인'} · 수량 ${row['quantity'] ?? '미확인'}',
            style: type(14),
          ),
          Text(
            '단가 ${row['unit_price'] ?? '미확인'} · 금액 ${row['amount'] ?? '미확인'}',
            style: type(14),
          ),
          Text(
            '$source · ${row['location']} · 원본 대조 전',
            style: type(12, color: muted),
          ),
          for (final issue in row['review'])
            Text(
              '${fields[issue['field']]} 확인 필요 · ${issue['reason']}',
              style: type(12, color: failureRed),
            ),
        ],
      ),
    );
  }
}
