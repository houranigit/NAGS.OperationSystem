import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/data/operations_api.dart';
import 'package:operations_system_flutter/data/session.dart';
import 'package:operations_system_flutter/features/flights/flight_export.dart';
import 'package:operations_system_flutter/features/flights/flight_media.dart';
import 'package:operations_system_flutter/features/flights/flights_repository.dart';
import 'package:operations_system_flutter/features/work/work_fields.dart';
import 'package:operations_system_flutter/features/work/work_media.dart';
import 'package:operations_system_flutter/features/work/work_record_editor.dart';
import 'package:operations_system_flutter/ui/pdf_preview.dart';
import 'package:printing/printing.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  testWidgets(
    'Work Order preparation retries and exports the validated bytes',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 34);
      addTearDown(tester.view.reset);

      final printing = _PrintingFixture();
      final picker = _FilePickerFixture();
      final priorPicker = FilePickerPlatform.instance;
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = priorPicker);
      final repository = _FlightFixture();

      await _open(
        tester,
        (context) => showWorkOrderPdf(context, repository, {
          'id': 'fixture-flight',
          'flightNumber': 'NG221',
        }),
      );
      expect(find.text('Preparing PDF'), findsOneWidget);
      expect(find.text('Download PDF'), findsNothing);
      repository.api.response.completeError(
        const OperationsException('Could not reach the Operations server.'),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Could not reach the Operations server.'),
        findsOneWidget,
      );
      expect(find.text('Share PDF'), findsNothing);

      repository.api.response = Completer<http.Response>();
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(find.text('Preparing PDF'), findsOneWidget);
      repository.api.response.complete(
        http.Response.bytes(
          _pdfBytes,
          200,
          headers: {
            'content-type': 'application/pdf',
            'content-length': '${_pdfBytes.length}',
            'content-disposition': 'inline; filename="Station-NG221.pdf"',
          },
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.runAsync(
        () => printing.rasterized.future.timeout(const Duration(seconds: 3)),
      );
      await _waitForRenderedPage(tester);
      expect(repository.api.reads, 2);
      expect(printing.rendered, _pdfBytes);

      final download = find.widgetWithText(OutlinedButton, 'Download PDF');
      final share = find.widgetWithText(FilledButton, 'Share PDF');
      expect(download.hitTestable(), findsOneWidget);
      expect(share.hitTestable(), findsOneWidget);
      expect(tester.getRect(share).bottom, lessThanOrEqualTo(606));

      await tester.tap(download);
      await tester.pump();
      expect(tester.widget<FilledButton>(share).enabled, isFalse);
      expect(picker.name, 'Station-NG221.pdf');
      expect(picker.bytes, _pdfBytes);
      picker.save.complete(null);
      await tester.pump();
      expect(find.text('PDF saved.'), findsNothing);

      picker.save = Completer<Uri?>();
      await tester.tap(download);
      picker.save.complete(Uri.parse('content://example.test/work-order'));
      await tester.pump();
      expect(find.text('PDF saved.'), findsOneWidget);

      await tester.tap(share);
      await tester.pump();
      expect(printing.shared.single['name'], 'Station-NG221.pdf');
      expect(printing.shared.single['doc'], _pdfBytes);
      expect(printing.shared.single['w'], greaterThan(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('download rechecks the owner after a destination is picked', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final printing = _PrintingFixture();
    final picker = _FilePickerFixture(supportsSaveFileFromStream: true);
    final priorPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = priorPicker);
    final repository = _FlightFixture();

    await _open(
      tester,
      (context) => showWorkOrderPdf(context, repository, {
        'id': 'fixture-flight',
        'flightNumber': 'NG221',
      }),
    );
    final header = tester.getRect(find.byType(AppBar));
    final title = tester.getRect(find.text('Work Order'));
    final reference = tester.getRect(find.text('NG221'));
    expect(reference.top, greaterThanOrEqualTo(title.bottom));
    expect(header.contains(reference.bottomRight), isTrue);
    tester.platformDispatcher.clearTextScaleFactorTestValue();

    repository.api.response.complete(
      http.Response.bytes(
        _pdfBytes,
        200,
        headers: {'content-type': 'application/pdf'},
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.runAsync(
      () => printing.rasterized.future.timeout(const Duration(seconds: 3)),
    );
    await _waitForRenderedPage(tester);

    const destination = 'content://example.test/work-order';
    final download = find.text('Download PDF');
    await tester.tap(download);
    await tester.pump();
    expect(picker.name, 'Work Order NG221.pdf');
    expect(picker.bytes, isNull);
    picker.save.complete(Uri.parse(destination));
    await tester.pumpAndSettle();
    expect(picker.bytes, _pdfBytes);
    expect(find.text('PDF saved.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    picker.save = Completer<Uri?>();
    await tester.tap(download);
    await tester.pump();
    repository.api.active = false;
    picker.save.complete(Uri.parse(destination));
    await tester.pumpAndSettle();
    expect(picker.bytes, isNull);
    expect(find.text('Sign in to continue.'), findsOneWidget);
    expect(find.text('PDF saved.'), findsNothing);
  });

  for (final locale in [const Locale('en'), const Locale('ar')]) {
    testWidgets('Work Order pages navigate and zoom in ${locale.languageCode}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final printing = _PrintingFixture(automaticRaster: false);
      final repository = _FlightFixture();
      final arabic = locale.languageCode == 'ar';
      final previous = find.byWidgetPredicate(
        (widget) =>
            widget is IconButton &&
            widget.tooltip == (arabic ? 'الصفحة السابقة' : 'Previous page'),
      );
      final next = find.byWidgetPredicate(
        (widget) =>
            widget is IconButton &&
            widget.tooltip == (arabic ? 'الصفحة التالية' : 'Next page'),
      );

      await _open(
        tester,
        (context) => showWorkOrderPdf(context, repository, {
          'id': 'fixture-flight',
          'flightNumber': 'NG221',
        }),
        locale: locale,
      );
      repository.api.response.complete(
        http.Response.bytes(
          _pdfBytes,
          200,
          headers: {'content-type': 'application/pdf'},
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.runAsync(printing.emitPage);
      await _waitForRenderedPage(tester);
      expect(next, findsNothing);
      final pager = find.byType(PageView);
      final numbers = MaterialLocalizations.of(tester.element(pager));
      String counter(int page) => arabic
          ? 'الصفحة ${numbers.formatDecimal(page)} من ${numbers.formatDecimal(2)}'
          : 'Page $page of 2';

      await tester.runAsync(printing.emitPage);
      for (var frame = 0; frame < 100 && next.evaluate().isEmpty; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      expect(find.text(counter(1)), findsOneWidget);
      await printing.finishRaster();
      expect(tester.widget<IconButton>(previous).onPressed, isNull);
      expect(tester.widget<IconButton>(next).onPressed, isNotNull);

      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(find.text(counter(2)), findsOneWidget);
      expect(tester.widget<IconButton>(next).onPressed, isNull);
      expect(tester.widget<IconButton>(previous).onPressed, isNotNull);

      await tester.tap(previous);
      await tester.pumpAndSettle();
      expect(find.text(counter(1)), findsOneWidget);
      final center = tester.getCenter(pager);
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      final zoom = find.byType(InteractiveViewer);
      expect(zoom, findsOneWidget);

      final left = await tester.startGesture(center - const Offset(18, 0));
      final right = await tester.startGesture(center + const Offset(18, 0));
      await left.moveBy(const Offset(-30, 0));
      await right.moveBy(const Offset(30, 0));
      await tester.pump();
      expect(
        find
            .descendant(of: zoom, matching: find.byType(Transform))
            .evaluate()
            .any(
              (element) =>
                  (element.widget as Transform).transform.getMaxScaleOnAxis() >
                  1,
            ),
        isTrue,
      );
      await left.up();
      await right.up();
      await tester.pumpAndSettle();

      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(zoom, findsNothing);
      expect(find.text(counter(2)), findsOneWidget);
      await tester.fling(pager, Offset(arabic ? -260 : 260, 0), 1000);
      await tester.pumpAndSettle();
      expect(find.text(counter(1)), findsOneWidget);
      expect(printing.rasterRequests, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'export waits for a first page and survives a later raster error',
    (tester) async {
      final printing = _PrintingFixture(automaticRaster: false, canPrint: true);
      final repository = _FlightFixture();
      const flight = {'id': 'fixture-flight', 'flightNumber': 'NG221'};
      final download = find.widgetWithText(OutlinedButton, 'Download PDF');
      final share = find.widgetWithText(FilledButton, 'Share PDF');
      final print = find.byTooltip('Print PDF');
      final cannotDisplay = find.text('Could not display this PDF.');

      await _open(
        tester,
        (context) => showWorkOrderPdf(context, repository, flight),
      );
      Future<void> preparePdf() async {
        repository.api.response.complete(
          http.Response.bytes(
            _pdfBytes,
            200,
            headers: {'content-type': 'application/pdf'},
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }

      await preparePdf();
      expect(printing.rendered, _pdfBytes);
      for (final action in [download, share, print]) {
        expect(action, findsNothing);
      }
      await printing.finishRaster(error: 'First page could not be rasterized');
      await tester.pumpAndSettle();
      expect(tester.takeException(), 'First page could not be rasterized');
      expect(cannotDisplay, findsOneWidget);
      for (final action in [download, share, print]) {
        expect(action, findsNothing);
      }

      repository.api.response = Completer<http.Response>();
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await preparePdf();
      expect(repository.api.reads, 2);
      for (final action in [download, share, print]) {
        expect(action, findsNothing);
      }
      await tester.runAsync(printing.emitPage);
      await _waitForRenderedPage(tester);
      expect(cannotDisplay, findsNothing);
      for (final action in [download, share, print]) {
        expect(action.hitTestable(), findsOneWidget);
      }

      await printing.finishRaster(error: 'Later page could not be rasterized');
      await tester.pumpAndSettle();
      expect(tester.takeException(), 'Later page could not be rasterized');
      expect(cannotDisplay, findsOneWidget);
      for (final action in [download, share, print]) {
        expect(action.hitTestable(), findsOneWidget);
      }
    },
  );

  testWidgets('a slow raster can finish without retrying or rerasterizing', (
    tester,
  ) async {
    final printing = _PrintingFixture(automaticRaster: false);
    await _openControlledAttachment(tester);
    final slow = find.text('Preview is taking longer than expected.');
    final retry = find.text('Retry');
    final download = find.text('Download PDF');

    expect(printing.rasterRequests, 1);
    expect(slow, findsNothing);
    expect(retry, findsNothing);
    await tester.pump(const Duration(seconds: 11));
    expect(slow, findsOneWidget);
    expect(retry.hitTestable(), findsOneWidget);
    expect(download, findsNothing);
    expect(printing.rasterRequests, 1);

    await tester.runAsync(printing.emitPage);
    await _waitForRenderedPage(tester);
    expect(slow, findsNothing);
    expect(retry, findsNothing);
    expect(download.hitTestable(), findsOneWidget);
    expect(printing.rasterRequests, 1);
    await printing.finishRaster();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a raster that ends without a page offers Retry and recovers', (
    tester,
  ) async {
    final printing = _PrintingFixture(automaticRaster: false);
    await _openControlledAttachment(tester);
    await printing.finishRaster();
    final slow = find.text('Preview is taking longer than expected.');
    final retry = find.text('Retry');
    final download = find.text('Download PDF');

    await tester.pump(const Duration(seconds: 11));
    expect(slow, findsOneWidget);
    expect(download, findsNothing);
    expect(printing.rasterRequests, 1);
    await tester.tap(retry);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(printing.rasterRequests, 2);
    expect(slow, findsNothing);
    expect(download, findsNothing);

    await tester.runAsync(printing.emitPage);
    await _waitForRenderedPage(tester);
    expect(download.hitTestable(), findsOneWidget);
    await printing.finishRaster();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a local PDF attachment keeps a share failure in the preview', (
    tester,
  ) async {
    final printing = _PrintingFixture()..shareResult = 0;
    await _open(
      tester,
      (context) => showAttachmentPdf(
        context,
        bytes: _pdfBytes,
        fileName: 'evidence.pdf',
        requireActive: () {},
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.runAsync(
      () => printing.rasterized.future.timeout(const Duration(seconds: 3)),
    );
    await _waitForRenderedPage(tester);
    expect(find.text('evidence.pdf'), findsOneWidget);
    expect(printing.rendered, _pdfBytes);
    await tester.tap(find.text('Share PDF'));
    await tester.pump();
    expect(find.text('Could not share this PDF.'), findsOneWidget);
    expect(find.text('evidence.pdf'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('a legacy work preview is used only while the same record is authorized', () async {
    const attachment = {
      'id': 'fixture-pdf',
      'fileName': 'Report.pdf',
      'contentType': 'application/pdf',
      'uploadedAtUtc': _attachmentUploadedAt,
    };
    const flight = <String, dynamic>{
      'id': 'fixture-flight',
      'stationId': 'fixture-station',
      'currentStaffMemberId': 'fixture-staff',
      'services': [
        {
          'id': 'fixture-record',
          'attachments': [attachment],
        },
      ],
    };
    final api = _WorkAttachmentApiFixture()..legacyMedia = _pdfBytes;
    final repository = _PreparedEditorMedia(api, flight)
      ..failure = const OperationsException('Offline', statusCode: 503);
    Future<Uint8List?> preview() => recordedWorkAttachment(
      repository,
      flight,
      task: false,
      recordId: 'fixture-record',
      occurrenceId: null,
      attachment: attachment,
    );

    expect(await preview(), _pdfBytes);
    expect(api.cacheLookups, [
      'work-media:$flightsPath/fixture-flight/services/fixture-record/attachments/fixture-pdf:'
          '{"expectedUploadedAt":"$_attachmentUploadedAt"}',
    ]);
    repository.failure = const OperationsException(
      'Access denied',
      statusCode: 403,
    );
    await expectLater(preview(), throwsA(isA<OperationsException>()));
    expect(api.cacheLookups, hasLength(1));

    repository
      ..failure = const OperationsException('Offline', statusCode: 503)
      ..flight = {...flight, 'services': []};
    expect(await preview(), isNull);
    expect(api.cacheLookups, hasLength(1));

    repository
      ..failure = null
      ..flight = flight
      ..afterRead = () => repository.flight = {...flight, 'services': []};
    expect(await preview(), isNull);
    expect(api.cacheLookups, hasLength(1));
  });

  for (final (source, task) in [
    ('draft service', false),
    ('saved service', false),
    ('saved task', true),
    ('prepared task', true),
  ]) {
    testWidgets('a PDF in a $source opens the work editor preview', (
      tester,
    ) async {
      final printing = _PrintingFixture();
      final api = _WorkAttachmentApiFixture();
      final picker = _FilePickerFixture();
      final oldPicker = FilePickerPlatform.instance;
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = oldPicker);
      final prepared = source.startsWith('prepared');
      final saved = source.startsWith('saved') || prepared;
      const fileName = 'Ramp briefing.pdf';
      final flight = <String, dynamic>{
        'id': 'fixture-flight',
        'stationId': 'fixture-station',
        'currentStaffMemberId': 'fixture-staff',
      };
      final record = {
        'id': 'fixture-record',
        'serviceName': 'Ramp briefing',
        '_recorded': saved,
        'canEdit': true,
        'attachments': [
          {
            'id': 'fixture-pdf',
            'fileName': fileName,
            'kind': 2,
            'contentType': 'application/pdf',
            if (saved)
              'uploadedAtUtc': _attachmentUploadedAt
            else
              'content': base64Encode(_pdfBytes),
          },
        ],
      };
      final repository = _PreparedEditorMedia(api, {
        ...flight,
        'tasks': [record],
      });
      await tester.pumpWidget(
        MaterialApp(
          home: WorkRecordEditor(
            record: record,
            flight: flight,
            catalogs: WorkCatalogs(api, null),
            station: tz.UTC,
            task: task,
            arrival: null,
            departure: null,
            loadRecordedAttachment: prepared
                ? (attachment) => recordedWorkAttachment(
                    repository,
                    flight,
                    task: task,
                    recordId: 'fixture-record',
                    occurrenceId: null,
                    attachment: attachment,
                  )
                : saved
                ? null
                : (_) => fail('Draft media must use the selected local bytes.'),
          ),
        ),
      );
      final attachment = find.text(fileName);
      await tester.scrollUntilVisible(
        attachment,
        220,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(attachment.hitTestable());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.runAsync(
        () => printing.rasterized.future.timeout(const Duration(seconds: 3)),
      );
      await _waitForRenderedPage(tester);

      if (prepared) {
        expect(api.reads, isEmpty);
        final media = repository.reads.single;
        expect(media.route, 'tasks/fixture-record/attachments/fixture-pdf');
        expect(media.version, _attachmentUploadedAt);
      } else if (saved) {
        final request = api.reads.single;
        expect(
          request.path,
          '/api/v1/operations/flights/mobile/fixture-flight/${task ? 'tasks' : 'services'}/fixture-record/attachments/fixture-pdf',
        );
        expect(request.queryParameters, {
          'expectedUploadedAt': _attachmentUploadedAt,
        });
      } else {
        expect(api.reads, isEmpty);
      }
      expect(printing.rendered, _pdfBytes);
      expect(find.text('Download PDF'), findsOneWidget);
      expect(picker.name, isNull);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(attachment.hitTestable(), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

Future<void> _openControlledAttachment(WidgetTester tester) async {
  await _open(
    tester,
    (context) => showAttachmentPdf(
      context,
      bytes: _pdfBytes,
      fileName: 'fixture.pdf',
      requireActive: () {},
    ),
  );
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _waitForRenderedPage(WidgetTester tester) async {
  final page = find.descendant(
    of: find.byType(PdfPreviewCustom),
    matching: find.byType(Image),
  );
  // Flutter's bitmap conversion uses the real engine outside the fake clock.
  for (var frame = 0; frame < 100; frame++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (page.evaluate().isNotEmpty) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(page, findsWidgets);
  await tester.pump();
}

Future<void> _open(
  WidgetTester tester,
  Future<void> Function(BuildContext) open, {
  Locale? locale,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => open(context),
            child: const Text('Open PDF'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open PDF'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

class _FlightFixture extends Fake implements FlightsRepository {
  @override
  final _ApiFixture api = _ApiFixture();

  @override
  bool isFlightViewDenied = false;
}

class _ApiFixture extends Fake implements OperationsApi {
  var response = Completer<http.Response>();
  int reads = 0;
  bool active = true;

  @override
  void requireActive() {
    if (!active) {
      throw const OperationsException('Sign in to continue.', statusCode: 401);
    }
  }

  @override
  Future<http.Response> send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
    Map<String, String> headers = const {},
  }) {
    reads++;
    expect(method, 'GET');
    expect(path, '$flightsPath/fixture-flight/print');
    expect(headers['Accept'], 'application/pdf');
    return response.future;
  }
}

const _attachmentUploadedAt = '2026-12-10T14:50:00Z';

class _WorkAttachmentApiFixture extends Fake implements OperationsApi {
  final reads = <Uri>[];
  final cacheLookups = <String>[];
  Uint8List? legacyMedia;

  @override
  void requireActive() {}

  @override
  Future<http.Response> send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String? ifMatch,
    Map<String, String> headers = const {},
  }) async {
    expect(method, 'GET');
    reads.add(Uri(path: path, queryParameters: query));
    return http.Response.bytes(_pdfBytes, 200);
  }

  @override
  Future<void> cache(String key, Object? value) async {}

  @override
  Future<CachedResponse?> cached(String key) async {
    cacheLookups.add(key);
    final bytes = legacyMedia;
    return bytes == null
        ? null
        : CachedResponse(base64Encode(bytes), DateTime.utc(2026, 12, 10));
  }
}

class _PreparedEditorMedia extends Fake implements FlightsRepository {
  _PreparedEditorMedia(this.api, this.flight);

  @override
  final OperationsApi api;
  Map<String, dynamic> flight;
  final reads = <FlightMedia>[];
  OperationsException? failure;
  VoidCallback? afterRead;

  @override
  Future<FlightRead?> cachedDetail(String id) async =>
      FlightRead(flight, fromCache: true);

  @override
  Future<FlightMediaBytes> fetchMedia(
    Map<String, dynamic> flight,
    FlightMedia media,
  ) async {
    reads.add(media);
    if (failure case final error?) throw error;
    afterRead?.call();
    return FlightMediaBytes(_pdfBytes, media.contentType);
  }
}

class _FilePickerFixture extends FilePickerPlatform {
  _FilePickerFixture({this.supportsSaveFileFromStream = false});

  @override
  final bool supportsSaveFileFromStream;
  var save = Completer<Uri?>();
  Uint8List? bytes;
  String? name;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) {
    expect(mimeType, 'application/pdf');
    this.bytes = bytes;
    name = fileName;
    return save.future;
  }

  @override
  Future<Uri?> saveFileFromStream({
    required String fileName,
    required Stream<Uint8List> data,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(mimeType, 'application/pdf');
    name = fileName;
    bytes = null;
    final destination = await save.future;
    if (destination == null) return null;
    await for (final chunk in data) {
      bytes = chunk;
    }
    return destination;
  }
}

class _PrintingFixture {
  _PrintingFixture({this.automaticRaster = true, this.canPrint = false}) {
    _messenger.setMockMethodCallHandler(_channel, _handle);
    addTearDown(() => _messenger.setMockMethodCallHandler(_channel, null));
  }

  static const _channel = MethodChannel('net.nfet.printing');
  final _messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final rasterized = Completer<void>();
  final shared = <Map<Object?, Object?>>[];
  final bool automaticRaster;
  final bool canPrint;
  Uint8List? rendered;
  int? _rasterJob;
  int rasterRequests = 0;
  int shareResult = 1;

  Future<Object?> _handle(MethodCall call) async {
    switch (call.method) {
      case 'printingInfo':
        return {'canRaster': true, 'canPrint': canPrint, 'canShare': true};
      case 'rasterPdf':
        rendered = call.arguments['doc'] as Uint8List;
        _rasterJob = call.arguments['job'] as int;
        rasterRequests++;
        if (automaticRaster) unawaited(_completeRaster());
        return null;
      case 'sharePdf':
        shared.add(call.arguments as Map<Object?, Object?>);
        return shareResult;
    }
    fail('Unexpected printing action ${call.method}');
  }

  Future<void> _completeRaster() async {
    final job = _rasterJob!;
    await _emitPage(job);
    await _emit('onPageRasterEnd', {'job': job});
  }

  Future<void> emitPage() => _emitPage(_rasterJob!);

  Future<void> _emitPage(int job) async {
    await _emit('onPageRasterized', {
      'job': job,
      'width': 2,
      'height': 2,
      'image': Uint8List.fromList(List.filled(16, 255)),
    });
    if (!rasterized.isCompleted) rasterized.complete();
  }

  Future<void> finishRaster({String? error}) =>
      _emit('onPageRasterEnd', {'job': _rasterJob, 'error': ?error});

  Future<void> _emit(String method, Map<String, Object?> arguments) =>
      _messenger.handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, arguments),
        ),
        (_) {},
      );
}

final _pdfBytes = base64Decode(
  'JVBERi0xLjQKMSAwIG9iago8PCAvVHlwZSAvQ2F0YWxvZyAvUGFnZXMgMiAwIFIgPj4KZW5kb2JqCjIgMCBvYmoKPDwgL1R5cGUgL1BhZ2VzIC9LaWRzIFszIDAgUl0gL0NvdW50IDEgPj4KZW5kb2JqCjMgMCBvYmoKPDwgL1R5cGUgL1BhZ2UgL1BhcmVudCAyIDAgUiAvTWVkaWFCb3ggWzAgMCAyMTYgMTQ0XSAvUmVzb3VyY2VzIDw8IC9Gb250IDw8IC9GMSA0IDAgUiA+PiA+PiAvQ29udGVudHMgNSAwIFIgPj4KZW5kb2JqCjQgMCBvYmoKPDwgL1R5cGUgL1ZvbnQgL1N1YnR5cGUgL1R5cGUxIC9CYXNlRm9udCAvSGVsdmV0aWNhID4+CmVuZG9iago1IDAgb2JqCjw8IC9MZW5ndGggNDggPj4Kc3RyZWFtCkJUIC9GMSAxMiBUZiAzNiA5MCBUZCAoRml4dHVyZSBXb3JrIE9yZGVyKSBUaiBFVAplbmRzdHJlYW0KZW5kb2JqCnhyZWYKMCA2CjAwMDAwMDAwMDAgNjU1MzUgZiAKMDAwMDAwMDAwOSAwMDAwMCBuIAowMDAwMDAwMDU4IDAwMDAwIG4gCjAwMDAwMDAxMTUgMDAwMDAgbiAKMDAwMDAwMDI0MSAwMDAwMCBuIAowMDAwMDAwMzExIDAwMDAwIG4gCnRyYWlsZXIKPDwgL1NpemUgNiAvUm9vdCAxIDAgUiA+PgpzdGFydHhyZWYKNDA5CiUlRU9GCg==',
);
