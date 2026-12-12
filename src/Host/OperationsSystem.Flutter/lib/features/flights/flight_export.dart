import 'package:material_ui/material_ui.dart';

import '../../data/session.dart';
import '../../ui/pdf_preview.dart';
import 'flight_card.dart';
import 'flight_labels.dart';
import 'flight_visibility.dart';
import 'flights_repository.dart';

void requireFlightExportAccess(FlightsRepository repository) {
  repository.api.requireActive();
  if (repository.isFlightViewDenied) {
    throw const OperationsException(
      'You do not have permission to view flights.',
    );
  }
}

Future<void> showWorkOrderPdf(
  BuildContext context,
  FlightsRepository repository,
  FlightData flight,
) => showPdfPreview(
  context,
  title: 'Work Order',
  subtitle: flightText(flight['flightNumber']),
  enablePageNavigation: true,
  localize: flightLabel,
  requireActive: () => requireFlightExportAccess(repository),
  load: () async {
    requireFlightExportAccess(repository);
    final response = await repository.api.send(
      'GET',
      '$flightsPath/${flight['id']}/print',
      headers: {'Accept': 'application/pdf'},
    );
    requireFlightExportAccess(repository);
    final bytes = response.bodyBytes;
    final type = response.headers['content-type']
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    if (type != 'application/pdf' || !hasPdfHeader(bytes)) {
      throw const OperationsException(
        'The server did not return a readable Work Order PDF.',
      );
    }
    if (bytes.length > 50 * 1024 * 1024) {
      throw const OperationsException(
        'This Work Order PDF is too large to export.',
      );
    }
    final length = int.tryParse(response.headers['content-length'] ?? '');
    if (length != null && length != bytes.length) {
      throw const OperationsException(
        'The Work Order PDF download was incomplete.',
      );
    }
    final suggested = RegExp(
      r'(?:^|;)\s*filename\s*=\s*(?:"([^"]*)"|([^;]+))',
      caseSensitive: false,
    ).firstMatch(response.headers['content-disposition'] ?? '');
    final qualifier = flightText(flight['flightNumber']);
    final fallback = qualifier == null
        ? 'Work Order.pdf'
        : 'Work Order $qualifier.pdf';
    final name =
        safePdfName(suggested?.group(1) ?? suggested?.group(2)) ??
        safePdfName(fallback) ??
        'Work Order.pdf';
    return PdfPreviewDocument(bytes, name);
  },
);
