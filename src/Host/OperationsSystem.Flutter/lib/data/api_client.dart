import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart';
import 'package:http/io_client.dart';

Client createOperationsHttpClient(Uri origin) {
  return IOClient(createOperationsIoClient(origin));
}

HttpClient createOperationsIoClient(Uri origin) {
  const localCa = String.fromEnvironment('LOCAL_API_CA_DER_BASE64');
  if (!kDebugMode ||
      origin.scheme != 'https' ||
      origin.host != '127.0.0.1' ||
      origin.port != 5215 ||
      localCa.isEmpty) {
    return HttpClient();
  }

  final certificate = base64Decode(localCa);
  final context = SecurityContext()
    ..setTrustedCertificatesBytes(_asPem(certificate));
  return HttpClient(context: context)..findProxy = (_) => 'DIRECT';
}

List<int> _asPem(List<int> certificate) {
  final body = base64Encode(certificate);
  final lines = RegExp('.{1,64}').allMatches(body).map((line) => line[0]!);
  return ascii.encode(
    [
      '-----BEGIN CERTIFICATE-----',
      ...lines,
      '-----END CERTIFICATE-----',
      '',
    ].join('\n'),
  );
}
