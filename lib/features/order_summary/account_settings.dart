import 'package:flutter/material.dart';
import '../../core/app_release.dart';
import '../../core/legal/legal_documents.dart';
import '../auth/data/summary_account.dart';

class AccountSettingsPage extends StatefulWidget {
  const AccountSettingsPage({
    required this.account,
    required this.signOut,
    super.key,
  });
  final SummaryAccount account;
  final Future<void> Function() signOut;
  @override
  State<AccountSettingsPage> createState() => _AccountSettingsState();
}

class _AccountSettingsState extends State<AccountSettingsPage> {
  late final release = readInstalledAppRelease();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('내 설정')),
    body: SafeArea(
      child: ListView(
        children: [
          ListTile(
            title: const Text('계정 및 프로필'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => _ProfilePage(widget.account),
              ),
            ),
          ),
          for (final doc in LegalDocument.values)
            ListTile(
              title: Text(doc.title),
              trailing: const Icon(Icons.open_in_new),
              onTap: () async {
                try {
                  if (await doc.open()) return;
                } catch (_) {}
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('문서를 열 수 없어요. 다시 시도해 주세요.')),
                  );
                }
              },
            ),
          FutureBuilder<InstalledAppRelease?>(
            future: release,
            builder: (_, state) => state.data == null
                ? const SizedBox.shrink()
                : ListTile(
                    title: const Text('앱 버전'),
                    trailing: Text(
                      '${state.data!.version} (${state.data!.buildNumber})',
                    ),
                  ),
          ),
          const Divider(),
          ListTile(
            title: const Text('로그아웃'),
            onTap: () => signOutAccount(context, widget.signOut),
          ),
          ListTile(
            title: const Text('회원 탈퇴'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => AccountDeletionScreen(
                  account: widget.account,
                  signOut: widget.signOut,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

Future<void> signOutAccount(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('로그아웃할 수 없어요. 다시 시도해 주세요.')));
    }
  }
}

class _ProfilePage extends StatefulWidget {
  const _ProfilePage(this.account);
  final SummaryAccount account;
  @override
  State<_ProfilePage> createState() => _ProfileState();
}

class _ProfileState extends State<_ProfilePage> {
  late Future<AccountProfile> profile = widget.account.profile();
  Future<void> edit(String initial) async {
    var value = initial;
    final name = await showDialog<String>(
      context: context,
      useRootNavigator: false,
      builder: (dialog) => AlertDialog(
        title: const Text('앱 표시 이름'),
        content: TextFormField(
          initialValue: initial,
          maxLength: 40,
          autofocus: true,
          onChanged: (v) => value = v,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () {
              if (value.trim().isNotEmpty) Navigator.pop(dialog, value.trim());
            },
            child: const Text('저장'),
          ),
        ],
      ),
    );
    if (name == null || !mounted) return;
    try {
      await widget.account.saveDisplayName(name);
      if (mounted) {
        setState(() {
          profile = widget.account.profile();
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('표시 이름을 저장하지 못했어요. 다시 시도해 주세요.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('계정 및 프로필')),
    body: SafeArea(
      child: FutureBuilder<AccountProfile>(
        future: profile,
        builder: (_, state) {
          if (state.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() {
                  profile = widget.account.profile();
                }),
                child: const Text('프로필 다시 불러오기'),
              ),
            );
          }
          final p = state.data;
          if (p == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final providers = p.providers.map(
            (v) => switch (v) {
              'google' => 'Google',
              'kakao' => '카카오',
              _ => v,
            },
          );
          return ListView(
            children: [
              ListTile(
                title: const Text('앱 표시 이름'),
                subtitle: Text(p.displayName.isEmpty ? '미등록' : p.displayName),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => edit(p.displayName),
              ),
              ListTile(
                title: const Text('이메일'),
                subtitle: Text(p.email ?? '미등록'),
              ),
              ListTile(
                title: const Text('로그인 방식'),
                subtitle: Text(
                  providers.isEmpty ? '확인할 수 없어요' : providers.join(' · '),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

class AccountDeletionScreen extends StatefulWidget {
  const AccountDeletionScreen({
    required this.account,
    required this.signOut,
    this.pending = false,
    super.key,
  });
  final SummaryAccount account;
  final Future<void> Function() signOut;
  final bool pending;
  @override
  State<AccountDeletionScreen> createState() => _AccountDeletionState();
}

class _AccountDeletionState extends State<AccountDeletionScreen> {
  bool agreed = false, busy = false;
  late bool pending = widget.pending;
  String? error;
  Future<void> submit() async {
    if (busy || (!pending && !agreed)) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        useRootNavigator: false,
        builder: (dialog) => AlertDialog(
          title: const Text('정말 탈퇴할까요?'),
          content: const Text('계정 이용이 중단되고 삭제된 정보는 복구할 수 없어요.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('돌아가기'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('탈퇴 확인'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await widget.account.deleteAccount();
    } catch (_) {
      var deleting = pending;
      try {
        deleting = !await widget.account.isActive();
      } catch (_) {}
      if (mounted) {
        if (deleting && !pending) {
          context
              .findAncestorStateOfType<_AccountAccessState>()
              ?.markDeletionPending();
        }
        setState(() {
          pending = deleting;
          error = '탈퇴 완료를 확인하지 못했어요. 다시 시도해 주세요.';
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy && !pending,
    child: Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !pending && !busy,
        title: const Text('회원 탈퇴'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              pending ? '탈퇴 처리가 진행 중이에요' : '탈퇴 전에 확인해 주세요',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            const Text(
              '계정·프로필과 개인 초안, 업로드한 사진·서류를 삭제해요. 상대방과 공유한 거래 기록이나 이미 내려받은 사본은 남을 수 있어요. 진행 중인 거래가 있으면 먼저 거래처와 확인해 주세요.',
            ),
            const SizedBox(height: 12),
            const Text('Google·카카오 계정은 유지돼요. 다시 가입해도 삭제된 정보는 복원되지 않아요.'),
            if (!pending)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('삭제 범위와 복구 불가 안내를 확인했어요.'),
                value: agreed,
                onChanged: busy
                    ? null
                    : (v) => setState(() => agreed = v ?? false),
              ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            FilledButton(
              onPressed: !busy && (agreed || pending) ? submit : null,
              child: Text(pending ? '탈퇴 다시 시도' : '회원 탈퇴하기'),
            ),
            if (pending)
              TextButton(
                onPressed: busy
                    ? null
                    : () => signOutAccount(context, widget.signOut),
                child: const Text('로그아웃'),
              ),
          ],
        ),
      ),
    ),
  );
}

// A pending deletion can be resumed after the app restarts.
class AccountAccess extends StatefulWidget {
  const AccountAccess({
    required this.account,
    required this.signOut,
    required this.child,
    super.key,
  });
  final SummaryAccount account;
  final Widget child;
  final Future<void> Function() signOut;
  @override
  State<AccountAccess> createState() => _AccountAccessState();
}

class _AccountAccessState extends State<AccountAccess> {
  late Future<bool> active = widget.account.isActive();
  void markDeletionPending() => setState(() {
    active = Future.value(false);
  });
  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: active,
    builder: (_, state) {
      if (state.data == true) return widget.child;
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        home: state.data == false
            ? AccountDeletionScreen(
                account: widget.account,
                signOut: widget.signOut,
                pending: true,
              )
            : Scaffold(
                body: Center(
                  child: state.hasError
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              onPressed: () => setState(() {
                                active = widget.account.isActive();
                              }),
                              child: const Text('계정 상태 다시 확인'),
                            ),
                            Builder(
                              builder: (inner) => TextButton(
                                onPressed: () =>
                                    signOutAccount(inner, widget.signOut),
                                child: const Text('로그아웃'),
                              ),
                            ),
                          ],
                        )
                      : const CircularProgressIndicator(),
                ),
              ),
      );
    },
  );
}
