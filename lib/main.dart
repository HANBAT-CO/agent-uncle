import 'package:flutter/widgets.dart';
import 'legacy_bootstrap.dart';
import 'local/app_services.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(createApp());
}

Widget createApp({Future<AppServices> Function()? initialize}) =>
    LocalBootstrap(initialize: initialize);
