import 'package:http/http.dart' as http;

http.Client localTransformerClient(List<int>? trustedCertificate) =>
    throw UnsupportedError('Local Transformer requires native Dart');
