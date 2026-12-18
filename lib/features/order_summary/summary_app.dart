import 'package:flutter/material.dart';
import 'package:agent_uncle/core/ui/app_ui.dart';
import '../../local/presentation/common.dart' show ActionButton;
import '../auth/data/summary_account.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'account_settings.dart';
import 'import_dialog.dart';
import 'order_candidate.dart';
import 'summary_batch.dart';
import 'summary_service.dart';
import 'summary_style.dart';
import 'transformer_photo_transport.dart';
import 'transformer_review_panel.dart';

class OrderSummaryApp extends StatelessWidget {
  const OrderSummaryApp({
    required this.transport,
    this.picker = pickOrderFiles,
    this.signOut,
    this.account,
    this.history,
    this.onClose,
    this.onProfile,
    this.onReview,
    super.key,
  });
  final SummaryHistory? history;
  final VoidCallback? onClose;
  final VoidCallback? onProfile;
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
    this.onReview,
  });
  final SummaryHistory? history;
  final VoidCallback? onClose;
  final VoidCallback? onProfile;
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
  bool get releasePilot =>
      !kIsWeb &&
      TransformerPhotoTransport.releasePilot &&
      service is ProjectSummaryTransport;
  Future<OrderSummary> Function(List<OrderFile>, String)? get terraPreview {
    if (const bool.fromEnvironment('AGENT_UNCLE_TRANSFORMER_TERRA_REVIEW') &&
        TransformerPhotoTransport.usesPrivateServer) {
      return TransformerPhotoTransport.reviewInPrivateTerra;
    }
    final transport = service;
    return const bool.fromEnvironment('AGENT_UNCLE_TRANSFORMER_TERRA_REVIEW') &&
            transport is ProjectSummaryTransport
        ? transport.extractTerraReview
        : null;
  }

  late final history = widget.history ?? SummaryHistory();
  DateTime day = DateUtils.dateOnly(DateTime.now());
  final closedMarkets = <String>{};
  final expandedVendors = <({String market, String vendor, String address})>{};
  bool showing = false;
  SummaryBatch? latest;
  DateTime? batchDay;
  bool get processing => latest?.pending ?? false;

  @override
  void dispose() {
    latest?.stop();
    history.progressLabel = null;
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !releasePilot) open();
    });
  }

  Future<void> open() async {
    if (showing || processing) return;
    showing = true;
    final submittedDay = day;
    final id = ++history.batch;
    final batch = await showDialog<SummaryBatch>(
      context: context,
      useRootNavigator: false,
      barrierDismissible: false,
      builder: (_) =>
          ImportDialog(service: service, pick: widget.picker, batch: id),
    );
    if (!mounted) {
      batch?.stop();
      return;
    }
    showing = false;
    if (batch == null) return;
    latest = batch;
    batchDay = submittedDay;
    _publish(batch, addResult: true);
    if (batch.pending) {
      await _continue(batch);
    } else if (batch.rows > 0) {
      // 단일 요청은 기존처럼 바로 검토한다. 분할 요청은 화면을 강제로 옮기지 않는다.
      widget.onReview?.call(batch.results);
    }
  }

  void _publish(SummaryBatch batch, {bool addResult = false}) {
    setState(() {
      if (addResult) {
        (history.results[batchDay!] ??= []).add(batch.results.last);
        history.updatedAt[batchDay!] = DateTime.now();
      }
      history.progressLabel = batch.error != null
          ? '${batch.status} · 요약 화면에서 다시 시도할 수 있어요.'
          : batch.pending
          ? batch.status
          : null;
    });
    history.refreshReview();
  }

  Future<void> _continue(SummaryBatch batch) async {
    while (mounted && batch == latest && batch.pending) {
      final next = batch.next();
      if (history.progressLabel != batch.status) _publish(batch);
      await next;
      if (!mounted || batch != latest || batch.stopped) return;
      _publish(batch, addResult: batch.error == null);
      if (batch.error != null) return;
    }
  }

  void _stop(SummaryBatch batch) {
    batch.stop();
    _publish(batch);
  }

  void changeDay(DateTime next) => setState(() {
    day = DateUtils.dateOnly(next);
    closedMarkets.clear();
    expandedVendors.clear();
  });
  @override
  Widget build(BuildContext context) {
    final daily = history.results[day] ?? [];
    final batch = latest;
    final here = batchDay == day;
    final showProgress =
        batch != null && batch.total > 1 && (here || processing);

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
                  if (widget.onClose != null)
                    TdsTextButton(
                      size: TdsTextButtonSize.small,
                      onPressed: widget.onClose,
                      child: const Text('돌아가기'),
                    )
                  else
                    Image.asset(
                      'assets/images/summary_brand.png',
                      width: 40,
                      height: 25,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.medium,
                    ),
                  if (widget.onProfile != null)
                    TdsTextButton(
                      size: TdsTextButtonSize.small,
                      onPressed: widget.onProfile,
                      child: const Text('내 정보'),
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
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 30),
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
                  if (showProgress)
                    _BatchProgress(
                      batch: batch,
                      onRetry: () {
                        if (batch.error != null) _continue(batch);
                      },
                      onStop: () => _stop(batch),
                      onReview:
                          here &&
                              widget.onReview != null &&
                              (processing ? batch.rows > 0 : groups.isNotEmpty)
                          ? () => widget.onReview!(
                              processing ? batch.results : daily,
                            )
                          : null,
                      onReturn: here ? null : () => changeDay(batchDay!),
                    )
                  else
                    const SizedBox(height: 28),
                  SizedBox(
                    height:
                        (MediaQuery.sizeOf(context).height -
                                381 -
                                (showProgress ? 76 : 0))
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
                                    child: Text(
                                      '${entry.key}  ${entry.value.values.fold<int>(0, (n, items) => n + items.length)}건',
                                      style: type(16),
                                    ),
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
                                color: Colors.white,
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
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 20,
                                          vertical: 12,
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                '${v.key.vendor}${v.key.address.isEmpty ? '' : ' · ${v.key.address}'} (${v.value.length})',
                                                style: type(16, bold: true),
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
                                    if (expandedVendors.contains(v.key))
                                      for (final row in v.value)
                                        _ResultLine(
                                          row: row,
                                          source: daily
                                              .firstWhere(
                                                (s) => s.rows.contains(row),
                                              )
                                              .sourceLabel(row['source_id']),
                                        ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],
                          const SizedBox(height: 10),
                        ],
                        if (daily.isNotEmpty &&
                            groups.isEmpty &&
                            !(here && processing))
                          Text('확인된 도매처가 없어요.', style: type(16)),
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
                  if (releasePilot)
                    TransformerReviewPanel(
                      pickPhotos: widget.picker,
                      privateServer: true,
                      automaticTerra: true,
                      analyze: (photos) =>
                          TransformerPhotoTransport.analyzeReleasePilot(
                            photos,
                            (service as ProjectSummaryTransport).accessToken,
                          ),
                      terraPreview: (photos, receipt) =>
                          TransformerPhotoTransport.reviewReleasePilot(
                            photos,
                            receipt,
                            (service as ProjectSummaryTransport).accessToken,
                          ),
                    )
                  else if (kDebugMode &&
                      !kIsWeb &&
                      const bool.fromEnvironment(
                        'AGENT_UNCLE_TRANSFORMER_REVIEW',
                      ))
                    TransformerReviewPanel(
                      pickPhotos: widget.picker,
                      terraPreview: terraPreview,
                    ),
                  if (widget.onReview != null &&
                      groups.isNotEmpty &&
                      !showProgress)
                    ActionButton(
                      '사입 요청 검토',
                      onPressed: () => widget.onReview!(daily),
                    ),
                  if (!releasePilot && !processing)
                    SummaryButton(
                      daily.isEmpty ? '사입 주문서 가져오기' : '추가하기',
                      icon: artwork('result_add'),
                      fill: true,
                      onTap: open,
                    ),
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

class _ResultLine extends StatelessWidget {
  const _ResultLine({required this.row, required this.source});
  final Json row;
  final String source;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$source · ${row['location']} · 원본 대조 전',
            style: type(12, color: muted),
          ),
          for (final issue in row['review'])
            Text(
              '${OrderCandidate.labels[issue['field']]} 확인 필요 · ${issue['reason']}',
              style: type(12, color: failureRed),
            ),
        ],
      ),
    );
  }
}

class _BatchProgress extends StatelessWidget {
  const _BatchProgress({
    required this.batch,
    required this.onRetry,
    required this.onStop,
    this.onReview,
    this.onReturn,
  });
  final SummaryBatch batch;
  final VoidCallback onRetry, onStop;
  final VoidCallback? onReview, onReturn;

  @override
  Widget build(BuildContext context) {
    final error = batch.error;
    return Container(
      margin: const EdgeInsets.only(top: 14, bottom: 18),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              batch.status,
              style: type(
                14,
                bold: true,
                color: error == null ? green : failureRed,
              ),
            ),
          ),
          const SizedBox(height: 10),
          TdsProgressBar(
            progress: batch.completed / batch.total,
            color: error == null ? green : failureRed,
            semanticLabel: '파일 분석 진행률',
          ),
          if (error != null) ...[
            const SizedBox(height: 10),
            Text(
              batch.failedNames,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: type(13, bold: true),
            ),
            Text(error.message, style: type(13, color: failureRed)),
            Text('다시 시도하면 완료한 파일은 빼고 이어서 분석해요.', style: type(12, color: muted)),
          ],
          if (onReturn != null || onReview != null) const SizedBox(height: 12),
          if (onReturn != null)
            SummaryButton('분석 중인 날짜로 돌아가기', onTap: onReturn)
          else if (onReview != null)
            SummaryButton(
              batch.pending ? '완료된 주문 먼저 검토' : '사입 요청 검토',
              fill: true,
              onTap: onReview,
            ),
          if (batch.pending)
            Row(
              children: [
                if (error != null)
                  Expanded(child: SummaryButton('다시 시도', onTap: onRetry)),
                Expanded(child: SummaryButton('남은 분석 중단', onTap: onStop)),
              ],
            ),
          if (batch.stopped) ...[
            const SizedBox(height: 8),
            Text('완료된 결과는 그대로 남아 있어요.', style: type(13, color: muted)),
          ],
        ],
      ),
    );
  }
}
