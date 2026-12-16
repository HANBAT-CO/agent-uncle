import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/config/supabase_config.dart';
import 'summary_service.dart';

/// 첨부를 선택한 계정과 전송 직전 계정이 같은 경우에만 토큰을 사용한다.
ProjectSummaryTransport projectSummaryTransport(
  SupabaseClient client,
  String owner,
  Future<void> Function() signOut,
) => ProjectSummaryTransport(
  enableJobs: true,
  project: Uri.parse(SupabaseConfig.url),
  publishableKey: SupabaseConfig.publishableKey,
  onSessionExpired: () async {
    if (client.auth.currentUser?.id == owner) await signOut();
  },
  accessToken: () async {
    var session = client.auth.currentSession;
    if (session == null ||
        session.user.id != owner ||
        session.user.isAnonymous) {
      return null;
    }
    if (session.isExpired) {
      try {
        session = (await client.auth.refreshSession()).session;
      } on AuthException {
        throw const SummaryFailure(
          '로그인 상태를 갱신하지 못해 분석 요청을 보내지 못했어요. 연결이나 로그인 상태를 확인한 뒤 다시 시도해 주세요.',
          authenticationFailed: true,
        );
      }
    }
    return session?.user.id == owner && client.auth.currentUser?.id == owner
        ? session?.accessToken
        : null;
  },
);
