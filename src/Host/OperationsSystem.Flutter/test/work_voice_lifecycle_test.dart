import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:operations_system_flutter/features/work/work_voice.dart';

void main() {
  testWidgets('backgrounding discards an active recording', (tester) async {
    final record = _RecordingFixture();
    await _open(tester, (context) async {
      await recordWorkVoice(context);
    });
    await record.start(tester);
    expect(find.text('Stop recording'), findsOneWidget);

    await _appState('paused');
    await record.waitForDiscard(tester);
    await _appState('resumed');
    await tester.pumpAndSettle();

    expect(record.calls.where((method) => method == 'cancel'), hasLength(1));
    expect(record.calls, isNot(contains('stop')));
    expect(find.text('Start recording'), findsOneWidget);
    expect(find.text('Use recording'), findsNothing);
    await _close(tester);
  });

  testWidgets('an interrupted native start is discarded after it settles', (
    tester,
  ) async {
    final record = _RecordingFixture()..holdStart = Completer<void>();
    await _open(tester, (context) async {
      await recordWorkVoice(context);
    });
    await record.start(tester);
    expect(find.text('Preparing recording'), findsOneWidget);

    await _appState('paused');
    await _appState('resumed');
    expect(record.calls, isNot(contains('cancel')));
    record.holdStart!.complete();
    await record.waitForDiscard(tester);
    await tester.pumpAndSettle();

    expect(record.calls.where((method) => method == 'cancel'), hasLength(1));
    expect(record.calls, isNot(contains('stop')));
    expect(find.text('Start recording'), findsOneWidget);
    expect(find.text('Use recording'), findsNothing);
    await _close(tester);
  });

  testWidgets('a completed voice note remains available after backgrounding', (
    tester,
  ) async {
    final record = _RecordingFixture();
    Object? attachment;
    await _open(tester, (context) async {
      attachment = await recordWorkVoice(context);
    });
    await record.start(tester);
    await tester.tap(find.text('Stop recording'));
    await _waitFor(
      tester,
      () => find.text('Use recording').evaluate().isNotEmpty,
      () => 'Finished fixture audio did not become available. ${record.calls}',
    );

    await _appState('paused');
    await _appState('resumed');
    await tester.pumpAndSettle();
    expect(find.text('Use recording'), findsOneWidget);
    expect(record.calls.where((method) => method == 'stop'), hasLength(1));
    expect(record.calls, isNot(contains('cancel')));

    await tester.tap(find.text('Use recording'));
    await tester.pumpAndSettle();
    expect(attachment, isA<Map<String, Object?>>());
    await _close(tester);
  });

  testWidgets(
    'voice playback waits, seeks while paused and stops when hidden',
    (tester) async {
      final audio = _PlaybackFixture()
        ..duration = const Duration(minutes: 2)
        ..holdResume = Completer<void>()
        ..holdFirstStop = Completer<void>();
      final navigator = await _openPreview(tester);
      await tester.tap(find.text('Play voice note'));
      await tester.pump();
      expect(audio.sources, [audio.players.single]);

      unawaited(
        _showPreview(
          tester.element(find.text('Test voice note')),
          'Second note',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Play voice note'));
      await tester.pump();
      expect(audio.sources, [audio.players.first]);

      audio.holdResume!.complete();
      await tester.pump();
      expect(audio.calls.where((method) => method == 'stop'), hasLength(1));
      expect(audio.sources, [audio.players.first]);

      audio.holdFirstStop!.complete();
      await tester.pump();
      await tester.pump();
      expect(audio.sources, audio.players);
      expect(find.text('Playing'), findsOneWidget);
      expect(find.text('00:00 / 02:00'), findsOneWidget);

      await tester.tap(find.text('Pause playback'));
      await tester.pumpAndSettle();
      expect(find.text('Paused'), findsOneWidget);
      expect(audio.calls.where((method) => method == 'pause'), hasLength(1));
      expect(audio.calls.where((method) => method == 'stop'), hasLength(1));

      final timeline = find.byType(Slider);
      await tester.tapAt(tester.getCenter(timeline));
      await tester.pumpAndSettle();
      expect(audio.seeks.single, closeTo(60000, 1000));
      expect(tester.widget<Slider>(timeline).value, audio.seeks.single);

      await tester.tap(find.text('Resume playback'));
      await tester.pumpAndSettle();
      expect(find.text('Playing'), findsOneWidget);
      expect(audio.sources, audio.players);

      await _appState('paused');
      await _appState('resumed');
      await tester.pumpAndSettle();

      expect(audio.calls.where((method) => method == 'stop'), hasLength(2));
      expect(audio.calls.where((method) => method == 'resume'), hasLength(3));
      expect(find.text('Ready to play'), findsOneWidget);
      expect(find.text('Playing'), findsNothing);
      expect(timeline, findsNothing);

      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('Ready to play'), findsOneWidget);
      expect(find.text('Playing'), findsNothing);

      await tester.tap(find.text('Play voice note'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pause playback'));
      await tester.pumpAndSettle();
      await _appState('paused');
      await _appState('resumed');
      await tester.pumpAndSettle();
      expect(find.text('Ready to play'), findsOneWidget);
      expect(audio.calls.where((method) => method == 'stop'), hasLength(3));
      await _close(tester);
    },
  );
}

Future<GlobalKey<NavigatorState>> _openPreview(WidgetTester tester) =>
    _open(tester, (context) => _showPreview(context, 'Test voice note'));

Future<void> _showPreview(BuildContext context, String title) => showWorkAudio(
  context,
  Uint8List.fromList([1, 2, 3]),
  title: title,
  contentType: 'audio/mp4',
);

Future<GlobalKey<NavigatorState>> _open(
  WidgetTester tester,
  Future<void> Function(BuildContext context) open,
) async {
  await _appState('resumed');
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(open(context)),
            child: const Text('Open voice'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open voice'));
  await tester.pumpAndSettle();
  return navigator;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

Future<void> _appState(String state) async {
  await _messenger.handlePlatformMessage(
    SystemChannels.lifecycle.name,
    const StringCodec().encodeMessage('AppLifecycleState.$state'),
    (_) {},
  );
}

void _mock(String name, Future<Object?> Function(MethodCall) handle) {
  final channel = MethodChannel(name);
  _messenger.setMockMethodCallHandler(channel, handle);
  addTearDown(() => _messenger.setMockMethodCallHandler(channel, null));
}

Future<Object?> _listen(MethodCall _) async => null;

class _RecordingFixture {
  _RecordingFixture() {
    _mock('plugins.flutter.io/path_provider', (_) async => directory.path);
    _mock('com.llfbandit.record/messages', (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'create':
          _mock(
            'com.llfbandit.record/events/${call.arguments['recorderId']}',
            _listen,
          );
        case 'hasPermission':
          return true;
        case 'isRecording':
          return false;
        case 'start':
          output = File(call.arguments['path'] as String);
          await holdStart?.future;
        case 'stop':
          output.writeAsBytesSync([0, 0, 0, 12, ...'ftypM4A '.codeUnits]);
          return output.path;
      }
      return null;
    });
    addTearDown(() => directory.deleteSync(recursive: true));
  }

  final directory = Directory.systemTemp.createTempSync('work-voice-test-');
  final calls = <String>[];
  late File output;
  Completer<void>? holdStart;

  Future<void> start(WidgetTester tester) async {
    await tester.tap(find.text('Start recording'));
    await _waitFor(
      tester,
      () => calls.contains('start'),
      () => 'Start was not called. $calls',
    );
    await tester.pump();
  }

  Future<void> waitForDiscard(WidgetTester tester) => _waitFor(
    tester,
    () => !output.parent.existsSync(),
    () => 'Interrupted recording directory was not removed. $calls',
  );
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition,
  String Function() failure,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail(failure());
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
}

class _PlaybackFixture {
  _PlaybackFixture() {
    _mock('xyz.luan/audioplayers.global', _listen);
    _mock('xyz.luan/audioplayers.global/events', _listen);
    _mock('xyz.luan/audioplayers', (call) async {
      calls.add(call.method);
      final id = call.arguments['playerId'] as String;
      final eventChannel = 'xyz.luan/audioplayers/events/$id';
      switch (call.method) {
        case 'create':
          players.add(id);
          _mock(eventChannel, _listen);
        case 'setSourceBytes':
          sources.add(id);
          await _event(eventChannel, 'audio.onPrepared', true);
          if (duration case final value?) {
            await _event(
              eventChannel,
              'audio.onDuration',
              value.inMilliseconds,
            );
          }
        case 'resume':
          if (id == players.first) await holdResume?.future;
        case 'stop':
          if (id == players.first) await holdFirstStop?.future;
        case 'seek':
          seeks.add(call.arguments['position'] as int);
          await _event(eventChannel, 'audio.onSeekComplete');
      }
      return null;
    });
  }

  final calls = <String>[];
  final players = <String>[];
  final sources = <String>[];
  final seeks = <int>[];
  Duration? duration;
  Completer<void>? holdResume;
  Completer<void>? holdFirstStop;

  Future<void> _event(String channel, String event, [Object? value]) =>
      _messenger.handlePlatformMessage(
        channel,
        const StandardMethodCodec().encodeSuccessEnvelope({
          'event': event,
          'value': value,
        }),
        (_) {},
      );
}
