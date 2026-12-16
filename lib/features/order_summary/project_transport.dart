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
      session = (await client.auth.refreshSession()).session;
    }
    return session?.user.id == owner && client.auth.currentUser?.id == owner
        ? session?.accessToken
        : null;
  },
);
