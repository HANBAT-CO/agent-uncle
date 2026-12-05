import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/config/supabase_config.dart';
import '../auth/data/supabase_auth_repository.dart';
import '../auth/data/summary_account.dart';
import 'account_settings.dart';
import 'summary_app.dart';
import 'summary_service.dart';
import 'summary_style.dart';

class SummarySessionApp extends StatefulWidget {
  const SummarySessionApp({super.key});
  @override
  State<SummarySessionApp> createState() => _SummarySessionAppState();
}

class _SummarySessionAppState extends State<SummarySessionApp> {
  late Future<Supabase> ready = connect();
  Future<Supabase> connect() => Supabase.initialize(
    url: SupabaseConfig.url,
    publishableKey: SupabaseConfig.publishableKey,
    debug: false,
  );
  @override
  Widget build(BuildContext context) => FutureBuilder<Supabase>(
    future: ready,
    builder: (context, state) {
      final client = state.data?.client;
      if (client == null) {
        return _frame(
          Center(
            child: state.hasError
                ? TextButton(
                    onPressed: () => setState(() {
                      ready = connect();
                    }),
                    child: const Text('로그인 연결 다시 시도'),
                  )
                : const CircularProgressIndicator(),
          ),
        );
      }
      final auth = SupabaseAuthRepository(client);
      return StreamBuilder<AuthState>(
        stream: client.auth.onAuthStateChange,
        builder: (context, snapshot) {
          final user = client.auth.currentUser;
          if (user == null || user.isAnonymous) {
            return _frame(
              SummarySignIn(
                google: auth.signInWithGoogle,
                kakao: auth.signInWithKakao,
              ),
            );
          }
          final userId = user.id;
          final account = ProjectSummaryAccount(client, userId, auth.signOut);
          return AccountAccess(
            key: ValueKey(userId),
            account: account,
            signOut: auth.signOut,
            child: OrderSummaryApp(
              account: account,
              signOut: auth.signOut,
              transport: ProjectSummaryTransport(
                project: Uri.parse(SupabaseConfig.url),
                publishableKey: SupabaseConfig.publishableKey,
                onSessionExpired: auth.signOut,
                accessToken: () async {
                  var session = client.auth.currentSession;
                  if (session == null || session.user.id != userId) return null;
                  if (session.isExpired) {
                    session = (await client.auth.refreshSession()).session;
                  }
                  return session?.user.id == userId
                      ? session?.accessToken
                      : null;
                },
              ),
            ),
          );
        },
      );
    },
  );
  Widget _frame(Widget child) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(fontFamily: 'Paperlogy', scaffoldBackgroundColor: paper),
    home: Scaffold(body: SafeArea(child: child)),
  );
}

class SummarySignIn extends StatefulWidget {
  const SummarySignIn({required this.google, required this.kakao, super.key});
  final Future<bool> Function() google, kakao;
  @override
  State<SummarySignIn> createState() => _SummarySignInState();
}

class _SummarySignInState extends State<SummarySignIn> {
  bool pending = false;
  String? error;
  Future<void> signIn(Future<bool> Function() start) async {
    if (pending) return;
    setState(() {
      pending = true;
      error = null;
    });
    try {
      if (!await start() && mounted) setState(() => error = '로그인 창을 열 수 없어요.');
    } catch (_) {
      if (mounted) setState(() => error = '로그인에 연결할 수 없어요. 다시 시도해 주세요.');
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('AI 주문서 요약', style: type(24, bold: true)),
            const SizedBox(height: 8),
            Text('주문서를 분석하려면 로그인해 주세요.', style: type(16)),
            const SizedBox(height: 24),
            SummaryButton(
              'Google로 로그인',
              fill: true,
              onTap: pending ? null : () => signIn(widget.google),
            ),
            const SizedBox(height: 8),
            SummaryButton(
              '카카오로 로그인',
              onTap: pending ? null : () => signIn(widget.kakao),
            ),
            if (error != null) Text(error!, style: type(14, color: failureRed)),
          ],
        ),
      ),
    ),
  );
}
