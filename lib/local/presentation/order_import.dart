import 'package:flutter/widgets.dart';
import 'package:tds_mobile_flutter/tds_mobile_flutter.dart';

import '../../features/order_summary/order_candidate.dart';
import '../../features/order_summary/summary_app.dart';
import '../../features/order_summary/summary_service.dart';
import '../../features/order_summary/summary_profile.dart';
import '../app_services.dart';
import '../domain/models.dart';
import 'common.dart';
import 'requests.dart';
import 'profile_avatar.dart';
import 'entry.dart'
    show NotificationSettingsPage, ProfileForm, openLegalDocument;

class OrderImport extends StatelessWidget {
  const OrderImport({super.key, required this.onProfile});
  final VoidCallback onProfile;
  Future<void> open(BuildContext context, AppServices app, Account user) async {
    final access = app.summaryFor!(user.id);
    final history = app.summaryHistory;
    void review(List<OrderSummary> summaries) {
      if (!context.mounted || history != app.summaryHistory) return;
      final items = history.candidates(summaries);
      if (items.isNotEmpty) openPage(context, _ReviewList(items));
    }

    await openPage(
      context,
      OrderSummaryApp(
        history: history,
        picker: app.orderPicker,
        transport: access,
        profileLabel: user.name.trim().isEmpty ? null : user.name.trim(),
        retailerLabel:
            user.role == AppRole.retailer && user.name.trim().isNotEmpty
            ? user.name.trim()
            : null,
        onProfile: () {
          if (!context.mounted || history != app.summaryHistory) return;
          openPage(
            context,
            ListenableBuilder(
              listenable: Listenable.merge([app.session, app.push]),
              builder: (profileContext, _) {
                final current = app.session.current;
                if (current == null || current.id != user.id) {
                  return const SizedBox.shrink();
                }
                return SummaryDesignProfile(
                  name: current.name,
                  email: current.s('email', current.s('label')),
                  avatar: current.s('photoId').trim().isEmpty
                      ? const SizedBox.square(dimension: 56)
                      : ProfileAvatar(current, size: 56),
                  pushEnabled: app.push?.enabled,
                  openPush: app.push == null
                      ? null
                      : () => openPage(
                          profileContext,
                          const NotificationSettingsPage(),
                        ),
                  openPolicy: (doc) => openLegalDocument(profileContext, doc),
                  onEdit: () => openPage(profileContext, const ProfileForm()),
                  onSignOut: () async {
                    if (await confirm(
                          profileContext,
                          '로그아웃할까요?',
                          '거래 기록은 그대로 유지돼요.',
                        ) &&
                        profileContext.mounted &&
                        app.session.current?.id == user.id) {
                      Navigator.of(profileContext).pop();
                      if (context.mounted) Navigator.of(context).pop();
                      await app.session.signOut();
                    }
                  },
                  onAccount: () {
                    Navigator.of(profileContext).pop();
                    if (context.mounted) {
                      Navigator.of(context).pop();
                      onProfile();
                    }
                  },
                );
              },
            ),
          );
        },
        onClose: () => Navigator.of(context).pop(),
        onReview: user.complete && user.role == AppRole.retailer
            ? review
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final user = app.session.current;
    if (user == null ||
        !user.complete ||
        user.b('deletionPending') ||
        app.summaryFor == null) {
      return const SizedBox.shrink();
    }
    return TdsTextButton(
      size: TdsTextButtonSize.small,
      semanticLabel: 'AI 주문서 가져오기',
      onPressed: () => open(context, app, user),
      child: const Text('AI 주문서'),
    );
  }
}

class _ReviewList extends StatelessWidget {
  const _ReviewList(this.items);
  final List<OrderCandidate> items;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return PageFrame(
      title: '주문서 검토',
      body: ListView.builder(
        itemCount: items.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return const Info(
              '원본과 대조해 한 품목씩 수정하고 요청하세요. 취소·반품 등은 새 주문으로 전송되지 않아요.',
            );
          }
          final candidate = items[index - 1];
          final row = candidate.row;
          final sent =
              candidate.sent || app.workspace.request(candidate.id) != null;
          final canOrder = row['kind'] == 'order' || row['kind'] == null;
          return Item(
            "$index. ${row['product'] ?? '품명 미확인'} · ${sent ? '요청 완료' : candidate.kind}",
            key: ValueKey('order-row-$index'),
            subtitle: [
              row['vendor'] ?? '도매처 미확인',
              if (candidate.option.isNotEmpty) candidate.option,
              row['quantity'] == null ? '수량 확인 필요' : "${row['quantity']}개",
              if (row['address'] == null) '주소 확인 필요',
              candidate.evidence,
            ].join(' · '),
            onTap: sent
                ? () => openPage(context, RequestDetailPage(candidate.id))
                : canOrder
                ? () => openPage(context, RequestEditor(candidate: candidate))
                : null,
          );
        },
      ),
      children: const [],
    );
  }
}
