/// 사용자가 직접 공유한 메시지만 받는 오프라인 실험용 입력 계약.
/// 기기·메시지 앱 접근, 네트워크 전송 및 주문 생성은 수행하지 않는다.
class SelectedOrderMessage {
  const SelectedOrderMessage({
    required this.sourceId,
    required this.text,
    required this.complete,
  });

  final String sourceId;
  final String text;
  final bool complete;
}

enum TextIntakeIssue { empty, incomplete, conflictingSource }

class SelectedOrderDraft {
  const SelectedOrderDraft._(this.messages, this.issues);

  final List<SelectedOrderMessage> messages;
  final List<TextIntakeIssue> issues;

  /// 검토자가 직접 원문과 대조하기 전 자동 확정하지 않는다.
  bool get requiresReview => true;
  bool get canReviewCompleteText => issues.isEmpty && messages.isNotEmpty;
}

/// 서로 다른 원본의 동일 문구는 별개로 보존한다.
/// 원본이 동일한 재시도만 제거하며, 원본이 충돌하면 확정을 보류한다.
SelectedOrderDraft prepareSelectedOrderText(
  Iterable<SelectedOrderMessage> messages,
) {
  final byId = <String, SelectedOrderMessage>{};
  final issues = <TextIntakeIssue>{};
  for (final message in messages) {
    if (message.sourceId.trim().isEmpty || message.text.trim().isEmpty) {
      issues.add(TextIntakeIssue.empty);
      continue;
    }
    final previous = byId[message.sourceId];
    if (previous != null &&
        (previous.text != message.text ||
            previous.complete != message.complete)) {
      issues.add(TextIntakeIssue.conflictingSource);
      continue;
    }
    byId.putIfAbsent(message.sourceId, () => message);
    if (!message.complete) issues.add(TextIntakeIssue.incomplete);
  }
  if (byId.isEmpty) issues.add(TextIntakeIssue.empty);
  return SelectedOrderDraft._(
    List.unmodifiable(byId.values),
    List.unmodifiable(issues),
  );
}
