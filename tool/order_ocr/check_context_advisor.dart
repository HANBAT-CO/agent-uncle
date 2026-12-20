// 지정한 로컬 검토 프로그램과 합성 문장을 이어서 확인한다.
// dart tool/order_ocr/check_context_advisor.dart [로컬 프로그램] [인수 ...]
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_uncle/features/order_summary/capture/review_advisor.dart';
import 'package:agent_uncle/features/order_summary/capture/screens.dart';
import 'package:agent_uncle/features/order_summary/personal_terms.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) throw ArgumentError('검토 프로그램을 지정해 주세요.');
  final process = await Process.start(args.first, args.skip(1).toList());
  final answers = process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  unawaited(process.stderr.drain<void>());
  final terms = PersonalTerms.from([
    PersonalTerm(PersonalTermKind.market, '내별칭', '누죤'),
  ]);
  final examples = <String, String?>{
    '뉴 2층 K07 드루와 감사합니다': '드루와',
    '디오트 3F D09 삼촌이네 고맙습니다': '삼촌이네',
    '내별칭 1층 H07 별빛 감사합니다': '별빛',
    '뉴 2층 K07 한결': null,
    '디 2층 K07 드루와 감사합니다': null,
    '뉴 2층 11. 드루와 감사합니다': null,
    '뉴 2층 K07에서 방문 부탁': null,
  };
  final iterator = StreamIterator(answers);
  var calls = 0;
  try {
    for (final e in examples.entries) {
      final row =
          (parseScreen(
                    {
                      'bubble': true,
                      'scans': [
                        [
                          {'text': e.key},
                        ],
                      ],
                    },
                    'test',
                    terms: terms,
                  )['rows']
                  as List)
              .single;
      final before = jsonEncode(row);
      final name = await suggestReviewName(row, terms, (inputs) async {
        calls++;
        process.stdin.writeln(jsonEncode(inputs));
        await process.stdin.flush();
        if (!await iterator.moveNext()) return null;
        return jsonDecode(iterator.current) as int?;
      });
      if (name != e.value || before != jsonEncode(row)) {
        throw StateError('후보와 응답을 확인해 주세요. 입력 ${e.key}');
      }
    }
    if (calls != 3) throw StateError('호출 횟수 $calls');
    stdout.writeln('합성 ${examples.length}건 통과, 검토 호출 $calls건, 원래 주문 변경 0건');
  } finally {
    await process.stdin.close();
    await iterator.cancel();
    await process.exitCode.timeout(
      const Duration(seconds: 3),
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
  }
}
