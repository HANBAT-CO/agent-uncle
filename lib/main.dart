import 'package:flutter/widgets.dart';
import 'legacy_bootstrap.dart';

export 'legacy_bootstrap.dart' show LocalBootstrap;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const LocalBootstrap());
}
