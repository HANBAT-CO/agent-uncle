import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:agent_uncle/core/ui/app_ui.dart' show TdsCheckbox;
import '../../local/domain/models.dart' show AppFailure;
import 'summary_batch.dart';
import 'summary_service.dart';
import 'summary_style.dart';

class ImportDialog extends StatefulWidget {
  const ImportDialog({
    required this.service,
    required this.pick,
    required this.batch,
    super.key,
  });
  final SummaryTransport service;
  final FilePicker pick;
  final int batch;
  @override
  State<ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<ImportDialog> {
  final files = <OrderFile>[];
  int nextFile = 0;
  bool together = false;
  SummaryBatch? running;
  int get groupCount =>
      SummaryBatch.groupCount(files.length, together: together);
  bool picking = false, loading = false, confirming = false;
  String? notice, failedSource;
  @override
  void dispose() {
    running?.stop();
    super.dispose();
  }

  Future<void> pick() async {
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
      final source = await showModalBottomSheet<OrderInputSource>(
        context: context,
        builder: (sheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('사진 보관함'),
                subtitle: const Text('카톡 캡처 · 사진 여러 장'),
                onTap: () => Navigator.pop(sheet, OrderInputSource.photos),
              ),
              ListTile(
                title: const Text('엑셀 파일'),
                subtitle: const Text('파일에서 XLSX 선택'),
                onTap: () => Navigator.pop(sheet, OrderInputSource.workbook),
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
      final selected = await widget.pick(
        source,
        remaining,
        maxBatchBytes - usedBytes,
      );
      if (!mounted) return;
      if (files.length + selected.length > maxFiles) {
        setState(() => notice = '파일은 한 번에 20개까지 첨부할 수 있어요.');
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
      final splitNotice = groupCount == 1
          ? ''
          : '\n\n선택한 순서대로 $groupCount개 묶음으로 나눠 보내요. 분석 횟수는 $groupCount회 사용하고, 먼저 끝난 결과부터 볼 수 있어요.';
      final allowed = await showDialog<bool>(
        context: context,
        useRootNavigator: false,
        builder: (inner) => AlertDialog(
          title: const Text('주문서를 분석할까요?'),
          content: Text(
            '선택한 사진과 엑셀의 표시된 셀을 사입삼춘 서버를 통해 OpenAI로 보냅니다. 전송해도 되는 주문서만 선택해 주세요.$splitNotice',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(inner, false),
              child: const Text('돌아가기'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(inner, true),
              child: const Text('분석 요청'),
            ),
          ],
        ),
      );
      confirming = false;
      if (!mounted || allowed != true) return;
    }
    final batch = SummaryBatch(widget.service, files, together: together);
    setState(() {
      running = batch;
      loading = true;
      notice = null;
      failedSource = null;
    });
    await batch.next();
    if (!mounted || batch.stopped) return;
    running = null;
    if (batch.error != null) {
      setState(() {
        loading = false;
        notice = batch.error!.message;
        failedSource = batch.error!.source;
      });
      return;
    }
    // 나머지 묶음은 결과 화면이 소유한다. 이 창을 닫을 때 취소하지 않는다.
    Navigator.pop(context, batch);
  }

  void close() {
    running?.stop();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 296, maxHeight: 440),
      child: SizedBox(
        width: 296,
        height: 440,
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
                const SizedBox(height: 20),
                Text('잠시만 기다려주세요', style: type(20, bold: true, height: 1.2)),
                const SizedBox(height: 2),
                Text(
                  groupCount == 1
                      ? '도매처와 주소를 정리하고 있어요.'
                      : '첫 번째 묶음을 분석하고 있어요.\n끝나는 대로 먼저 보여드릴게요. (1/$groupCount)',
                  style: type(14, color: muted),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      SummaryButton('취소', onTap: close),
    ],
  );

  Widget _form() => Column(
    children: [
      Align(
        alignment: Alignment.centerRight,
        child: Semantics(
          button: true,
          label: '닫기',
          child: InkWell(onTap: close, child: artwork('import_close')),
        ),
      ),
      const SizedBox(height: 12),
      Text(
        '사입 주문서 가져오기',
        textAlign: TextAlign.center,
        style: type(20, bold: true, height: 1.2),
      ),
      const SizedBox(height: 2),
      Text(
        '카톡 캡처·엑셀 올리면 도매처별로 자동 정리',
        textAlign: TextAlign.center,
        style: type(14, color: muted),
      ),
      const SizedBox(height: 20),
      Expanded(
        child: SizedBox(
          width: 242,
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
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
                  '눌러서 캡처본이나 엑셀 파일 첨부',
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
      if (files.length > 1)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: TdsCheckbox(
            checked: together,
            onChanged: (value) => setState(() => together = value),
            child: Text('이어지는 자료라 한 번에 분석', style: type(13)),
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
          Expanded(child: SummaryButton('취소', onTap: close)),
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
        color: invalid ? const Color(0xFFF0E8E4) : paper,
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
