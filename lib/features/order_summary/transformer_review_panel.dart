import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';
import 'package:agent_uncle/core/ui/app_ui.dart';
import 'summary_service.dart';
import 'transformer_photo_transport.dart';
import 'transformer_review_export.dart';

Future<XFile?> _pickExport() => openFile(
  acceptedTypeGroups: const [
    XTypeGroup(
      label: 'Transformer 검토 결과',
      extensions: ['json'],
      mimeTypes: ['application/json'],
      uniformTypeIdentifiers: ['public.json'],
    ),
  ],
);

/// Debug-only review; no orders or review history are persisted.
class TransformerReviewPanel extends StatefulWidget {
  const TransformerReviewPanel({
    this.pick = _pickExport,
    this.pickPhotos = pickOrderFiles,
    this.analyze = TransformerPhotoTransport.analyze,
    this.privateServer = TransformerPhotoTransport.usesPrivateServer,
    this.automaticTerra = false,
    this.terraPreview,
    super.key,
  });
  final Future<XFile?> Function() pick;
  final FilePicker pickPhotos;
  final ReviewPhotoAnalyzer analyze;
  final bool privateServer;
  final bool automaticTerra;
  final Future<OrderSummary> Function(List<OrderFile>, String)? terraPreview;

  @override
  State<TransformerReviewPanel> createState() => _TransformerReviewPanelState();
}

class _TransformerReviewPanelState extends State<TransformerReviewPanel> {
  TransformerReviewExport? _result;
  bool _busy = false;
  String? _error;
  List<OrderFile>? _pendingTerraPhotos;
  OrderSummary? _terraResult;
  bool _confirmTerra = false, _terraBusy = false;
  bool _confirmPrivate = false;
  bool get _locked => _busy || _terraBusy;
  int _shown = 20;

  Future<void> _open() async {
    if (_locked) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await widget.pick();
      if (file == null || !mounted) return;
      setState(() {
        _result = null;
        _shown = 20;
        _pendingTerraPhotos = null;
        _terraResult = null;
        _confirmTerra = false;
      });
      final next = await TransformerReviewExport.read(file);
      if (mounted) setState(() => _result = next);
    } catch (_) {
      if (mounted) {
        setState(() {
          _result = null;
          _error = 'Transformer 검토 파일 형식을 확인해 주세요.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reviewPhotos() async {
    if (_locked ||
        (widget.privateServer && !widget.automaticTerra && !_confirmPrivate)) {
      return;
    }
    final photoLimit = widget.privateServer ? 2 : transformerPhotoLimit;
    setState(() {
      _confirmPrivate = false;
      _busy = true;
      _error = null;
    });
    try {
      final picked = await widget.pickPhotos(
        OrderInputSource.photos,
        photoLimit,
        transformerPhotoBytes,
      );
      if (picked.isEmpty || !mounted) return;
      setState(() {
        _result = null;
        _shown = 20;
        _pendingTerraPhotos = null;
        _terraResult = null;
        _confirmTerra = false;
      });
      if (picked.length > photoLimit) {
        throw SummaryFailure('검토 사진은 한 번에 1~$photoLimit장 선택해 주세요.');
      }
      final photos = <OrderFile>[];
      var remaining = transformerPhotoBytes;
      for (final photo in picked) {
        final result = await OrderFile.read(
          photo,
          '${photos.length}',
          remaining,
        );
        if (!mounted) return;
        if (result.error != null || result.bytes == null) {
          throw SummaryFailure(result.error ?? '사진을 읽을 수 없어요.');
        }
        remaining -= result.bytes!.length;
        photos.add(result);
      }
      final next = await widget.analyze(photos);
      if (mounted) {
        setState(() {
          _result = next;
          if (widget.terraPreview != null &&
              photos.length <= 2 &&
              next.terraReceipt != null &&
              next.positions.every((item) => !item.synthetic) &&
              next.positions.map((item) => item.page).toSet().length ==
                  photos.length) {
            if (!widget.automaticTerra) {
              _pendingTerraPhotos = List.unmodifiable(photos);
            }
          }
        });
        if (widget.automaticTerra) {
          final proof = next.terraReceipt;
          final preview = widget.terraPreview;
          if (proof == null ||
              preview == null ||
              next.positions.any((item) => item.synthetic) ||
              next.positions.map((item) => item.page).toSet().length !=
                  photos.length) {
            setState(() => _error = '사진 근거를 확인하지 못해 Terra에 보내지 않았어요.');
            return;
          }
          setState(() => _terraBusy = true);
          final reviewed = await preview(photos, proof);
          if (mounted) setState(() => _terraResult = reviewed);
        }
      }
    } on SummaryFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Transformer 검토를 끝내지 못했어요.');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          if (widget.automaticTerra) _terraBusy = false;
        });
      }
    }
  }

  Future<void> _sendTerra() async {
    final photos = _pendingTerraPhotos;
    final receipt = _result?.terraReceipt;
    final preview = widget.terraPreview;
    if (_locked ||
        !_confirmTerra ||
        photos == null ||
        receipt == null ||
        preview == null) {
      return;
    }
    setState(() {
      // Consume the consent once, even if HTTP or the model fails.
      _pendingTerraPhotos = null;
      _confirmTerra = false;
      _terraBusy = true;
      _error = null;
    });
    try {
      final result = await preview(photos, receipt);
      if (mounted) setState(() => _terraResult = result);
    } on SummaryFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Terra 검토를 끝내지 못했어요.');
    } finally {
      if (mounted) setState(() => _terraBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = _result?.positions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.automaticTerra)
          const TdsText(
            '사진 전체를 비공개 Windows 서버로 보내 분석해요. '
            '검토 위치가 확인되면 사진 전체를 OpenAI Terra에도 보내요. '
            '동의하지 않으면 사진을 보내지 않아요.',
          ),
        TdsTextButton(
          size: TdsTextButtonSize.small,
          onPressed: _locked
              ? null
              : widget.privateServer && !widget.automaticTerra
              ? () => setState(() => _confirmPrivate = true)
              : _reviewPhotos,
          child: Text(
            widget.automaticTerra ? '동의하고 사진 선택' : '사진으로 Transformer 검토',
          ),
        ),
        if (_confirmPrivate) ...[
          const TdsText('선택한 사진을 비공개 Windows 검토 서버로 보내요.'),
          TdsTextButton(
            size: TdsTextButtonSize.small,
            onPressed: _locked ? null : _reviewPhotos,
            child: const Text('확인하고 사진 선택'),
          ),
          TdsTextButton(
            size: TdsTextButtonSize.small,
            onPressed: _locked
                ? null
                : () => setState(() => _confirmPrivate = false),
            child: const Text('사진 선택 취소'),
          ),
        ],
        if (!widget.automaticTerra)
          TdsTextButton(
            size: TdsTextButtonSize.small,
            onPressed: _locked ? null : _open,
            child: const Text('Transformer 검토 결과 열기'),
          ),
        const TdsText('내부 검토 전용 · 주문 생성 및 확정 없음'),
        if (_busy && !_terraBusy) const TdsText('Transformer로 검토하는 중이에요.'),
        if (_terraBusy) const TdsText('Terra로 검토하는 중이에요.'),
        if (_pendingTerraPhotos != null && !_confirmTerra)
          TdsTextButton(
            size: TdsTextButtonSize.small,
            onPressed: _locked
                ? null
                : () => setState(() => _confirmTerra = true),
            child: const Text('Terra 추가 검토'),
          ),
        if (_pendingTerraPhotos != null && _confirmTerra) ...[
          const TdsText(
            TransformerPhotoTransport.demoTerraStub
                ? '연결만 시험해요. 사진을 OpenAI에 전송하지 않아요.'
                : '첨부 사진을 OpenAI Terra에 1회 전송해요. 주문은 만들어지지 않아요.',
          ),
          TdsTextButton(
            size: TdsTextButtonSize.small,
            onPressed: _locked ? null : _sendTerra,
            child: const Text('외부 전송 확인'),
          ),
          TdsTextButton(
            size: TdsTextButtonSize.small,
            onPressed: _locked
                ? null
                : () => setState(() => _confirmTerra = false),
            child: const Text('Terra 검토 취소'),
          ),
        ],
        if (_terraResult case final terra?) ...[
          TdsText(
            '${TransformerPhotoTransport.demoTerraStub ? 'Terra 모의 검토' : 'Terra 검토'} '
            '${terra.rows.length}건 · 주문 확정 없음',
          ),
          for (final row in terra.rows.take(_shown))
            TdsText(
              '${row['market'] ?? '시장 미확인'} · '
              '${row['vendor'] ?? '도매처 미확인'} · '
              '${row['address'] ?? '주소 미확인'}',
              ellipsisAfterLines: 2,
            ),
          if (terra.rows.length > _shown)
            TdsTextButton(
              size: TdsTextButtonSize.small,
              onPressed: () => setState(() => _shown += 20),
              child: const Text('Terra 결과 더 보기'),
            ),
        ],
        if (_error != null) TdsText(_error!),
        if (entries != null) ...[
          TdsText('원문 위치 ${entries.length}건 · 요청 미확인'),
          for (final item in entries.take(_shown)) ...[
            TdsText(
              '원본 순번 ${item.page + 1} · '
              '${item.synthetic ? '합성 검토' : '위치 확인'}',
            ),
            for (final b in item.boxes)
              TdsText('${b.left}, ${b.top} → ${b.right}, ${b.bottom}'),
          ],
          if (entries.length > _shown)
            TdsTextButton(
              size: TdsTextButtonSize.small,
              onPressed: () => setState(() => _shown += 20),
              child: const Text('위치 더 보기'),
            ),
        ],
      ],
    );
  }
}
