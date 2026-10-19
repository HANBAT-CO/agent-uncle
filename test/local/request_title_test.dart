import 'package:agent_uncle/local/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('전체 도매처 취소 뒤에도 요청의 거래처 이름을 보존한다', () {
    expect(
      requestTitle({
        'requestType': 'wholesaler',
        'wholesalers': <Data>[],
        'cancelledWholesalers': [
          {'wholesaler': '동대문 A', 'location': '1층'},
          {'wholesaler': '남대문 B', 'location': '2층'},
        ],
      }),
      '동대문 A 외 1곳',
    );
  });

  test('부분 취소 뒤에는 현재 방문할 거래처로 제목을 표시한다', () {
    expect(
      requestTitle({
        'requestType': 'wholesaler',
        'wholesalers': [
          {'wholesaler': '남대문 B', 'location': '2층'},
        ],
        'cancelledWholesalers': [
          {'wholesaler': '동대문 A', 'location': '1층'},
        ],
      }),
      '남대문 B',
    );
  });
}
