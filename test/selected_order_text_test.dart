import 'package:agent_uncle/features/order_summary/selected_order_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  SelectedOrderMessage input(String id, String text, {bool complete = true}) =>
      SelectedOrderMessage(sourceId: id, text: text, complete: complete);
  test('긴 주문 원문은 자르지 않는다', () {
    final text = List.generate(4000, (i) => '청평 3층 나7 상품$i 2개').join('\n');
    final draft = prepareSelectedOrderText([input('a', text)]);
    expect(draft.messages.single.text, text);
    expect(draft.canReviewCompleteText, isTrue);
    expect(draft.requiresReview, isTrue);
  });
  test('더보기로 접힌 메시지는 누락 후보로 남긴다', () {
    final draft = prepareSelectedOrderText([
      input('a', '청평 3층 나7 ... 더보기', complete: false),
    ]);
    expect(draft.issues, contains(TextIntakeIssue.incomplete));
    expect(draft.canReviewCompleteText, isFalse);
  });
  test('같은 문구의 별개 주문은 보존하고 같은 원본 재시도만 합친다', () {
    final first = input('a', '상품 2개');
    final draft = prepareSelectedOrderText([first, first, input('b', '상품 2개')]);
    expect(draft.messages.map((m) => m.sourceId), ['a', 'b']);
  });
  test('원본 식별자가 충돌하면 검토가 필요하다', () {
    final draft = prepareSelectedOrderText([
      input('a', '상품 2개'),
      input('a', '상품 3개'),
    ]);
    expect(draft.issues, contains(TextIntakeIssue.conflictingSource));
    expect(draft.canReviewCompleteText, isFalse);
  });
  test('빈 입력은 주문으로 처리하지 않는다', () {
    final draft = prepareSelectedOrderText([input('a', ' ')]);
    expect(draft.messages, isEmpty);
    expect(draft.issues, contains(TextIntakeIssue.empty));
  });
}
