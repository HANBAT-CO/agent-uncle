import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:agent_uncle/core/ui/app_ui.dart';

import 'core/theme/app_theme.dart';
import 'features/order_summary/transformer_photo_transport.dart';
import 'features/order_summary/transformer_review_panel.dart';
import 'local/presentation/common.dart' show PageFrame;

/// 독립 시연 앱 진입점. 운영 로그인과 주문 흐름을 실행하지 않는다.
void main() {
  if (!kDebugMode || kIsWeb) {
    throw UnsupportedError('Transformer 시연은 네이티브 개발 빌드 전용입니다.');
  }
  runApp(const TransformerDemoApp());
}

class TransformerDemoApp extends StatelessWidget {
  const TransformerDemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    const terraEnabled = bool.fromEnvironment(
      'AGENT_UNCLE_TRANSFORMER_TERRA_REVIEW',
    );
    return WidgetsApp(
      color: TdsPalette.white,
      debugShowCheckedModeBanner: false,
      builder: (_, child) =>
          TdsMobileAITProvider(child: AppTheme(child: child!)),
      home: const PageFrame(
        title: '사입삼춘 사진 검토 시연',
        subtitle: '비공개 테스트 · 주문 생성 없음',
        back: false,
        children: [
          TdsText('같은 Tailscale에 접속한 뒤 사진을 선택해 주세요.'),
          if (TransformerPhotoTransport.usesPrivateServer)
            TransformerReviewPanel(
              terraPreview: terraEnabled
                  ? TransformerPhotoTransport.reviewInPrivateTerra
                  : null,
            )
          else
            TdsText('비공개 서버를 설정한 개발 빌드가 필요해요.'),
        ],
      ),
      pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
        settings: settings,
        pageBuilder: (context, _, _) => builder(context),
      ),
    );
  }
}
