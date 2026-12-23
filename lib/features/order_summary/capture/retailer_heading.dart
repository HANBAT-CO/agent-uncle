import '../market_catalog.dart';
import 'address.dart' show Json;
import 'excel_screen.dart' show orderRetailerName;

final _dateSuffix = RegExp(
  r'\s+(?:0?[1-9]|1[0-2])/(?:0?[1-9]|[12]\d|3[01])(?:\s*\([월화수목금토일]\))?$',
);
final _notHeading = RegExp(
  r'삼촌|삼춘|대표|사장|선생|님|대리|실장|연락|주문|전화|계좌|은행|금액|결제|입금|정산|대납|픽업|교환|미송|샘플|변경|요청|확인|도매|소매|업체|매장|거래처|상호|상가|주소|내역|방문|마감|배송|추가|메시지|채팅|전체보기|카카오톡|viewall|오전|오후|오늘|내일|어제|안녕|감사|고맙|수고|고생|좋은|부탁|이렇게|여기|있어요|없어요|[ㅎㅋㅠㅜ]|(?:요|용|니다|주세요|할게|요일)$|^(?:네네|넵넵|맞아|오케이|그리고|월요일|명단|목록|사진)$',
  caseSensitive: false,
);

String? _title(Json line) {
  if (line['disagree'] == true || line['text'] is! String) return null;
  final original = normalizeMarketText(line['text']).trim();
  final name = original.replaceFirst(_dateSuffix, '').trim();
  final key = orderMarketKey(name);
  if (!RegExp(r'^[가-힣a-zA-Z][가-힣a-zA-Z ]{1,19}$').hasMatch(name) ||
      _notHeading.hasMatch(key) ||
      marketCandidates(name).isNotEmpty ||
      orderRetailerName(name) != name) {
    return null;
  }
  return name;
}

/// 원본 사진의 말풍선 경계 또는 흰색 전체 목록을 확인할 때만 후보를 제안한다.
/// 붙여넣은 글, 다른 말풍선, 이미 입력한 소매처에는 적용하지 않는다.
void suggestRetailerHeadings(List<Json> lines, List<Json> rows) {
  final byLine = <int, List<Json>>{};
  for (final row in rows) {
    final index = row['index'];
    if (index is int) (byLine[index] ??= []).add(row);
  }
  for (var start = 0; start < lines.length;) {
    final first = lines[start];
    final id = first['messageId'];
    var end = start + 1;
    while (end < lines.length && lines[end]['messageId'] == id) {
      end++;
    }
    if (id is int && id >= -1 && (id != -1 || start == 0)) {
      _suggest(lines, byLine, start, end, id == -1);
    }
    start = end;
  }
}

void _suggest(
  List<Json> lines,
  Map<int, List<Json>> byLine,
  int start,
  int end,
  bool whiteList,
) {
  if (start + 1 >= end || byLine.containsKey(start)) return;
  final title = _title(lines[start]);
  if (title == null) return;
  var next = start + 1;
  if (!byLine.containsKey(next)) {
    // 펼쳐 본 목록에서는 채팅 제목이 본문 첫 줄에 한 번 더 보이기도 한다.
    final repeated = _title(lines[next]);
    if (repeated == null || orderMarketKey(repeated) != orderMarketKey(title)) {
      return;
    }
    next++;
  }
  if (next >= end || !byLine.containsKey(next)) return;
  final heading = lines[next - 1];
  final first = lines[next];
  final height = (heading['h'] as num?) ?? 0;
  if (height <= 0 ||
      [
        heading['x'],
        heading['y'],
        first['x'],
        first['y'],
      ].any((p) => p is! num) ||
      ((heading['x'] as num) - (first['x'] as num)).abs() > .035 ||
      (first['y'] as num) - (heading['y'] as num) < 1.5 * height ||
      (first['y'] as num) - (heading['y'] as num) > 3.5 * height) {
    return;
  }
  final orders = <Json>[];
  for (var i = next; i < end; i++) {
    final matched = byLine[i];
    if (matched != null) {
      orders.addAll(matched);
      continue;
    }
    // 줄바꿈된 금액, 업무 메모, 괄호 속 영문 별칭 외에는 제목 적용을 멈춘다.
    final text = (lines[i]['text'] as String? ?? '').trim();
    if (!RegExp(r'^(?:대납|픽업|물건찾아|[\d,]+\)|[a-zA-Z ]+\)\s*/)').hasMatch(text)) {
      break;
    }
  }
  if (orders.length < 2 &&
      (whiteList || (lines[start]['confidence'] as num? ?? 0) < .5)) {
    return;
  }
  for (final order in orders) {
    if (order['retailer'] == null) order['suggestedRetailer'] ??= title;
  }
}
