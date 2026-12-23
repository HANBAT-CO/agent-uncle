import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../../local/presentation/common.dart';
import 'order_candidate.dart';

/// 사용자 동작으로만 수정한다. 한 행의 정산과 요청 검토에 같은 값을 사용한다.
Future<bool> editSummaryNames(
  BuildContext context,
  OrderCandidate candidate, {
  String? retailerLabel,
}) async =>
    await openPage<bool>(
      context,
      _EditSummary(candidate: candidate, retailerLabel: retailerLabel),
    ) ??
    false;

class _EditSummary extends StatefulWidget {
  const _EditSummary({required this.candidate, this.retailerLabel});
  final OrderCandidate candidate;
  final String? retailerLabel;

  @override
  State<_EditSummary> createState() => _EditSummaryState();
}

class _EditSummaryState extends State<_EditSummary> {
  late final fields = {
    '시장명': TextEditingController(text: widget.candidate.row['market']),
    '도매처명': TextEditingController(text: widget.candidate.row['vendor']),
    '소매처명': TextEditingController(
      text: widget.candidate.displayRetailer(widget.retailerLabel),
    ),
    '주소 (층수·호수)': TextEditingController(text: widget.candidate.row['address']),
  };
  String? warning;
  @override
  void dispose() {
    for (final controller in fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void save({required bool approve}) {
    final values = fields.values.map((e) => e.text.trim()).toList();
    if (values.any(
      (v) =>
          v.length > 100 || RegExp(r'[\x00-\x1f\x7f\u2028\u2029]').hasMatch(v),
    )) {
      setState(() => warning = '각 항목은 줄 바꿈 없이 100자까지 입력해 주세요.');
      return;
    }
    if (approve &&
        (values[0].isEmpty ||
            values[1].isEmpty ||
            !OrderCandidate.validAddress(values[3]))) {
      setState(() => warning = '시장명과 도매처명, 층수와 호수를 확인해 주세요. 예) 3층 A15');
      return;
    }
    widget.candidate.saveNames(
      market: values[0],
      vendor: values[1],
      retailer: values[2],
      address: values[3],
      confirm: approve,
    );
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.candidate;
    return PageFrame(
      title: '주문 정보 수정',
      bottom: ActionButton(
        item.canConfirm ? '이 주문 확인' : '수정 저장',
        bottom: true,
        onPressed: () => save(approve: item.canConfirm),
      ),
      children: [
        Info(item.evidence),
        if (!item.canConfirm)
          const Info('주문 여부를 다시 확인할 행이에요. 이름 수정은 가능하며 주문 복사에서 제외돼요.')
        else if (item.summaryChecks.isNotEmpty)
          Info(item.summaryChecks.join(' · ')),
        for (final field in fields.entries)
          Field(
            field.key,
            controller: field.value,
            key: ValueKey('summary-${field.key}'),
          ),
        if (warning != null) Info(warning!, error: true),
        const Info('이 주문서의 한 행에만 반영돼요. 거래처 정보와 이미 보낸 요청은 바뀌지 않아요.'),
        if (item.canConfirm)
          ActionButton(
            '확인하지 않고 수정만 저장',
            onPressed: () => save(approve: false),
            weak: true,
          ),
      ],
    );
  }
}

/// 확인 필요 목록과 일괄 확인 대상은 서로 섞지 않는다.
/// 페이지를 여는 것만으로는 어떤 주문도 확인 처리되지 않는다.
class SummaryReviewPage extends StatefulWidget {
  const SummaryReviewPage({
    required this.items,
    required this.bulk,
    this.retailerLabel,
    super.key,
  });
  final List<OrderCandidate> items;
  final String? retailerLabel;
  final bool bulk;

  @override
  State<SummaryReviewPage> createState() => _SummaryReviewPageState();
}

class _SummaryReviewPageState extends State<SummaryReviewPage> {
  late final selected = widget.items
      .where((item) => item.batchEligible)
      .toSet();

  Future<void> edit(OrderCandidate item) async {
    final saved = await editSummaryNames(
      context,
      item,
      retailerLabel: widget.retailerLabel,
    );
    if (mounted && saved) setState(() => selected.remove(item));
  }

  void approve() {
    for (final item in selected) {
      item.confirmOrdinary();
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final bulk = widget.bulk;
    return PageFrame(
      title: bulk ? '일괄 확인' : '확인이 필요한 주문',
      header: Info(
        bulk
            ? '선택한 주문만 확인해요. 제외할 주문은 체크를 풀고, 이름을 고치려면 행을 누르세요.'
            : '행을 눌러 원본과 대조하고 수정하세요. 호수나 소매처가 불분명한 주문은 한 건씩 확인해 주세요.',
      ),
      bottom: bulk
          ? ActionButton(
              '선택한 ${selected.length}건 확인',
              enabled: selected.isNotEmpty,
              bottom: true,
              onPressed: approve,
            )
          : null,
      body: ListView.builder(
        itemCount: widget.items.length,
        itemBuilder: (_, index) {
          final item = widget.items[index], row = item.row;
          final name = row['vendor'] ?? '도매처 미확인';
          return Item(
            '${index + 1}. $name',
            subtitle: [
              row['market'] ?? '시장 미확인',
              row['address'] ?? '주소 미확인',
              item.displayRetailer(widget.retailerLabel),
              item.evidence,
            ].whereType<String>().join(' · '),
            onTap: () => edit(item),
            leading: bulk && item.batchEligible
                ? TdsCheckbox(
                    semanticLabel: '${index + 1}번 주문 선택',
                    checked: selected.contains(item),
                    onChanged: (value) => setState(() {
                      if (value) {
                        selected.add(item);
                      } else {
                        selected.remove(item);
                      }
                    }),
                  )
                : null,
            trailing: bulk && item.batchEligible
                ? null
                : StatusBadge(
                    item.confirmed
                        ? '확인함'
                        : item.canConfirm
                        ? '개별 확인'
                        : '복사 제외',
                    attention: !item.confirmed,
                  ),
          );
        },
      ),
      children: const [],
    );
  }
}
