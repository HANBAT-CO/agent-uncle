import 'package:flutter/widgets.dart';

import '../../local/presentation/common.dart';
import 'summary_service.dart';

/// 텍스트를 직접 입력할 때만 열린다. 클립보드는 자동으로 읽지 않는다.
class OrderTextInput extends StatefulWidget {
  const OrderTextInput({required this.server, super.key});
  final bool server;
  @override
  State<OrderTextInput> createState() => _OrderTextInputState();
}

class _OrderTextInputState extends State<OrderTextInput> {
  final controller = TextEditingController();
  String? error;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void submit() {
    final text = controller.text;
    final invalid = OrderFile.fromText(text, 'preview').error;
    if (invalid != null) {
      setState(() => error = invalid);
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: '텍스트 붙여넣기',
    bottom: ActionButton(
      widget.server ? '주문서에 첨부' : '이 기기에서 정리',
      onPressed: submit,
      bottom: true,
    ),
    children: [
      const Info('카톡 주문을 한 줄씩 붙여넣거나 엑셀에서 열 제목과 행을 함께 복사해 주세요.'),
      Field(
        '주문 내용',
        key: const ValueKey('order-text-content'),
        placeholder: '디오트 3층 A15 드루와',
        controller: controller,
        multiline: true,
        error: error,
        onChanged: (_) {
          if (error != null) setState(() => error = null);
        },
      ),
      ValueListenableBuilder(
        valueListenable: controller,
        builder: (_, value, _) => Info(
          '${value.text.length} / $maxOrderTextLength자',
          error: value.text.length > maxOrderTextLength,
        ),
      ),
      Info(
        widget.server
            ? '다음 화면에서 전송을 확인합니다. 계좌번호 등 불필요한 개인정보는 지워 주세요.'
            : '입력한 내용은 서버로 보내지 않아요.',
      ),
    ],
  );
}
