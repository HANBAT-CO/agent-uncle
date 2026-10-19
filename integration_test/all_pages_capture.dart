import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

Future<void> _settleCaptureFrame(WidgetTester tester) async {
  // 확인창 뒤의 비동기 버튼은 창이 닫힐 때까지 로딩을 반복한다.
  // 모든 애니메이션이 끝나길 기다리면 확인창을 촬영할 수 없다.
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 80));
    if (!tester.binding.hasScheduledFrame) break;
  }
}

/// 전체 화면 촬영 시 긴 페이지도 읽을 수 있도록 스크롤 구간을 추가 저장한다.
/// 기존 검수 흐름이 이어질 수 있게 촬영 후 원래 위치로 복원한다.
Future<void> captureAllPageContent(
  WidgetTester tester,
  IntegrationTestWidgetsFlutterBinding binding,
  String name,
) async {
  // 네이티브 키보드는 Flutter 스크린샷에 포함되지 않으므로 입력을 마친
  // 상태로 촬영한다. 키보드가 남긴 검은 영역과 가려진 내용을 방지한다.
  FocusManager.instance.primaryFocus?.unfocus();
  await _settleCaptureFrame(tester);
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 300)),
  );
  await _settleCaptureFrame(tester);
  await binding.takeScreenshot(name);
  if (!const bool.fromEnvironment('ALL_PAGE_CAPTURE')) return;
  // 날짜 선택기의 월 목록은 콘텐츠 페이지가 아닌 연속 탐색 컨트롤이다.
  if (name.endsWith('request-recheck-date') || name.endsWith('-confirm')) {
    return;
  }
  final candidates = find.byType(Scrollable).hitTestable().evaluate().where((
    e,
  ) {
    final state = (e as StatefulElement).state as ScrollableState;
    return axisDirectionToAxis(state.position.axisDirection) == Axis.vertical &&
        state.position.hasContentDimensions &&
        state.position.maxScrollExtent > 32;
  }).toList();
  if (candidates.isEmpty) return;
  candidates.sort((a, b) {
    final sa = a.size ?? Size.zero;
    final sb = b.size ?? Size.zero;
    return (sb.width * sb.height).compareTo(sa.width * sa.height);
  });
  final state = (candidates.first as StatefulElement).state as ScrollableState;
  final position = state.position;
  final original = position.pixels;
  var page = 1;
  var offset = position.minScrollExtent;
  while (true) {
    if ((offset - original).abs() > 24) {
      position.jumpTo(offset);
      await _settleCaptureFrame(tester);
      await binding.takeScreenshot(
        '$name-content-${page.toString().padLeft(2, '0')}',
      );
    }
    if (offset >= position.maxScrollExtent) break;
    offset = (offset + position.viewportDimension * 0.78).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    page++;
    // 무한 목록 또는 잘못된 스크롤 범위로 촬영이 끝나지 않는 것을 방지한다.
    if (page > 24) throw StateError('화면 분할 범위 초과: $name');
  }
  position.jumpTo(
    original.clamp(position.minScrollExtent, position.maxScrollExtent),
  );
  await _settleCaptureFrame(tester);
}
