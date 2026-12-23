import 'package:flutter/foundation.dart'
    show compute, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../../features/order_summary/capture/local_reader.dart';
import '../../features/order_summary/capture/screens.dart'
    show flagOverlappingScreens;
import '../../features/order_summary/capture/document_reader.dart';
import '../../features/order_summary/order_candidate.dart';
import '../../features/order_summary/order_text_input.dart';
import '../../features/order_summary/personal_term_editor.dart';
import '../../features/order_summary/personal_term_store.dart';
import '../../features/order_summary/personal_terms.dart';
import '../../features/order_summary/summary_service.dart';
import '../app_services.dart';
import 'common.dart';

bool get canReadCapturePhotos =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

const _columns = {
  'market': '시장(상가)',
  'vendor': '도매처명',
  'floor': '층수',
  'unit': '호수',
  'retailer': '소매처명 (선택)',
};

String _address(Json row) => [
  row['market'] ?? row['rawMarket'] ?? '시장 미확인',
  row['building'],
  row['floor'] ?? row['floorHint'] ?? '층수 미확인',
  row['unit'] ?? '호수 미확인',
].whereType<String>().join(' ');

bool _flagged(Json row) =>
    row['suggestedUnit'] != null ||
    row['suggestedVendor'] != null ||
    (row['review'] as List).isNotEmpty ||
    const [
      'market',
      'vendor',
      'floor',
      'unit',
    ].any((k) => (row[k] as String?)?.trim().isNotEmpty != true);

String _line(Json row) => [
  _address(row),
  row['vendor'],
  if (row['retailer'] case final String name when name.isNotEmpty) '소매처 $name',
].whereType<String>().join(' ');

Json _readBook((Uint8List, String, PersonalTerms) a) =>
    parseOrderWorkbook(a.$1, a.$2, a.$3);
Json _readText((String, String, PersonalTerms) a) =>
    parseOrderText(a.$1, a.$2, a.$3);

/// 원본 파일은 저장하지 않고, 로그인 세션별로 확인 중인 행만 보관한다.
class _Draft {
  final rows = <Json>[];
  final notes = <String>[];
  int sequence = 0;
  bool? useServer;
}

final _drafts = Expando<_Draft>();

class CaptureReview extends StatefulWidget {
  const CaptureReview({
    required this.picker,
    required this.store,
    required this.session,
    this.allowPhotos = true,
    this.onAnalyze,
    super.key,
  });
  final FilePicker picker;
  final PersonalTermStore? store;
  final SummaryHistory session;
  final bool allowPhotos;
  final Future<void> Function(OrderInputSource?)? onAnalyze;
  @override
  State<CaptureReview> createState() => _CaptureReviewState();
}

class _CaptureReviewState extends State<CaptureReview> {
  late final _Draft draft = _drafts[widget.session] ??= _Draft();
  List<Json> get rows => draft.rows;
  List<String> get notes => draft.notes;
  final scroll = ScrollController();
  bool get server =>
      widget.onAnalyze != null && (draft.useServer ?? !widget.allowPhotos);
  bool choosing = false, busy = false, onlyFlagged = false;
  String? progress, notice;

  bool get current =>
      mounted &&
      identical(AppScope.read(context).summaryHistory, widget.session);

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void append(Json result, String source) {
    final incoming = (result['rows'] as List).cast<Json>();
    if (const {'kakao', 'preview', 'excel'}.contains(result['kind'])) {
      flagOverlappingScreens(rows, incoming);
    }
    rows.addAll(incoming);
    for (final note in result['notes']) {
      notes.add('$source · $note');
    }
  }

  Future<void> pick(OrderInputSource source) async {
    if (!current || busy) return;
    setState(() {
      busy = true;
      notice = null;
    });
    try {
      if (server) {
        await widget.onAnalyze!(source);
        return;
      }
      final terms = await widget.store?.load() ?? const PersonalTerms();
      if (!mounted || !current) return;
      if (source == OrderInputSource.text) {
        final text = await openPage<String>(
          context,
          const OrderTextInput(server: false),
        );
        if (text == null || !current) return;
        final label = '${++draft.sequence}번 텍스트';
        final result = await compute(_readText, (text, label, terms));
        if (!current) return;
        append(result, label);
        setState(() {
          choosing = false;
          onlyFlagged = false;
          progress = '텍스트 정리 완료';
        });
        return;
      }
      final photo = source == OrderInputSource.photos;
      if (photo && !widget.allowPhotos) return;
      final files = await widget.picker(source, maxFiles, maxBatchBytes);
      if (!current || files.isEmpty) return;
      if (files.length > maxFiles) {
        setState(() => notice = '한 번에 $maxFiles개까지 선택해 주세요.');
        return;
      }
      var remaining = maxBatchBytes;
      final kind = photo ? '사진' : '엑셀';
      final suffix = photo ? '장' : '개';
      setState(() {
        choosing = false;
        onlyFlagged = false;
        progress = '$kind 0/${files.length}$suffix';
      });
      for (final (index, input) in files.indexed) {
        if (!current) return;
        final label = '${++draft.sequence}번 $kind';
        try {
          final file = await OrderFile.read(input, label, remaining);
          if (!current) return;
          remaining -= file.bytes?.length ?? 0;
          if (file.error != null) {
            notes.add('$label · ${file.error}');
          } else {
            final result = photo
                ? await readCapturePage(file, terms)
                : await compute(_readBook, (file.bytes!, label, terms));
            if (!current) return;
            append(result, label);
          }
        } on PlatformException catch (e) {
          if (!current) return;
          notes.add(
            e.code == 'unsupported'
                ? '$label · iOS 16 이상과 한국어 인식이 필요해요.'
                : '$label · 사진을 읽지 못했어요.',
          );
        } on FormatException catch (e) {
          if (!current) return;
          notes.add('$label · ${photo ? '카톡이나 엑셀 캡처를 다시 골라 주세요.' : e.message}');
        } catch (_) {
          if (!current) return;
          notes.add('$label · 파일을 읽지 못했어요. 원본을 확인해 주세요.');
        }
        if (!current) return;
        setState(() => progress = '$kind ${index + 1}/${files.length}$suffix');
        await WidgetsBinding.instance.endOfFrame;
      }
    } on FormatException catch (e) {
      if (current) setState(() => notice = e.message);
    } catch (_) {
      if (current) setState(() => notice = '자료 또는 내 사전을 열지 못했어요. 다시 시도해 주세요.');
    } finally {
      if (current) setState(() => busy = false);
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
        if (!rows.any((r) => r['confirmed'] != true && _flagged(r))) {
          onlyFlagged = false;
        }
      });
    }
  }

  Future<void> confirmReady() async {
    final batch = rows
        .where((r) => r['confirmed'] != true && !_flagged(r))
        .toList();
    if (batch.isEmpty || !current) return;
    final accepted = await openPage<_BatchApproval>(
      context,
      _BatchCheck(batch, widget.session),
    );
    if (!current || accepted == null || accepted.orders.isEmpty) return;
    setState(() {
      for (final r in accepted.orders) {
        if (_flagged(r)) continue;
        if (accepted.useTitles &&
            r['retailer'] == null &&
            r['suggestedRetailer'] != null) {
          r['retailer'] = r.remove('suggestedRetailer');
        }
        r['confirmed'] = true;
      }
      notice = '${accepted.orders.length}건을 확인했어요. 전송된 주문은 없어요.';
    });
  }

  Future<void> clear() async {
    if (busy || !current) return;
    final ok = await confirm(
      context,
      '기기에서 정리한 목록을 비울까요?',
      '직접 수정한 내용을 포함해 이 목록의 ${rows.length}건이 사라집니다. AI 분석 기록은 그대로 유지돼요.',
      confirmButton: '목록 비우기',
    );
    if (!ok || !current || busy) return;
    setState(() {
      rows.clear();
      notes.clear();
      progress = notice = null;
      onlyFlagged = choosing = false;
      draft.sequence = 0;
    });
  }

  Future<void> copy() async {
    if (!current) return;
    final text = rows
        .where((r) => r['confirmed'] == true)
        .map(_line)
        .join('\n');
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (current) setState(() => notice = '확인한 주문만 복사했어요.');
  }

  Widget _inputs() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.onAnalyze != null)
        Inset(
          child: TdsSegmentedControl(
            semanticLabel: '처리 방법',
            size: TdsSegmentedControlSize.large,
            value: server ? 'server' : 'local',
            items: const [
              TdsSegmentedControlItem(value: 'local', text: '이 기기에서'),
              TdsSegmentedControlItem(value: 'server', text: 'AI 분석'),
            ],
            onChanged: (value) {
              if (busy) return;
              setState(() {
                draft.useServer = value == 'server';
                choosing = true;
                notice = null;
              });
            },
          ),
        ),
      Info(
        server
            ? '사진·텍스트·엑셀을 함께 첨부할 수 있어요. 전송 전에 한 번 더 확인해요.'
            : '기기 안에서만 읽어요. 정리한 목록은 로그인한 동안 유지돼요.',
      ),
      FigmaSurface(
        padding: const EdgeInsets.symmetric(vertical: 4),
        children: [
          if (widget.allowPhotos || server)
            Item(
              '사진',
              key: const ValueKey('import-photos'),
              subtitle: server ? '사진 보관함에서 선택' : '카톡과 엑셀 캡처',
              onTap: busy ? null : () => pick(OrderInputSource.photos),
            ),
          Item(
            '텍스트 붙여넣기',
            key: const ValueKey('import-text'),
            subtitle: '카톡 주문 또는 복사한 표',
            onTap: busy ? null : () => pick(OrderInputSource.text),
          ),
          Item(
            '엑셀 파일',
            key: const ValueKey('import-workbook'),
            subtitle: 'XLSX 파일 선택',
            onTap: busy ? null : () => pick(OrderInputSource.workbook),
          ),
        ],
      ),
      if (!server && !widget.allowPhotos)
        Info(
          widget.onAnalyze == null
              ? '기기 내 사진 인식은 한국어를 지원하는 iOS 16 이상에서 가능해요.'
              : '이 기기에서 사진을 보내려면 AI 분석을 선택하세요.',
        ),
      if (server)
        Item(
          'AI 분석 기록',
          subtitle: '직접 수정하거나 확인한 주문 보기',
          onTap: busy ? null : () => widget.onAnalyze!(null),
        ),
      if (rows.isNotEmpty)
        ActionButton(
          '기기에서 정리한 ${rows.length}건 보기',
          weak: true,
          onPressed: () => setState(() {
            draft.useServer = false;
            choosing = false;
          }),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (!identical(AppScope.of(context).summaryHistory, widget.session)) {
      return const PageFrame(
        title: '주문서',
        children: [Info('계정이 바뀌었어요. 다시 열어 주세요.')],
      );
    }
    final input = choosing || rows.isEmpty;
    final confirmed = rows.where((r) => r['confirmed'] == true).length;
    final flagged = rows
        .where((r) => r['confirmed'] != true && _flagged(r))
        .length;
    final ready = rows.length - confirmed - flagged;
    final visible = [
      for (final (i, r) in rows.indexed)
        if (!onlyFlagged || (r['confirmed'] != true && _flagged(r))) i,
    ];
    final tools = <Widget>[
      if (input) _inputs(),
      if (!input)
        Choices(
          options: ['전체 ${rows.length}', '확인 필요 $flagged'],
          value: onlyFlagged ? '확인 필요 $flagged' : '전체 ${rows.length}',
          onChanged: (v) => setState(
            () => onlyFlagged = v.startsWith('확인 필요') && flagged > 0,
          ),
        ),
      if (!input && progress != null) Info('$progress · $confirmed건 확인'),
      if (input && busy && progress != null) Info(progress!),
      if (notice != null) Info(notice!),
      if (notes.isNotEmpty && (!input || !server))
        Item(
          '읽기 안내 ${notes.length}건',
          subtitle: notes.first,
          onTap: () => openPage(
            context,
            PageFrame(
              title: '읽기 안내',
              children: [for (final n in notes) Info(n)],
            ),
          ),
        ),
    ];
    return PageFrame(
      title: input ? '주문서 가져오기' : '주문 확인',
      trailing: !input && !busy
          ? TdsTextButton(
              size: TdsTextButtonSize.medium,
              onPressed: () => setState(() {
                choosing = true;
                notice = null;
              }),
              child: const Text('추가'),
            )
          : null,
      body: ListView.builder(
        key: ValueKey(input ? 'source-picker' : 'local-orders'),
        controller: scroll,
        itemCount:
            tools.length +
            (input ? 0 : visible.length) +
            (!busy && (!input || (notes.isNotEmpty && !server)) ? 1 : 0),
        itemBuilder: (_, i) {
          if (i < tools.length) return tools[i];
          if (input || i == tools.length + visible.length) {
            return Center(
              child: TdsTextButton(
                size: TdsTextButtonSize.medium,
                onPressed: clear,
                child: const Text('목록 비우기'),
              ),
            );
          }
          final index = visible[i - tools.length], row = rows[index];
          final suggested = row['suggestedUnit'] as String?;
          final isDone = row['confirmed'] == true;
          final attention = !isDone && _flagged(row);
          final state = isDone
              ? '확인함'
              : row['overlap'] == true
              ? '중복 확인'
              : suggested != null
              ? '호수 확인'
              : attention
              ? '보완 필요'
              : '검토 전';
          final name = row['vendor'] ?? '도매처 미확인';
          return Item(
            '${index + 1}. $name · $state',
            key: ValueKey('capture-row-$index'),
            trailing: attention
                ? const StatusBadge('확인 필요', attention: true)
                : null,
            subtitle: [
              _address(row),
              if (suggested != null) '· 수정 후보 $suggested',
              if (row['retailer'] case final String n when n.isNotEmpty) '· $n',
              if (!isDone && row['suggestedRetailer'] is String)
                '· 소매처 후보 ${row["suggestedRetailer"]}',
              '· ${row["source_id"]}',
            ].join(' '),
            onTap: () => edit(index),
          );
        },
      ),
      bottom: !input && (ready > 0 || confirmed > 0)
          ? Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (ready > 0)
                    ActionButton(
                      '일반 주문 $ready건 검토',
                      compact: true,
                      weak: confirmed > 0,
                      onPressed: confirmReady,
                    ),
                  if (ready > 0 && confirmed > 0) const SizedBox(height: 8),
                  if (confirmed > 0)
                    ActionButton(
                      '확인한 $confirmed건 복사',
                      compact: true,
                      onPressed: copy,
                    ),
                ],
              ),
            )
          : null,
      children: const [],
    );
  }
}

typedef _BatchApproval = ({List<Json> orders, bool useTitles});

class _BatchCheck extends StatefulWidget {
  const _BatchCheck(this.batch, this.session);
  final List<Json> batch;
  final SummaryHistory session;
  @override
  State<_BatchCheck> createState() => _BatchCheckState();
}

class _BatchCheckState extends State<_BatchCheck> {
  late final selected = widget.batch.toSet();
  bool useTitles = false;
  @override
  Widget build(BuildContext context) {
    final batch = widget.batch;
    if (!identical(widget.session, AppScope.of(context).summaryHistory)) {
      return const PageFrame(
        title: '일괄 확인',
        children: [Info('계정이 바뀌었어요. 다시 열어 주세요.')],
      );
    }
    return PageFrame(
      title: '일괄 확인',
      body: ListView.builder(
        itemCount: batch.length + 1,
        itemBuilder: (_, i) {
          if (i == 0) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Info(
                  '주소나 상호를 확인해야 하는 주문은 제외했어요. 확인할 주문만 선택하세요. 주문은 전송되지 않아요.',
                ),
                if (batch.any((r) => r['suggestedRetailer'] != null))
                  Item(
                    '소매처 후보도 적용',
                    subtitle: '선택한 주문에만 목록에 표시된 소매처를 넣어요.',
                    leading: TdsCheckbox(
                      key: const ValueKey('batch-retailers'),
                      semanticLabel: '소매처 후보도 적용',
                      checked: useTitles,
                      onChanged: (v) => setState(() => useTitles = v),
                    ),
                  ),
              ],
            );
          }
          final row = batch[i - 1];
          return Item(
            '$i. ${_line(row)}',
            leading: TdsCheckbox(
              semanticLabel: '$i번 주문 선택',
              key: ValueKey('local-batch-$i'),
              checked: selected.contains(row),
              onChanged: (checked) => setState(() {
                if (checked) {
                  selected.add(row);
                } else {
                  selected.remove(row);
                }
              }),
            ),
            subtitle: [
              if (row['suggestedRetailer'] case final String n) '소매처 후보 $n',
              row['source_id'],
              row['location'],
            ].whereType<String>().join(' · '),
          );
        },
      ),
      bottom: ActionButton(
        '${selected.length}건 일괄 확인',
        enabled: selected.isNotEmpty,
        bottom: true,
        onPressed: () => Navigator.of(context).pop<_BatchApproval>((
          orders: batch.where(selected.contains).toList(),
          useTitles: useTitles,
        )),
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
    if (values.entries.any(
      (e) =>
          (e.key != 'retailer' && e.value.isEmpty) ||
          e.value.length > 100 ||
          e.value.contains(RegExp(r'[\x00-\x1f\u2028\u2029]')),
    )) {
      setState(
        () => warning = '시장, 도매처명, 층수, 호수를 채우고 각 칸을 한 줄 100자 이내로 입력해 주세요.',
      );
      return;
    }
    if (RegExp(r'^\d+(?:[.．]|만\s*원|원)$').hasMatch(values['unit']!)) {
      setState(() => warning = '호수를 다시 확인해 주세요.');
      return;
    }
    Navigator.of(context).pop(
      <String, dynamic>{...widget.row, ...values, 'confirmed': true}
        ..remove('suggestedUnit')
        ..remove('suggestedRetailer')
        ..remove('suggestedVendor'),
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
        if (r['confirmed'] != true)
          for (final reason in r['review']) Info(reason['reason']),
        if (r['suggestedVendor'] case final String suggestion)
          Info('도매처명 수정 후보 $suggestion'),
        if (r['rawMarket'] != null || r['rawVendor'] != null)
          Info(
            '읽은 표현  ${[r["rawMarket"], r["rawVendor"]].whereType<String>().join(" · ")}',
          ),
        for (final entry in fields.entries) ...[
          Field(_columns[entry.key]!, controller: entry.value),
          if (entry.key == 'retailer' && r['suggestedRetailer'] is String)
            Item(
              '소매처 후보 ${r["suggestedRetailer"]}',
              key: const ValueKey('accept-retailer'),
              subtitle: '대화 제목이나 첫 줄에서 읽었어요. 눌러서 입력하세요.',
              onTap: () => setState(() {
                entry.value.text = r['suggestedRetailer'];
              }),
            ),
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
