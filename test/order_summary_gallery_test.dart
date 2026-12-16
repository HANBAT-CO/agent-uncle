import 'package:agent_uncle/core/media/native_gallery_batch.dart';
import 'package:agent_uncle/features/order_summary/summary_service.dart';
import 'package:agent_uncle/local/domain/models.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class CaptureFileSelector extends FileSelectorPlatform {
  late XTypeGroup types;
  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    types = acceptedTypeGroups!.single;
    return [];
  }
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  tearDown(() {
    messenger.setMockMethodCallHandler(nativeMediaChannel, null);
    debugDefaultTargetPlatformOverride = null;
  });
  test('Android 및 웹의 취소 가능한 다중 선택은 사진과 XLSX 필터를 구분한다', () async {
    final old = FileSelectorPlatform.instance;
    final selector = CaptureFileSelector();
    FileSelectorPlatform.instance = selector;
    addTearDown(() => FileSelectorPlatform.instance = old);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(
      await pickOrderFiles(OrderInputSource.photos, maxFiles, maxBatchBytes),
      isEmpty,
    );
    expect(selector.types.extensions, ['png', 'jpeg', 'jpg']);
    expect(selector.types.mimeTypes, ['image/jpeg', 'image/png']);
    expect(
      await pickOrderFiles(OrderInputSource.workbook, maxFiles, maxBatchBytes),
      isEmpty,
    );
    expect(selector.types.extensions, ['xlsx']);
    expect(selector.types.uniformTypeIdentifiers, [
      'org.openxmlformats.spreadsheetml.sheet',
    ]);
  });
  final png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
  final jpg = Uint8List.fromList([255, 216, 255]);
  final good = {'name': 's.png', 'mime': 'image/png', 'bytes': png};
  void returns(Object? response) => messenger.setMockMethodCallHandler(
    nativeMediaChannel,
    (_) async => response,
  );
  test('iOS 경로에서 남은 한도·용량을 전달하고 두 사진의 이름, 내용과 순서를 유지한다', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    messenger.setMockMethodCallHandler(nativeMediaChannel, (c) async {
      expect(c.method, 'pickGalleryImages');
      expect(c.arguments, {'limit': 2, 'budget': 30});
      return [
        {'name': 'h.jpg', 'mime': 'image/jpeg', 'bytes': jpg},
        good,
      ];
    });
    final files = await pickOrderFiles(OrderInputSource.photos, 2, 30);
    expect(files.map((f) => f.name), ['h.jpg', 's.png']);
    expect((await OrderFile.read(files.first, 'f1', 30)).bytes, jpg);
    expect((await OrderFile.read(files.last, 'f2', 27)).bytes, png);
  }, skip: kIsWeb);
  test('취소, 한도·용량·형식, 네이티브 오류는 합성 성공으로 처리하지 않는다', () async {
    returns(null);
    expect(await pickIosGalleryImages(10, 12), isEmpty);
    final failure = throwsA(isA<AppFailure>());
    await expectLater(pickIosGalleryImages(0, 12), failure);
    await expectLater(pickIosGalleryImages(11, 12), failure);
    await expectLater(pickIosGalleryImages(1, maxBatchBytes + 1), failure);
    returns([good, good]);
    await expectLater(pickIosGalleryImages(1, 30), failure);
    await expectLater(pickIosGalleryImages(2, 10), failure);
    returns([
      {'name': 'unknown', 'bytes': 'invalid'},
    ]);
    await expectLater(pickIosGalleryImages(1, 10), failure);
    returns([
      {...good, 'mime': 'image/heic'},
    ]);
    await expectLater(pickIosGalleryImages(1, 10), failure);
    messenger.setMockMethodCallHandler(
      nativeMediaChannel,
      (_) async => throw PlatformException(code: 'cancelled'),
    );
    expect(await pickIosGalleryImages(2, 12), isEmpty);
    messenger.setMockMethodCallHandler(
      nativeMediaChannel,
      (_) async => throw PlatformException(
        code: 'unsupported_type',
        message: '지원하지 않는 사진',
      ),
    );
    await expectLater(
      pickIosGalleryImages(2, 12),
      throwsA(
        isA<AppFailure>().having((e) => e.message, 'message', '지원하지 않는 사진'),
      ),
    );
  });
}
