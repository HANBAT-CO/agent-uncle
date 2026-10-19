import 'package:agent_uncle/local/data/wholesaler_request_helper.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('취소 대상은 유효하고 중복 없는 정수만 허용한다', () {
    for (final raw in <Object?>[
      null,
      [],
      [null],
      [0.5],
      [double.nan],
      [double.infinity],
      [0, 0],
      [-1],
      [2],
      ['invalid'],
    ]) {
      expect(
        () => sanitizeWholesalerCancelIndexes({'wholesalerIndexes': raw}, 2),
        throwsA(isA<AppFailure>()),
        reason: '$raw',
      );
    }
    expect(
      sanitizeWholesalerCancelIndexes({
        'wholesalerIndexes': [1, 0],
      }, 2),
      [0, 1],
    );
  });

  test('변경 도매처 목록은 정규화하기 전에 원본을 검증한다', () {
    const valid = {
      'wholesaler': '남평화',
      'location': '1층',
      'paymentMode': 'direct',
    };
    for (final raw in <Object?>[
      null,
      [],
      [null, valid],
      [valid, 'invalid'],
      [
        {...valid, 'wholesaler': 123},
      ],
      [
        {...valid, 'location': ''},
      ],
      [
        {...valid, 'paymentMode': 'invalid'},
      ],
      List.filled(11, valid),
    ]) {
      expect(
        () => sanitizeWholesalerChangeValues({
          'wholesalers': raw,
          'reason': '변경',
        }),
        throwsA(isA<AppFailure>()),
        reason: '$raw',
      );
    }
    final values = sanitizeWholesalerChangeValues({
      'wholesalers': [valid],
      'reason': '변경',
      'product': '삭제할 상품',
      'quantity': 20,
      'photos': ['attachment'],
    });
    expect(values['wholesalers'], [valid]);
    expect(values.containsKey('product'), isFalse);
    expect(values.containsKey('quantity'), isFalse);
    expect(values.containsKey('photos'), isFalse);
    expect(values.containsKey('address'), isFalse);
  });
}
