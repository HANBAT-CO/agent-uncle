import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../features/order_summary/capture/local_reader.dart';
import '../../features/order_summary/order_candidate.dart';
import '../../features/order_summary/personal_term_editor.dart';
import '../../features/order_summary/personal_term_store.dart';
import '../../features/order_summary/personal_terms.dart';
import '../../features/order_summary/summary_service.dart';
import '../app_services.dart';
import 'common.dart';

const _columns = {
  'market': '상가',
  'vendor': '도매처명',
  'floor': '층수',
  'unit': '호수',
};

/// 캡처별로 결과를 추가한다. 먼저 고친 주문이나 반복 점포는 덮어쓰지 않는다.
class CaptureReview extends StatefulWidget {
  const CaptureReview({
    required this.picker,
    required this.store,
    required this.session,
    super.key,
  });
  final FilePicker picker;
  final PersonalTermStore? store;
  final SummaryHistory session;
  @override
  State<CaptureReview> createState() => _CaptureReviewState();
}

class _CaptureReviewState extends State<CaptureReview> {
  final rows = <Json>[];
  final notes = <String>[];
  int total = 0, done = 0;
  String? notice;
  bool get current =>
      mounted &&
      identical(AppScope.read(context).summaryHistory, widget.session);

  Future<void> pick() async {
    try {
      final files = await widget.picker(
        OrderInputSource.photos,
        maxFiles,
        maxBatchBytes,
      );
      if (!current || files.isEmpty) return;
      if (files.length > maxFiles) {
        setState(() => notice = '한 번에 $maxFiles장까지 선택해 주세요.');
        return;
      }
      final terms = await widget.store?.load() ?? const PersonalTerms();
      if (!current) return;
      setState(() {
        total += files.length;
        notice = null;
      });
      var remaining = maxBatchBytes;
      for (final input in files) {
        if (!current) return;
        final source = '${done + 1}번 사진';
        try {
          final file = await OrderFile.read(input, source, remaining);
          if (!current) return;
          remaining -= file.bytes?.length ?? 0;
          if (file.error != null) {
            notes.add('$source · ${file.error}');
          } else {
            final result = await readCapturePage(file, terms);
            if (!current) return;
            rows.addAll((result['rows'] as List).cast<Json>());
            for (final note in result['notes']) {
              notes.add('$source · $note');
            }
          }
        } on PlatformException catch (e) {
          notes.add(
            e.code == 'unsupported'
                ? '$source · iOS 16 이상과 한국어 인식이 필요해요.'
                : '$source · 사진을 읽지 못했어요.',
          );
        } catch (_) {
          notes.add('$source · 카톡이나 엑셀 캡처를 다시 골라 주세요.');
        }
        if (!current) return;
        setState(() {
          done++;
        });
        await WidgetsBinding.instance.endOfFrame;
      }
    } catch (_) {
      if (current) setState(() => notice = '사진 또는 내 사전을 열지 못했어요. 다시 시도해 주세요.');
    }
  }

  Future<void> edit(int index) async {
    final changed = await openPage<Json>(
      context,
      _Correct(rows[index], widget.store),
    );
    if (current && changed != null) {
      setState(() {
        rows[index] = changed;
        notice = null;
      });
    }
  }

  Future<void> copy() async {
    if (!current) return;
    final text = rows
        .where((r) => r['confirmed'] == true)
        .map(
          (r) => [
            r['market'],
            r['building'],
            r['floor'],
            r['unit'],
            r['vendor'],
          ].whereType<String>().join(' '),
        )
        .join('\n');
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (current) setState(() => notice = '확인한 주문만 복사했어요.');
  }

  @override
  Widget build(BuildContext context) {
    if (!identical(AppScope.of(context).summaryHistory, widget.session)) {
      return const PageFrame(
        title: '캡처 검토',
        children: [Info('계정이 바뀌었어요. 다시 열어 주세요.')],
      );
    }
    final confirmed = rows.where((r) => r['confirmed'] == true).length;
    final items = <Widget>[
      const Info(
        '카톡과 엑셀 캡처를 이 기기에서 읽어요. 행을 눌러 확인하면 복사할 수 있어요. 화면을 닫으면 초안은 사라져요.',
      ),
      ActionButton('캡처 선택', onPressed: pick, enabled: done == total),
      if (total > 0)
        Info('사진 $done/$total장 · 주문 ${rows.length}건 중 $confirmed건 확인'),
      if (confirmed > 0)
        ActionButton('확인한 $confirmed건 복사', weak: true, onPressed: copy),
      if (notice != null) Info(notice!),
      for (final note in notes) Info(note),
    ];
    return PageFrame(
      title: '캡처 검토',
      body: ListView.builder(
        itemCount: items.length + rows.length,
        itemBuilder: (_, i) {
          if (i < items.length) return items[i];
          final index = i - items.length, row = rows[index];
          final suggested = row['suggestedUnit'] as String?;
          final state = row['confirmed'] == true
              ? '확인함'
              : suggested != null
              ? '호수 확인'
              : (row['review'] as List).isEmpty
              ? '검토 전'
              : '보완 필요';
          final name = row['vendor'] ?? '도매처 미확인';
          return Item(
            '${index + 1}. $name · $state',
            key: ValueKey('capture-row-$index'),
            subtitle: [
              row['source_id'],
              row['market'] ?? row['rawMarket'] ?? '상가 미확인',
              row['building'],
              row['floor'] ?? '층수 미확인',
              row['unit'] ?? '호수 미확인',
              if (suggested != null) '· 수정 후보 $suggested',
            ].whereType<String>().join(' '),
            onTap: () => edit(index),
          );
        },
      ),
      children: const [],
    );
  }
}

class _Correct extends StatefulWidget {
  const _Correct(this.row, this.store);
  final Json row;
  final PersonalTermStore? store;
  @override
  State<_Correct> createState() => _CorrectState();
}

class _CorrectState extends State<_Correct> {
  late final fields = {
    for (final k in _columns.keys)
      k: TextEditingController(text: widget.row[k]),
  };
  String? warning;
  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  void confirmRow() {
    final values = {for (final e in fields.entries) e.key: e.value.text.trim()};
    if (values.values.any(
      (v) => v.isEmpty || v.contains(RegExp(r'[\n\r\t]')),
    )) {
      setState(() => warning = '네 칸을 모두 확인해 주세요.');
      return;
    }
    if (RegExp(r'^\d+(?:[.．]|만\s*원|원)$').hasMatch(values['unit']!)) {
      setState(() => warning = '호수를 다시 확인해 주세요.');
      return;
    }
    Navigator.of(context).pop(
      <String, dynamic>{...widget.row, ...values, 'confirmed': true}
        ..remove('suggestedUnit'),
    );
  }

  Widget unitChoices(String original, String suggested) {
    String describe(String unit) => switch (unit.split('-').first) {
      '1' => '$unit (숫자 1)',
      'i' => '$unit (소문자 아이)',
      'I' => '$unit (대문자 아이)',
      'l' => '$unit (소문자 엘)',
      _ => unit,
    };
    final labels = {
      original: '기존 호수 ${describe(original)}',
      suggested: '수정 후보 ${describe(suggested)}',
    };
    final controller = fields['unit']!;
    return ValueListenableBuilder(
      valueListenable: controller,
      builder: (_, value, _) => Choices(
        stacked: true,
        options: labels.values.toList(),
        value: labels[value.text] ?? '',
        onChanged: (choice) {
          controller.text = choice == labels[suggested] ? suggested : original;
          if (warning != null) setState(() => warning = null);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final original = r['unit'] as String?;
    final suggested = r['suggestedUnit'] as String?;
    final choices =
        (r['marketChoices'] as List?)?.cast<String>() ?? const <String>[];
    return PageFrame(
      title: '주문 확인',
      children: [
        Info(
          [
            r['source_id'],
            r['location'],
            r['building'],
          ].whereType<String>().join(' · '),
        ),
        for (final reason in r['review']) Info(reason['reason']),
        if (r['rawMarket'] != null || r['rawVendor'] != null)
          Info(
            '읽은 표현  ${[r["rawMarket"], r["rawVendor"]].whereType<String>().join(" · ")}',
          ),
        for (final entry in fields.entries) ...[
          Field(_columns[entry.key]!, controller: entry.value),
          if (entry.key == 'market' && choices.isNotEmpty)
            Choices(
              options: choices,
              value: entry.value.text,
              stacked: true,
              onChanged: (value) => setState(() => entry.value.text = value),
            ),
          if (entry.key == 'unit' && original != null && suggested != null)
            unitChoices(original, suggested),
        ],
        if (warning != null) Info(warning!, error: true),
        ActionButton('이번 주문만 확인', onPressed: confirmRow),
        if (widget.store != null) ...[
          const Info('다음에도 쓰려면 사전에 별도로 저장해 주세요. 이미 읽은 주문에는 적용되지 않아요.'),
          for (final k in ['market', 'vendor'])
            Item(
              '${_columns[k]} 표현을 내 사전에 저장',
              onTap: () => editPersonalTerm(
                context,
                widget.store!,
                kind: k == 'market'
                    ? PersonalTermKind.market
                    : PersonalTermKind.vendor,
                alias: r[k == 'market' ? 'rawMarket' : 'rawVendor'] ?? '',
                value: fields[k]!.text,
              ),
            ),
        ],
      ],
    );
  }
}
