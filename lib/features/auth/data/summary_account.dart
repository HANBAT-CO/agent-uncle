import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../local/data/open_database.dart';
import '../../../remote/remote_store.dart';

typedef AccountProfile = ({
  String displayName,
  String? email,
  List<String> providers,
});

abstract interface class SummaryAccount {
  Future<bool> isActive();
  Future<AccountProfile> profile();
  Future<void> saveDisplayName(String name);
  Future<void> deleteAccount();
}

class ProjectSummaryAccount implements SummaryAccount {
  ProjectSummaryAccount(
    this.client,
    this.owner,
    this.signOut, {
    this.clearDevice = _clearDevice,
  });
  final Future<void> Function(SupabaseClient, String) clearDevice;
  final SupabaseClient client;
  final String owner;
  final Future<void> Function() signOut;

  User get user {
    final user = client.auth.currentUser;
    if (user == null || user.isAnonymous || user.id != owner) {
      throw StateError('로그인이 필요해요.');
    }
    return user;
  }

  @override
  Future<bool> isActive() async {
    final id = user.id;
    final result = await client.rpc('saip_account_active');
    if (user.id != id || result is! bool) throw StateError('계정 상태를 확인할 수 없어요.');
    return result;
  }

  @override
  Future<AccountProfile> profile() async {
    final id = user.id;
    final row = await client
        .from('saip_records')
        .select('nickname:data->>nickname,name:data->>name,label:data->>label')
        .eq('collection', 'accounts')
        .eq('id', id)
        .maybeSingle();
    final current = user;
    final meta = current.userMetadata ?? {};
    final name =
        [
              meta['summary_display_name'],
              row?['nickname'],
              row?['name'],
              row?['label'],
              meta['full_name'],
              meta['name'],
              meta['nickname'],
            ]
            .whereType<String>()
            .map((v) => v.trim())
            .where((v) => v.isNotEmpty)
            .firstOrNull;
    final providers = <String>{
      ...current.identities?.map((id) => id.provider) ?? [],
      ...((current.appMetadata['providers'] as List?) ?? [])
          .whereType<String>(),
    };
    return (
      displayName: name ?? '',
      email: current.email,
      providers: providers.toList()..sort(),
    );
  }

  @override
  Future<void> saveDisplayName(String name) async {
    final value = name.trim();
    if (value.isEmpty || value.runes.length > 40) {
      throw const FormatException('표시 이름을 확인해 주세요.');
    }
    user;
    await client.auth.updateUser(
      UserAttributes(data: {'summary_display_name': value}),
    );
  }

  static Future<void> _clearDevice(SupabaseClient client, String id) async {
    final db = await openLocalDatabase();
    final store = RemoteStore(client, db, liveUpdates: false);
    try {
      await store.initialize();
      await store.clearDeletedAccount(id);
    } finally {
      store.dispose();
    }
  }

  Future<void>? _deletion;
  @override
  Future<void> deleteAccount() =>
      _deletion ??= _delete().whenComplete(() => _deletion = null);
  Future<void> _delete() async {
    final id = user.id;
    final session = client.auth.currentSession;
    if (session == null || session.user.id != id) {
      throw StateError('로그인이 필요해요.');
    }
    final result = await client.functions.invoke(
      'delete-account',
      headers: {'Authorization': 'Bearer ${session.accessToken}'},
      body: {'confirm': true},
    );
    if (result.status != 200 ||
        result.data is! Map ||
        result.data['deleted'] != true) {
      throw StateError('탈퇴 완료를 확인하지 못했어요.');
    }
    try {
      await clearDevice(client, id);
    } finally {
      if (client.auth.currentUser?.id == id) await signOut();
    }
  }
}
