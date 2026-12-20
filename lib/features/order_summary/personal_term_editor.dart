import 'package:flutter/widgets.dart';
import '../../local/presentation/common.dart';
import 'market_catalog.dart';
import 'personal_term_store.dart';
import 'personal_terms.dart';

const _labels = {
  PersonalTermKind.market: '상가',
  PersonalTermKind.vendor: '도매처',
  PersonalTermKind.ignore: '인사말',
};

/// 주문서 편집 자체는 저장하지 않는다. 별도 화면에서 저장한 경우에만 true.
Future<bool> editPersonalTerm(
  BuildContext context,
  PersonalTermStore store, {
  PersonalTermKind kind = PersonalTermKind.market,
  String alias = '',
  String value = '',
  PersonalTerm? replacing,
}) async =>
    await openPage<bool>(
      context,
      _Editor(
        store: store,
        kind: replacing?.kind ?? kind,
        alias: replacing?.alias ?? alias,
        value: replacing?.value ?? value,
        replacing: replacing,
      ),
    ) ??
    false;

class PersonalTermsPage extends StatefulWidget {
  const PersonalTermsPage(this.store, {super.key});
  final PersonalTermStore store;

  @override
  State<PersonalTermsPage> createState() => _PersonalTermsPageState();
}

class _PersonalTermsPageState extends State<PersonalTermsPage> {
  late Future<PersonalTerms> terms = widget.store.load();

  void reload() => setState(() {
    terms = widget.store.load();
  });

  Future<void> edit([PersonalTerm? term]) async {
    final changed = await editPersonalTerm(
      context,
      widget.store,
      replacing: term,
    );
    if (changed && mounted) reload();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: terms,
    builder: (context, snapshot) {
      final rows = snapshot.data?.entries.toList();
      return PageFrame(
        title: '내 주문서 사전',
        children: [
          const Info('이 기기의 내 계정에서만 사용해요. 새로 분석하는 캡처부터 적용돼요.'),
          if (snapshot.hasError)
            ActionButton('사전 다시 불러오기', onPressed: reload)
          else if (rows == null)
            const Info('표현을 불러오고 있어요.')
          else ...[
            ActionButton('표현 추가', onPressed: edit),
            if (rows.isEmpty)
              const Info('예를 들어 ‘디’를 ‘디오트’로 등록할 수 있어요.')
            else
              for (final t in rows)
                Item(
                  t.alias,
                  subtitle: t.kind == PersonalTermKind.ignore
                      ? '인사말로 등록'
                      : '${_labels[t.kind]} · ${t.value}',
                  onTap: () => edit(t),
                ),
          ],
        ],
      );
    },
  );
}

class _Editor extends StatefulWidget {
  const _Editor({
    required this.store,
    required this.kind,
    required this.alias,
    required this.value,
    required this.replacing,
  });
  final PersonalTermStore store;
  final PersonalTermKind kind;
  final String alias, value;
  final PersonalTerm? replacing;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final alias = TextEditingController(text: widget.alias);
  late final value = TextEditingController(text: widget.value);
  late var kind = widget.kind;
  String? error;
  bool saving = false;

  @override
  void dispose() {
    alias.dispose();
    value.dispose();
    super.dispose();
  }

  Future<void> submit({bool delete = false}) async {
    if (saving) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      if (delete) {
        if (!await confirm(
              context,
              '표현을 삭제할까요?',
              '이전에 만든 주문서는 그대로 유지돼요.',
              confirmButton: '삭제',
            ) ||
            !mounted) {
          return;
        }
        await widget.store.remove(widget.replacing!);
      } else {
        final term = PersonalTerm(kind, alias.text, value.text);
        await widget.store.save(term, replacing: widget.replacing);
      }
      if (mounted) Navigator.of(context).pop(true);
    } on FormatException catch (e) {
      error = e.message;
    } catch (_) {
      error = '변경하지 못했어요. 사전을 다시 열어 주세요.';
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMarket = kind == PersonalTermKind.market;
    final markets = isMarket
        ? marketCandidates(value.text.trim().isEmpty ? alias.text : value.text)
        : const <String>[];
    return PageFrame(
      title: widget.replacing == null ? '표현 추가' : '표현 수정',
      children: [
        const Info('저장하면 이 기기의 내 계정에서 모든 거래처에 적용해요.'),
        Choices(
          options: _labels.values.toList(),
          value: _labels[kind]!,
          onChanged: (label) => setState(() {
            if (_labels[kind] == label) return;
            kind = _labels.entries.firstWhere((e) => e.value == label).key;
            value.clear();
            error = null;
          }),
        ),
        Field(
          '캡처에 나온 표현',
          controller: alias,
          placeholder: switch (kind) {
            PersonalTermKind.market => '디',
            PersonalTermKind.vendor => '드롸',
            PersonalTermKind.ignore => '오늘도 잘 부탁드려요',
          },
          onChanged: (_) => setState(() => error = null),
        ),
        if (kind == PersonalTermKind.ignore)
          const Info('도매처 칸이나 인사말 한 줄이 이 표현과 일치할 때 상호에서 제외해요.')
        else ...[
          Field(
            isMarket ? '상가 이름' : '도매처 이름',
            controller: value,
            placeholder: isMarket ? '디오트' : '드루와',
            onChanged: (_) => setState(() => error = null),
          ),
          if (markets.isNotEmpty && !markets.contains(value.text))
            Choices(
              options: markets,
              value: value.text,
              onChanged: (market) => setState(() {
                value.text = market;
                error = null;
              }),
            ),
          if (!isMarket) const Info('대화처럼 보이는 도매처는 두 칸에 같은 이름을 적어도 돼요.'),
        ],
        if (error != null) Info(error!, error: true),
        ActionButton('사전에 저장', enabled: !saving, onPressed: submit),
        if (widget.replacing != null)
          ActionButton(
            '표현 삭제',
            danger: true,
            weak: true,
            enabled: !saving,
            onPressed: () => submit(delete: true),
          ),
      ],
    );
  }
}
