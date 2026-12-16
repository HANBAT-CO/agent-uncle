import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

import 'order_candidate.dart';
import 'summary_style.dart';

String won(int amount) =>
    '${amount.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}원';

String summaryDay(DateTime day) => '${day.year}년 ${day.month}월 ${day.day}일';

class SummaryAmountSteps extends StatelessWidget {
  const SummaryAmountSteps({required this.onAdd, super.key});
  final ValueChanged<int> onAdd;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 4,
    alignment: WrapAlignment.center,
    children: [
      for (final n in [100, 50, 10, 1])
        ChoiceChip(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          backgroundColor: Colors.white,
          side: const BorderSide(color: Color(0xFFDCD6D6), width: 2),
          shape: const StadiumBorder(),
          labelStyle: type(16, bold: true),
          label: Text('+$n만'),
          selected: false,
          onSelected: (_) => onAdd(n * 10000),
        ),
    ],
  );
}

enum _Mode { issue, detail, search }

typedef _Line = ({String vendor, String retailer, int amount, DateTime? time});

class SummaryStatement extends StatefulWidget {
  const SummaryStatement({
    required this.history,
    required this.initialDay,
    required this.retailer,
    super.key,
  });
  final SummaryHistory history;
  final DateTime initialDay;
  final String? retailer;
  @override
  State<SummaryStatement> createState() => _SummaryStatementState();
}

class _SummaryStatementState extends State<SummaryStatement> {
  late DateTime day = widget.initialDay;
  final query = TextEditingController();
  _Mode mode = _Mode.issue;
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  List<_Line> lines(DateTime date) => [
    for (final summary
        in widget.history.results[DateUtils.dateOnly(date)] ?? [])
      for (final row in summary.rows)
        if (widget.history.settlementAmount(row) case final value?)
          (
            vendor: row['vendor'] as String? ?? '도매처 미확인',
            retailer:
                OrderCandidate.retailerContext(row) ??
                widget.retailer ??
                '소매처 미확인',
            amount: value,
            time: widget.history.receivedAt(row),
          ),
  ];
  String _time(DateTime t) => [
    t.hour,
    t.minute,
    t.second,
  ].map((n) => n.toString().padLeft(2, '0')).join(':');
  int total(List<_Line> rows) => rows.fold(0, (sum, row) => sum + row.amount);

  Future<void> copy(List<_Line> ls, String heading) async {
    if (ls.isEmpty) return;
    try {
      await Clipboard.setData(
        ClipboardData(
          text: [
            heading,
            for (final l in ls) '${l.retailer} · ${l.vendor}: ${won(l.amount)}',
            '합계: ${won(total(ls))}',
          ].join('\n'),
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('정산 내역을 복사했어요.')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('복사하지 못했어요. 다시 시도해 주세요.')));
      }
    }
  }

  Widget card(String heading, List<_Line> ls) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Expanded(child: Text(heading, style: type(16, bold: true))),
            TextButton.icon(
              onPressed: () => copy(ls, heading),
              icon: const Icon(
                Icons.copy_outlined,
                size: 16,
                color: Color(0xFF909090),
              ),
              label: Text('복사', style: type(14, color: muted)),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(44, 38),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ),
      ),
      DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
          child: Column(
            children: [
              for (final l in ls)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 14,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (mode != _Mode.issue && l.time != null)
                        Text(_time(l.time!), style: type(14, color: muted)),
                      row(l.vendor, won(l.amount)),
                    ],
                  ),
                ),
              const Divider(color: Color(0xFFDCD3D3), height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                child: row('총합', won(total(ls))),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
    ],
  );

  Widget row(String label, String value) => Row(
    children: [
      Expanded(child: Text(label, style: type(16))),
      const SizedBox(width: 8),
      Text(value, style: type(16, bold: true)),
    ],
  );

  Widget _dateArrow(String label, String asset, int delta) => Semantics(
    button: true,
    label: label,
    child: Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: InkWell(
        key: ValueKey(asset),
        onTap: () => setState(
          () => day = DateTime(day.year, day.month, day.day + delta),
        ),
        child: Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white),
          ),
          child: artwork(asset, 20),
        ),
      ),
    ),
  );

  Future<void> chooseDay() async {
    final date = await showDatePicker(
      context: context,
      initialDate: day,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (mounted && date != null) setState(() => day = date);
  }

  @override
  Widget build(BuildContext context) {
    final search = mode == _Mode.search;
    final ls = lines(day);
    final groups = <String, List<_Line>>{};
    final input = query.text.trim().toLowerCase();
    if (search && input.isNotEmpty) {
      final dates = widget.history.results.keys.toList()..sort();
      for (final d in dates) {
        final hit = lines(
          d,
        ).where((l) => l.retailer.toLowerCase().contains(input)).toList();
        if (hit.isNotEmpty) {
          groups['${summaryDay(d)} (${'월화수목금토일'[d.weekday - 1]})'] = hit;
        }
      }
    } else if (!search) {
      for (final line in ls) {
        (groups[line.retailer] ??= []).add(line);
      }
    }
    return Scaffold(
      backgroundColor: paper,
      body: SafeArea(
        minimum: const EdgeInsets.only(top: 50, bottom: 34),
        child: Column(
          children: [
            Container(
              height: 50,
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Color(0xFFC2BABA))),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 60,
                    child: IconButton(
                      tooltip: '뒤로',
                      onPressed: () {
                        switch (mode) {
                          case _Mode.issue:
                            Navigator.pop(context);
                          case _Mode.detail:
                            setState(() => mode = _Mode.issue);
                          case _Mode.search:
                            query.clear();
                            setState(() => mode = _Mode.detail);
                        }
                      },
                      icon: artwork('figma_back', 20),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      switch (mode) {
                        _Mode.issue => '정산 내역서 발급',
                        _Mode.detail => '정산 내역서 상세',
                        _Mode.search => '정산 내역서 상세 검색',
                      },
                      textAlign: TextAlign.center,
                      style: type(16, bold: true),
                    ),
                  ),
                  SizedBox(
                    width: 60,
                    child: mode == _Mode.detail
                        ? IconButton(
                            tooltip: '검색',
                            onPressed: () =>
                                setState(() => mode = _Mode.search),
                            icon: artwork('figma_search', 20),
                          )
                        : null,
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 24, 19, 12),
                children: [
                  if (search)
                    TextField(
                      controller: query,
                      autofocus: true,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: '소매처 이름으로 검색하세요.',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: input.isEmpty
                            ? null
                            : IconButton(
                                tooltip: '검색어 지우기',
                                onPressed: () => setState(query.clear),
                                icon: const Icon(Icons.close),
                              ),
                        filled: true,
                        fillColor: Colors.white,
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(
                            color: Color(0xFFE3E3E3),
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(
                            color: Color(0xFFE3E3E3),
                          ),
                        ),
                      ),
                    )
                  else ...[
                    SizedBox(
                      height: 29,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _dateArrow('이전 날짜', 'day_previous', -1),
                          const SizedBox(width: 12),
                          Flexible(
                            child: InkWell(
                              onTap: chooseDay,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      summaryDay(day),
                                      maxLines: 1,
                                      style: type(24, bold: true, height: 1.2),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  artwork('summary_calendar', 24),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          _dateArrow('다음 날짜', 'day_next', 1),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    Container(
                      alignment: Alignment.center,
                      height: 47,
                      decoration: BoxDecoration(
                        border: Border.all(color: green),
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: const [
                          BoxShadow(color: Color(0x26000000), blurRadius: 5),
                        ],
                      ),
                      child: Text(
                        '총 금액: ${won(total(ls))}',
                        style: type(20, bold: true),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  if (groups.isEmpty && (!search || input.isNotEmpty))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        search ? '검색 결과가 없어요.' : '입력된 정산 금액이 없어요.',
                        textAlign: TextAlign.center,
                        style: type(14, color: muted),
                      ),
                    ),
                  for (final group in groups.entries)
                    card(group.key, group.value),
                ],
              ),
            ),
            if (mode == _Mode.issue)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 19, 30),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SummaryButton(
                      '정산 내역서 복사',
                      fill: true,
                      onTap: ls.isEmpty
                          ? null
                          : () => copy(ls, summaryDay(day)),
                    ),
                    const SizedBox(height: 12),
                    SummaryButton(
                      '정산 내역 상세 확인하기',
                      outline: true,
                      onTap: () => setState(() => mode = _Mode.detail),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
