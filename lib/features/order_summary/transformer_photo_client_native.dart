import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

http.Client localTransformerClient(List<int>? trustedCertificate) {
  final context = SecurityContext(withTrustedRoots: trustedCertificate == null);
  if (trustedCertificate != null) {
    context.setTrustedCertificatesBytes(trustedCertificate);
  }
  final connection = HttpClient(context: context)
    ..connectionTimeout = const Duration(seconds: 5)
    ..findProxy = (_) => 'DIRECT';
  return IOClient(connection);
}
