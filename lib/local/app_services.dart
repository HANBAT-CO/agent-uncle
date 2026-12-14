import 'package:flutter/widgets.dart';
import 'package:sembast/sembast.dart';
import 'data/local_attachments.dart';
import 'data/local_session.dart';
import 'data/local_store.dart';
import 'data/local_workspace.dart';
import 'domain/models.dart';
import 'domain/payments.dart';
import '../remote/push_notifications.dart';
import '../features/auth/data/summary_account.dart';
import '../features/order_summary/order_candidate.dart';
import '../features/order_summary/summary_service.dart';

typedef SummaryAccess = ({SummaryTransport transport, SummaryAccount? account});

class AppServices extends ChangeNotifier {
  AppServices({
    required this.session,
    required this.workspace,
    required this.attachments,
    this.push,
    this.summaryFor,
    this.orderPicker = pickOrderFiles,
    PaymentGateway paymentGateway = const UnconnectedPaymentGateway(),
  }) : payments = PaymentService(
         session: session,
         workspace: workspace,
         gateway: paymentGateway,
       ) {
    _owner = session.current?.id;
    session.addListener(_sessionChanged);
    workspace.addListener(notifyListeners);
    push?.addListener(notifyListeners);
    push?.start();
  }
  final SessionRepository session;
  final WorkspaceRepository workspace;
  final AttachmentRepository attachments;
  final PaymentService payments;
  final PushNotifications? push;
  final SummaryAccess Function(String owner)? summaryFor;
  final FilePicker orderPicker;
  String? _owner;
  SummaryHistory _history = SummaryHistory();
  SummaryHistory get summaryHistory => _history;

  void _sessionChanged() {
    final current = session.current;
    if (current?.id != _owner || current?.b('deletionPending') == true) {
      _owner = current?.id;
      _history = SummaryHistory();
    }
    notifyListeners();
  }

  static Future<AppServices> local(Database database) async {
    final store = LocalStore(database);
    await store.initialize();
    final session = LocalSessionRepository(store);
    final workspace = LocalWorkspaceRepository(store, session);
    return AppServices(
      session: session,
      workspace: workspace,
      attachments: LocalAttachmentRepository(store, session, workspace),
    );
  }

  @override
  void dispose() {
    push?.removeListener(notifyListeners);
    push?.dispose();
    session.removeListener(_sessionChanged);
    workspace.removeListener(notifyListeners);
    session.dispose();
    workspace.dispose();
    super.dispose();
  }
}

class AppScope extends InheritedNotifier<AppServices> {
  const AppScope({
    required AppServices services,
    required super.child,
    super.key,
  }) : super(notifier: services);
  static AppServices of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppServices read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
