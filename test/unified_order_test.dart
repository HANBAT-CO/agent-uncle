import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:agent_uncle/app.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/unified_order_scenario.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const output = String.fromEnvironment('SUMMARY_CAPTURE_DIR');
  setUpAll(() async {
    if (output.isEmpty) return;
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final family in manifest) {
      final loader = FontLoader(family['family']);
      for (final face in family['fonts']) {
        loader.addFont(rootBundle.load(face['asset']));
      }
      await loader.load();
    }
  });
  testWidgets('iOS 기기 안에서 텍스트·엑셀 이름 수정, 일괄 확인과 세션 격리', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 780);
    addTearDown(t.view.reset);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await runOrderScenario(
        t,
        shot: (name) async {
          if (output.isEmpty) return;
          await t.pump();
          final finder = find.descendant(
            of: find.byType(AgentUncleApp),
            matching: find.byType(RepaintBoundary),
          );
          final frame = t.renderObject<RenderRepaintBoundary>(finder.first);
          await t.runAsync(() async {
            final img = await frame.toImage(pixelRatio: 2);
            final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
            await File(
              '$output/$name.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            img.dispose();
          });
        },
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
