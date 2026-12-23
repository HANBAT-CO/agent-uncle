import 'package:agent_uncle/features/order_summary/order_candidate.dart';
import 'package:agent_uncle/features/order_summary/selected_order_review.dart';
import 'package:agent_uncle/features/order_summary/selected_order_text.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SelectedOrderMessage msg(String id, String text, {bool complete = true}) =>
      SelectedOrderMessage(sourceId: id, text: text, complete: complete);

  const line = '시장: 청평화 | 주소: 3층 나7호 | 품명: 합성 니트 | 수량: 2개 | 구분: 주문';

  test('명시적인 주문 텍스트는 기존 요약 및 검토 후보로 연결된다', () async {
    final summary = await prepareSelectedOrderReview(
      prepareSelectedOrderText([msg('a', line)]),
    );
    final candidate = SummaryHistory().candidates([summary]).single;
    expect(candidate.row['quantity'], 2);
    expect(candidate.row['product'], '합성 니트');
    expect(candidate.row['address'], '3층 나7호');
    expect(candidate.sent, isFalse);
    expect(candidate.evidence, contains('원문 1행'));
    expect(candidate.reasons.join(' '), contains('원문 대조'));
  });

  test('같은 메시지의 별개 줄 및 다른 메시지는 별개 후보로 보존', () async {
    final summary = await prepareSelectedOrderReview(
      prepareSelectedOrderText([msg('a', '$line\n$line'), msg('b', line)]),
    );
    expect(SummaryHistory().candidates([summary]).length, 3);
  });

  test('모호한 문장과 수량은 추측하지 않는다', () async {
    final summary = await prepareSelectedOrderReview(
      prepareSelectedOrderText([msg('a', '이거 3박스 부탁해요\n품명: 합성 니트 | 수량: 3박스')]),
    );
    expect(summary.rows.single['quantity'], isNull);
    expect(summary.rows.single['kind'], isNull);
    expect(summary.sources.single['notes'], isNotEmpty);
  });

  test('접힌 원문은 기존 주문 검토 결과로 넘기지 않는다', () async {
    await expectLater(
      prepareSelectedOrderReview(
        prepareSelectedOrderText([msg('a', line, complete: false)]),
      ),
      throwsA(isA<SummaryFailure>()),
    );
  });

  test('텍스트 전부 자유 형식이면 빈 후보와 검토 메모를 유지', () async {
    final summary = await prepareSelectedOrderReview(
      prepareSelectedOrderText([msg('a', '어제 주문 다시 보내주세요')]),
    );
    expect(summary.rows, isEmpty);
    expect(summary.sources.single['notes'], isNotEmpty);
  });
}
