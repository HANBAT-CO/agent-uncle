import 'dart:io';
import 'package:integration_test/integration_test_driver_extended.dart';

Future<void> main() => integrationDriver(
  onScreenshot: (name, bytes, [args]) async {
    if (!RegExp(r'^design-(ios|android)-[a-z0-9-]+$').hasMatch(name)) return false;
    final directory = Directory(
      Platform.environment['DESIGN_REVIEW_OUTPUT'] ??
          '.context/design-review/after',
    );
    await directory.create(recursive: true);
    await File('${directory.path}/$name.png').writeAsBytes(bytes);
    return bytes.isNotEmpty;
  },
);
