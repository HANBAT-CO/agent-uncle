import 'package:flutter/services.dart';
import '../../local/domain/models.dart';
import 'native_media_picker_base.dart';

const orderAttachmentLimit = 10;
const nativeMediaChannel = MethodChannel('agent_uncle/native_media_picker');

/// iOS PHPicker returns only the items explicitly selected in its system UI.
Future<List<NativeMediaSelection>> pickIosGalleryImages(
  int limit,
  int budget,
) async {
  if (limit < 1 ||
      limit > orderAttachmentLimit ||
      budget <= 0 ||
      budget > 20 * 1024 * 1024) {
    throw const AppFailure('첨부 가능한 개수나 용량을 초과했어요.');
  }
  try {
    final result =
        await nativeMediaChannel.invokeListMethod<Object?>(
          'pickGalleryImages',
          {'limit': limit, 'budget': budget},
        ) ??
        [];
    if (result.length > limit) throw const AppFailure('선택할 수 있는 사진 수를 초과했어요.');
    final photos = <NativeMediaSelection>[];
    var remaining = budget;
    for (final raw in result) {
      if (raw is! Map ||
          raw['bytes'] is! Uint8List ||
          raw['name'] is! String ||
          raw['mime'] is! String) {
        throw const AppFailure('사진을 읽을 수 없어요.');
      }
      final photo = validateNativeMediaSelection(
        name: raw['name'],
        bytes: raw['bytes'],
        mime: raw['mime'],
      );
      remaining -= photo.bytes.length;
      if (remaining < 0) throw const AppFailure('첨부 파일의 합계는 20MB까지예요.');
      photos.add(photo);
    }
    return photos;
  } on PlatformException catch (e) {
    if (e.code == 'cancelled') return [];
    throw AppFailure(e.message ?? '사진 보관함에서 사진을 읽지 못했어요.');
  } on MissingPluginException {
    throw const AppFailure('사진 보관함을 열 수 없어요. 앱을 다시 실행해 주세요.');
  }
}
