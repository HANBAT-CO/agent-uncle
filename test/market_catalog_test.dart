import 'package:agent_uncle/features/order_summary/market_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('36곳 및 호환 상가 1곳의 이름과 별칭이 서로 충돌하지 않는다', () {
    expect(orderMarketAliases, hasLength(37));
    for (final entry in orderMarketAliases.entries) {
      for (final raw in [entry.key, ...entry.value]) {
        expect(resolveOrderMarket(raw), entry.key, reason: raw);
        expect(marketCandidates(raw), [entry.key], reason: raw);
      }
    }
    expect(retailMarkets, hasLength(7));
    expect(isReviewOnlyMarket(resolveOrderMarket('두타')!), isTrue);
    expect(isReviewOnlyMarket(resolveOrderMarket('동원')!), isFalse);
  });

  test('모호한 표기는 후보만 표시하고 주소 없는 한 글자 약칭은 보류한다', () {
    for (final key in ['디', '평', 'DDP', 'w', '종합', '청계', '테']) {
      expect(resolveOrderMarket(key), isNull, reason: key);
      expect(marketCandidates(key), isNotEmpty);
    }
    expect(marketCandidates('디'), ['디오트', '디자이너클럽']);
    expect(resolveOrderMarket('뉴', hasAddress: false), isNull);
    expect(resolveOrderMarket('뉴'), '누죤');
    expect(resolveOrderMarket('뉴존'), '누죤');
    expect(marketCandidates('뉴상품'), isEmpty);
    expect(resolveOrderMarket('APM\nLUXE'), isNull);
    expect(marketCandidates('누\n죤'), isEmpty);
    expect(marketCandidates('오늘 이렇게 부탁드릴게요'), isEmpty);
  });

  test('한글 자모와 전각 문자 정규화가 표기와 상가 구분을 보존한다', () {
    expect(normalizeMarketText('ＡｐＭ ３Ｆ Ｄ０９'), 'ApM 3F D09');
    expect(resolveOrderMarket('\u1102\u116e\u110c\u116d\u11ab'), '누죤');
    expect(resolveOrderMarket('ＡｐＭ'), 'APM');
    expect(resolveOrderMarket('aPm 럭스'), 'APM LUXE');
    expect(resolveOrderMarket('에이피엠 플레이스'), 'APM PLACE');
    expect(resolveOrderMarket('헬로 apM'), '헬로에이피엠');
    expect(resolveOrderMarket('ＣＰＨ（청평화）'), '청평화');
    expect(resolveOrderMarket('동원'), '동원프라자');
  });
}
