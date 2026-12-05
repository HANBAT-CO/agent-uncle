// Simulated authenticated shell for native picker UI tests. No network or account access.
import 'package:agent_uncle/features/auth/data/summary_account.dart';
import 'package:agent_uncle/features/order_summary/summary_app.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:flutter/widgets.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized().ensureSemantics();
  runApp(
    OrderSummaryApp(
      transport: _Offline(),
      account: _FixtureAccount(),
      signOut: () async {},
    ),
  );
}

class _Offline implements SummaryTransport {
  @override
  void cancel() {}
  @override
  Future<Object?> extract(List<OrderFile> files) async =>
      throw const SummaryFailure('기기 선택기 검증용 앱입니다.');
}

class _FixtureAccount implements SummaryAccount {
  @override
  Future<bool> isActive() async => true;
  @override
  Future<AccountProfile> profile() async => (
    displayName: '합성 사용자',
    email: 'fixture@example.invalid',
    providers: ['google'],
  );
  @override
  Future<void> deleteAccount() async =>
      throw UnsupportedError('offline fixture');
  @override
  Future<void> saveDisplayName(String name) async =>
      throw UnsupportedError('offline fixture');
}
