import 'package:flutter/material.dart';

import '../../core/legal/legal_documents.dart';
import 'summary_style.dart';

/// Compact account presentation for the order-summary route.
class SummaryDesignProfile extends StatelessWidget {
  const SummaryDesignProfile({
    required this.name,
    required this.email,
    required this.avatar,
    required this.pushEnabled,
    required this.openPush,
    required this.openPolicy,
    required this.onSignOut,
    required this.onEdit,
    required this.onAccount,
    super.key,
  });
  final String name, email;
  final Widget avatar;
  final bool? pushEnabled;
  final VoidCallback? openPush;
  final ValueChanged<LegalDocument> openPolicy;
  final VoidCallback onSignOut, onEdit, onAccount;

  Widget section(String title) => Padding(
    padding: const EdgeInsets.only(left: 8, top: 12, bottom: 6),
    child: Text(title, style: type(16)),
  );

  Widget surface(List<Widget> children) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Column(children: children),
    ),
  );

  Widget action(String label, VoidCallback run, {Color color = ink}) => InkWell(
    onTap: run,
    child: SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: type(16, color: color, bold: true)),
          ),
          artwork('figma_chevron', 20),
        ],
      ),
    ),
  );

  Widget channel(String label, bool? enabled, {VoidCallback? press}) {
    final running = enabled == true;
    return Semantics(
      label: enabled == null ? '$label, 현재 제공하지 않음' : label,
      toggled: enabled,
      enabled: press != null,
      child: InkWell(
        onTap: press,
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              Expanded(
                child: ExcludeSemantics(
                  child: Text(label, style: type(16, bold: true)),
                ),
              ),
              Container(
                width: 48,
                height: 24,
                padding: const EdgeInsets.all(3),
                alignment: running
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                decoration: BoxDecoration(
                  color: running
                      ? const Color(0xFF2A6A5E)
                      : const Color(0xFFD8D8D8),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                  child: SizedBox.square(
                    dimension: 18,
                    child: Icon(
                      running ? Icons.check : Icons.close,
                      size: 12,
                      color: running ? green : const Color(0xFFD8D8D8),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: paper,
    body: SafeArea(
      minimum: const EdgeInsets.only(top: 50, bottom: 34),
      child: Column(
        children: [
          Container(
            height: 50,
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFFC2BABA))),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 62,
                  child: IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: '뒤로',
                    icon: artwork('figma_back', 20),
                  ),
                ),
                Expanded(
                  child: Text(
                    '내 정보',
                    textAlign: TextAlign.center,
                    style: type(16, bold: true),
                  ),
                ),
                const SizedBox(width: 62),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 29),
              children: [
                surface([
                  SizedBox(
                    height: 76,
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                name,
                                style: type(24, bold: true, height: 1.15),
                              ),
                              Text(email, style: type(16, color: muted)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: ColoredBox(
                            color: const Color(0xFF909090),
                            child: SizedBox.square(
                              dimension: 56,
                              child: avatar,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ]),
                section('알림 설정'),
                surface([
                  channel('이메일 알림', null),
                  channel('앱 푸시 알림', pushEnabled, press: openPush),
                  channel('야간 알림 (21:00 ~ 08:00)', null),
                ]),
                section('방침 확인'),
                surface([
                  action(
                    LegalDocument.privacy.title,
                    () => openPolicy(LegalDocument.privacy),
                  ),
                  action(
                    LegalDocument.terms.title,
                    () => openPolicy(LegalDocument.terms),
                  ),
                  if (openPush case final push?) action('앱 푸시 알림 수신 동의', push),
                  if (openPush == null)
                    SizedBox(
                      height: 44,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '앱 푸시 알림 수신 동의',
                          style: type(16, color: muted, bold: true),
                        ),
                      ),
                    ),
                  action('계정 및 사업자 정보', onAccount),
                ]),
                const SizedBox(height: 12),
                surface([action('로그아웃', onSignOut, color: failureRed)]),
                const SizedBox(height: 40),
                SummaryButton('프로필 수정', outline: true, onTap: onEdit),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
