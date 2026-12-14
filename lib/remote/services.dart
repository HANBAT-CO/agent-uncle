import 'package:sembast/sembast.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../local/app_services.dart';
import '../features/auth/data/summary_account.dart';
import '../features/order_summary/project_transport.dart';
import 'remote_attachments.dart';
import 'remote_session.dart';
import 'remote_store.dart';
import 'remote_workspace.dart';
import 'push_notifications.dart';

Future<AppServices> openRemoteServices(
  SupabaseClient client,
  Database device,
) async {
  final store = RemoteStore(client, device);
  await store.initialize();
  final session = RemoteSessionRepository(store);
  final workspace = RemoteWorkspaceRepository(store);
  await session.initialize();
  return AppServices(
    session: session,
    workspace: workspace,
    attachments: RemoteAttachmentRepository(store),
    summaryFor: (owner) => (
      transport: projectSummaryTransport(client, owner, session.signOut),
      account: ProjectSummaryAccount(
        client,
        owner,
        session.signOut,
        clearDevice: (_, id) => store.clearDeletedAccount(id),
      ),
    ),
    push: PushNotifications(session),
  );
}
