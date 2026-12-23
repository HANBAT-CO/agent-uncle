import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../local/domain/models.dart' show AppFailure;
import '../../local/presentation/common.dart' show openPage;
import 'order_text_input.dart';
import 'summary_service.dart';
import 'summary_style.dart';

Widget _orderDialog({Key? key, required Widget child}) => Dialog(
  key: key,
  backgroundColor: Colors.white,
  surfaceTintColor: Colors.transparent,
  elevation: 0,
  insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
  child: child,
);

class ImportDialog extends StatefulWidget {
  const ImportDialog({
    required this.service,
    required this.pick,
    required this.batch,
    this.initialSource,
    super.key,
  });
  final SummaryTransport service;
  final FilePicker pick;
  final int batch;
  final OrderInputSource? initialSource;
  @override
  State<ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<ImportDialog> {
  final files = <OrderFile>[];
  int nextFile = 0, generation = 0;
  bool picking = false, loading = false, confirming = false;
  String? notice, failedSource;
  bool _jobs = false, _durable = false, _retryable = false;
  int _durableTotal = 0;
  String? _retryJobId;
  List<String> _reviewSources = const [];
  Future<bool>? _jobCapability;
  Animation<double>? _entry;
  VoidCallback? _autoPick;

  @override
  void initState() {
    super.initState();
    final service = widget.service;
    if (service is ProjectSummaryTransport && service.enableJobs) {
      _jobCapability = service.supportsJobs();
      unawaited(
        _jobCapability!.then((enabled) {
          if (mounted) setState(() => _jobs = enabled);
        }),
      );
    }
    final source = widget.initialSource;
    if (source == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _entry = ModalRoute.of(context)?.animation;
      if (_entry == null || _entry!.status == AnimationStatus.completed) {
        pick(source);
        return;
      }
      _entry!.addStatusListener(_entryStatus);
      _autoPick = () => pick(source);
    });
  }

  void _entryStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _entry?.removeStatusListener(_entryStatus);
    final pickNow = _autoPick;
    _autoPick = null;
    if (mounted) pickNow?.call();
  }

  @override
  void dispose() {
    _entry?.removeStatusListener(_entryStatus);
    generation++;
    widget.service.cancel();
    super.dispose();
  }

  Future<void> pick([OrderInputSource? preferred]) async {
    if (picking || loading) return;
    setState(() {
      picking = true;
      notice = null;
    });
    try {
      final remaining = maxFiles - files.length;
      final usedBytes = files.fold(0, (n, f) => n + (f.bytes?.length ?? 0));
      if (remaining <= 0 || usedBytes >= maxBatchBytes) {
        setState(() => notice = '첨부 한도에 도달했어요. 파일을 삭제한 뒤 추가해 주세요.');
        return;
      }
      final source =
          preferred ??
          await showModalBottomSheet<OrderInputSource>(
            context: context,
            builder: (sheet) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    title: const Text('사진 보관함'),
                    subtitle: const Text('사진·텍스트·엑셀 합계 최대 $maxFiles개'),
                    onTap: () => Navigator.pop(sheet, OrderInputSource.photos),
                  ),
                  ListTile(
                    title: const Text('텍스트 붙여넣기'),
                    subtitle: const Text('카톡 대화와 복사한 표'),
                    onTap: () => Navigator.pop(sheet, OrderInputSource.text),
                  ),
                  ListTile(
                    title: const Text('엑셀 파일'),
                    subtitle: const Text('파일에서 XLSX 선택'),
                    onTap: () =>
                        Navigator.pop(sheet, OrderInputSource.workbook),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(sheet),
                    child: const Text('취소'),
                  ),
                ],
              ),
            ),
          );
      if (!mounted || source == null) return;
      if (source == OrderInputSource.text) {
        final text = await openPage<String>(
          context,
          const OrderTextInput(server: true),
        );
        if (!mounted || text == null) return;
        final file = OrderFile.fromText(text, 'b${widget.batch}-${++nextFile}');
        if (file.bytes == null ||
            usedBytes + file.bytes!.length > maxBatchBytes) {
          setState(() => notice = file.error ?? '첨부 합계는 20MB까지예요.');
          return;
        }
        final service = widget.service;
        if (service is ProjectSummaryTransport) service.discardCheckedGroups();
        setState(() => files.add(file));
        return;
      }
      final selected = await widget.pick(
        source,
        remaining,
        maxBatchBytes - usedBytes,
      );
      if (!mounted) return;
      if (files.length + selected.length > maxFiles) {
        setState(() => notice = '파일은 한 번에 $maxFiles개까지 첨부할 수 있어요.');
        return;
      }
      var used = files.fold(0, (n, f) => n + (f.bytes?.length ?? 0));
      final additions = <OrderFile>[];
      for (final file in selected) {
        final read = await OrderFile.read(
          file,
          'b${widget.batch}-${++nextFile}',
          maxBatchBytes - used,
        );
        if (!mounted) return;
        used += read.bytes?.length ?? 0;
        additions.add(read);
      }
      final service = widget.service;
      if (additions.isNotEmpty && service is ProjectSummaryTransport) {
        service.discardCheckedGroups();
      }
      setState(() {
        files.addAll(additions);
      });
    } on AppFailure catch (e) {
      if (mounted) setState(() => notice = e.message);
    } catch (_) {
      if (mounted) setState(() => notice = '파일 선택기를 열 수 없어요. 다시 시도해 주세요.');
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  int _analyzedFiles = 0;

  bool get _groupedAnalysis =>
      widget.service is ProjectSummaryTransport && files.length > 3;

  Duration get _submitTimeout => widget.service is ProjectSummaryTransport
      ? projectSummaryTimeout(files.length)
      : summaryRequestTimeout;

  Future<void> submit() async {
    if (loading || picking || confirming || files.isEmpty) {
      return;
    }
    final invalid = files.where((f) => f.error != null).firstOrNull;
    if (invalid != null) {
      setState(() => notice = '${invalid.error} 해당 파일을 삭제한 뒤 다시 시도해 주세요.');
      return;
    }
    if (widget.service is ProjectSummaryTransport) {
      confirming = true;
      final allowed = await showDialog<bool>(
        context: context,
        useRootNavigator: false,
        builder: (inner) => _orderDialog(
          key: const ValueKey('order-transfer-confirmation'),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'AI 주문서 · 전송 확인',
                    style: type(13, bold: true, color: green),
                  ),
                  const SizedBox(height: 10),
                  Semantics(
                    header: true,
                    child: Text(
                      '주문서를 분석할까요?',
                      style: type(22, bold: true, height: 1.2),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _jobs
                        ? '선택한 사진과 텍스트, 엑셀을 분석하는 동안 서버에 임시 보관하고 OpenAI로 보냅니다. 전송해도 되는 주문서만 선택해 주세요.'
                        : '선택한 사진, 붙여넣은 텍스트와 엑셀의 표시된 셀을 사입삼춘 서버를 통해 OpenAI로 보냅니다. 전송해도 되는 주문서만 선택해 주세요.',
                    style: type(14, color: muted, height: 1.55),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: SummaryButton(
                          '돌아가기',
                          outline: true,
                          onTap: () => Navigator.pop(inner, false),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SummaryButton(
                          '분석 요청',
                          fill: true,
                          onTap: () => Navigator.pop(inner, true),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      confirming = false;
      if (!mounted || allowed != true) return;
    }
    final attempt = ++generation;
    setState(() {
      loading = true;
      notice = null;
      failedSource = null;
      _analyzedFiles = 0;
    });
    try {
      final service = widget.service;
      final attachments = List<OrderFile>.unmodifiable(files);
      if (service is ProjectSummaryTransport &&
          await (_jobCapability ?? Future<bool>.value(false))) {
        if (mounted && generation == attempt) {
          await _runDurable(service, attachments, attempt);
        }
        return;
      }
      if (!mounted || generation != attempt) return;
      final extraction = service is ProjectSummaryTransport
          ? service.extractWithProgress(
              attachments,
              onProgress: (completed) {
                if (mounted && generation == attempt) {
                  setState(() => _analyzedFiles = completed);
                }
              },
            )
          : service.extract(attachments);
      final result = await extraction.timeout(_submitTimeout);
      final summary = await OrderSummary.parse(result, [
        for (final file in files) file.id,
      ]);
      summary.filenames.addEntries(files.map((f) => MapEntry(f.id, f.name)));
      if (mounted && generation == attempt) Navigator.pop(context, summary);
    } on TimeoutException {
      if (mounted && generation == attempt) {
        final service = widget.service;
        if (service is ProjectSummaryTransport) {
          service.stopForDeadline();
        } else {
          service.cancel();
        }
        setState(() {
          loading = false;
          notice = _groupedAnalysis
              ? _analyzedFiles > 0
                    ? '분석 시간이 초과됐어요. 검증한 $_analyzedFiles장은 임시 보관했어요. 같은 첨부로 다시 시도하면 남은 사진부터 처리해요.'
                    : '분석 시간이 초과됐어요. 같은 첨부로 다시 시도해 주세요.'
              : '2분 넘게 응답하지 않았어요. 다시 시도해 주세요.';
        });
      }
    } catch (e) {
      if (mounted && generation == attempt) {
        setState(() {
          loading = false;
          notice = e is SummaryFailure
              ? e.completedFiles > 0
                    ? '${e.message} 검증한 ${e.completedFiles}장은 임시 보관했어요. 첨부를 그대로 두고 다시 시도하면 남은 사진부터 처리해요.'
                    : e.message
              : '주문서를 정리하지 못했어요.';
          failedSource = e is SummaryFailure ? e.source : null;
        });
      }
    }
  }

  Future<void> _runDurable(
    ProjectSummaryTransport service,
    List<OrderFile> inputs,
    int attempt, {
    bool retry = false,
  }) async {
    if (!mounted || attempt != generation) return;
    setState(() {
      loading = _durable = true;
      _retryable = false;
      _reviewSources = const [];
      _durableTotal = inputs.length;
      _analyzedFiles = 0;
      notice = null;
    });
    try {
      final summary = await service.durableSummary(
        inputs,
        retry: retry,
        retryJobId: inputs.isEmpty ? _retryJobId : null,
        onProgress: (done, total) {
          if (mounted && attempt == generation) {
            setState(() {
              _analyzedFiles = done;
              _durableTotal = total;
            });
          }
        },
      );
      if (!mounted || attempt != generation) return;
      summary.filenames.addEntries(inputs.map((f) => MapEntry(f.id, f.name)));
      Navigator.pop(context, summary);
    } catch (e) {
      if (mounted && attempt == generation) {
        setState(() {
          loading = _durable = false;
          _retryable = e is SummaryFailure && e.jobRetryable;
          _retryJobId = e is SummaryFailure ? e.jobId : null;
          _reviewSources = e is SummaryFailure ? e.reviewSources : const [];
          notice = e is SummaryFailure
              ? e.message
              : inputs.isNotEmpty
              ? '분석을 시작하지 못했어요. 첨부를 그대로 두고 다시 시도해 주세요.'
              : '이전 분석을 불러오지 못했어요. 다시 시도해 주세요.';
        });
      }
    }
  }

  void _resumeDurable({bool retry = false}) {
    final service = widget.service;
    if (service is ProjectSummaryTransport && !loading) {
      unawaited(_runDurable(service, const [], ++generation, retry: retry));
    }
  }

  void close() {
    generation++;
    widget.service.cancel();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => _orderDialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360, maxHeight: 470),
      child: SizedBox(
        width: 360,
        height: 470,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: loading ? _waiting() : _form(),
        ),
      ),
    ),
  );

  Widget _waiting() => Column(
    children: [
      Expanded(
        child: Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset(
                  'assets/images/summary_loading.png',
                  width: 92,
                  height: 97,
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.medium,
                ),
                const SizedBox(height: 16),
                Semantics(
                  liveRegion: true,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const ExcludeSemantics(
                        child: SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(
                            key: ValueKey('order-analysis-spinner'),
                            strokeWidth: 2,
                            color: green,
                          ),
                        ),
                      ),
                      Text(
                        'AI 주문서 · 분석 중',
                        style: type(13, bold: true, color: green),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text('잠시만 기다려주세요', style: type(20, bold: true, height: 1.2)),
                const SizedBox(height: 14),
                Text(
                  _durable
                      ? '검증 완료 $_analyzedFiles/$_durableTotal장. 화면을 닫아도 서버에서 계속 진행해요.'
                      : _groupedAnalysis
                      ? '${files.length}개 첨부를 나눠 분석하고 있어요.\n검증 완료 $_analyzedFiles/${files.length}장. 모든 결과를 받은 뒤 보여드려요.'
                      : '사입삼춘이 장끼를 정리중이에요.\n(최대 2분 10초 소요)',
                  style: type(14, color: muted),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      SizedBox(
        width: double.infinity,
        child: SummaryButton(
          _durable ? '닫고 나중에 보기' : '취소',
          outline: true,
          onTap: close,
        ),
      ),
    ],
  );

  Widget _form() => Column(
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              'AI 주문서  /  원본 첨부',
              style: type(13, bold: true, color: green),
            ),
          ),
          Semantics(
            button: true,
            label: '닫기',
            child: InkWell(onTap: close, child: artwork('import_close')),
          ),
        ],
      ),
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerLeft,
        child: Text('사입 주문서 가져오기', style: type(23, bold: true, height: 1.2)),
      ),
      const SizedBox(height: 6),
      Align(
        alignment: Alignment.centerLeft,
        child: Text(
          files.isEmpty
              ? '사진·텍스트·엑셀을 합쳐 최대 $maxFiles개까지 첨부해 주세요.'
              : '첨부 ${files.length}개 · 분석 전에 원본을 확인해 주세요.',
          style: type(14, color: muted),
        ),
      ),
      const SizedBox(height: 18),
      Expanded(
        child: SizedBox(
          width: double.infinity,
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              if (_jobs && (_retryable || _reviewSources.isEmpty))
                SummaryButton(
                  _retryable
                      ? _reviewSources.isEmpty
                            ? '미완료 묶음 다시 분석'
                            : '미확인 파일 다시 분석'
                      : '이전 분석 이어보기',
                  outline: true,
                  onTap: () => _resumeDurable(retry: _retryable),
                ),
              if (_reviewSources.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('원본에서 확인할 파일', style: type(14, bold: true)),
                for (final label in _reviewSources)
                  Text(label, style: type(14, color: muted)),
                if (!_retryable)
                  Text(
                    '자동 분석이 끝났어요. 위 원본은 직접 확인해 주세요.',
                    style: type(13, color: muted),
                  ),
                const SizedBox(height: 8),
              ],
              if (files.isEmpty) ...[
                Center(
                  child: Semantics(
                    label: '캡처본이나 엑셀 파일 첨부',
                    button: true,
                    child: InkWell(
                      onTap: picking ? null : pick,
                      borderRadius: BorderRadius.circular(12),
                      child: CustomPaint(
                        key: const ValueKey('order-upload-outline'),
                        painter: const _DashedOutline(),
                        child: SizedBox.square(
                          dimension: 200,
                          child: Center(child: artwork('import_plus')),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '눌러서 사진·텍스트·엑셀 추가',
                  textAlign: TextAlign.center,
                  style: type(12, color: muted),
                ),
              ] else
                for (final file in files)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _fileRow(file),
                  ),
            ],
          ),
        ),
      ),
      if (notice != null)
        Semantics(
          liveRegion: true,
          child: Text(
            notice!,
            style: type(12, color: failureRed),
            textAlign: TextAlign.center,
          ),
        ),
      if (files.isNotEmpty)
        SizedBox(
          height: 48,
          child: TextButton(
            onPressed: picking ? null : pick,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                artwork('import_plus'),
                const SizedBox(width: 8),
                Text('파일 더 추가하기', style: type(16, color: muted)),
              ],
            ),
          ),
        ),
      Row(
        children: [
          Expanded(child: SummaryButton('취소', outline: true, onTap: close)),
          const SizedBox(width: 10),
          Expanded(
            child: SummaryButton(
              '추가 완료',
              fill: true,
              onTap: picking || !files.any((f) => f.error == null)
                  ? null
                  : submit,
            ),
          ),
        ],
      ),
      if (files.isEmpty) const SizedBox(height: 3),
    ],
  );

  Widget _fileRow(OrderFile file) {
    final invalid = file.error != null || failedSource == file.id;
    return Container(
      height: invalid ? 50 : 48,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: invalid ? const Color(0xFFF1E9E4) : paper,
        borderRadius: BorderRadius.circular(12),
        border: invalid ? Border.all(color: failureRed) : null,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${invalid ? "(업로드 실패)" : ""}${file.name}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: type(16, color: invalid ? failureRed : ink),
            ),
          ),
          Semantics(
            button: true,
            label: '${file.name} 삭제',
            child: InkWell(
              key: ValueKey('remove-${file.id}'),
              onTap: () => setState(() {
                files.remove(file);
                final service = widget.service;
                if (service is ProjectSummaryTransport) {
                  service.discardCheckedGroups();
                }
                failedSource = null;
                notice = files.where((f) => f.error != null).firstOrNull?.error;
              }),
              child: artwork(invalid ? 'file_remove_error' : 'file_remove'),
            ),
          ),
        ],
      ),
    );
  }
}

class _DashedOutline extends CustomPainter {
  const _DashedOutline();
  @override
  void paint(Canvas canvas, Size size) {
    final line = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(.5),
          const Radius.circular(12),
        ),
      );
    final pen = Paint()
      ..color = const Color(0xFFBDBDBD)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final path in line.computeMetrics()) {
      for (double start = 0; start < path.length; start += 12) {
        canvas.drawPath(
          path.extractPath(start, math.min(start + 6, path.length)),
          pen,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_DashedOutline oldDelegate) => false;
}
