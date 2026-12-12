import 'dart:typed_data';

import 'flight_visibility.dart';

class FlightMedia {
  const FlightMedia({
    required this.route,
    required this.version,
    required this.versionParameter,
    required this.name,
    required this.contentType,
    this.localContent,
    this.requestVersion,
  });

  final String route;
  final String version;
  final String versionParameter;
  final String name;
  final String contentType;
  final String? localContent;
  final String? requestVersion;

  int get limit => switch (contentType) {
    'application/pdf' => 2 * 1024 * 1024,
    _
        when route.endsWith('/signature') ||
            route.startsWith('departure-signatures/') =>
      2 * 1024 * 1024,
    _ when isImage => 10 * 1024 * 1024,
    _ => 25 * 1024 * 1024,
  };

  bool get isImage => contentType.startsWith('image/');
}

FlightMedia? flightSignature(FlightData report, {bool ramp = false}) {
  if (report['signatureContent'] case final String content
      when content.isNotEmpty) {
    return FlightMedia(
      route: 'local/signature',
      version: '',
      versionParameter: '',
      name: 'Customer signature',
      contentType: 'image/png',
      localContent: content,
    );
  }
  final id = report['id'];
  final updatedAt = report['updatedAtUtc'] ?? report['createdAtUtc'];
  if (report['hasSignature'] != true ||
      id is! String ||
      updatedAt is! String ||
      flightInstant(updatedAt) == null) {
    return null;
  }
  final signatureVersion = report['signatureVersion'];
  // Departure's opaque version identifies the stored PNG, while the endpoint
  // checks the submission's last-modified timestamp.
  final version =
      !ramp && signatureVersion is String && signatureVersion.isNotEmpty
      ? signatureVersion
      : updatedAt;
  return FlightMedia(
    route: ramp ? 'returns-to-ramp/$id/signature' : 'departure-signatures/$id',
    version: version,
    versionParameter: 'expectedUpdatedAt',
    requestVersion: updatedAt,
    name: 'Customer signature',
    contentType: 'image/png',
  );
}

Iterable<FlightMedia> flightAttachments(FlightData record, String kind) sync* {
  final id = record['id'];
  if (id is! String) return;
  for (final attachment in flightRecords(record['attachments'])) {
    final attachmentId = attachment['id'];
    final contentType = attachment['contentType'];
    final name = attachment['fileName'];
    final version = attachment['uploadedAtUtc'];
    final local = attachment['content'] as String?;
    if (attachmentId is String &&
        contentType is String &&
        name is String &&
        (local != null || flightInstant(version) != null)) {
      yield FlightMedia(
        route: '$kind/$id/attachments/$attachmentId',
        version: version as String? ?? '',
        versionParameter: 'expectedUploadedAt',
        name: name,
        contentType: contentType,
        localContent: local,
      );
    }
  }
}

Iterable<FlightMedia> flightMedia(FlightData flight) sync* {
  for (final report in flightRecords(flight['departureSubmissions'])) {
    if (flightSignature(report) case final signature?) yield signature;
  }
  for (final report in flightRecords(flight['returnToRamps'])) {
    if (flightSignature(report, ramp: true) case final signature?) {
      yield signature;
    }
    yield* _workMedia(report);
  }
  yield* _workMedia(flight);
}

Iterable<FlightMedia> _workMedia(FlightData source) sync* {
  for (final kind in ['services', 'tasks']) {
    for (final record in flightRecords(source[kind])) {
      yield* flightAttachments(record, kind);
    }
  }
}

class FlightMediaBytes {
  const FlightMediaBytes(this.bytes, this.contentType);

  final Uint8List bytes;
  final String contentType;
}
