import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'work_fields.dart';
import 'work_media.dart';
import 'work_rules.dart';

Future<WorkJson?> recordWorkVoice(BuildContext context) =>
    openWorkPage<WorkJson>(context, const _RecordVoicePage());

Future<void> showWorkAudio(
  BuildContext context,
  Uint8List bytes, {
  required String title,
  required String contentType,
}) => openWorkPage<void>(
  context,
  _WorkAudioPage(bytes: bytes, title: title, contentType: contentType),
);

abstract class _VoicePageState<T extends StatefulWidget> extends State<T> {
  // Route transitions can overlap while the previous page is stopping audio.
  static _VoicePageState? _owner;

  late final AppLifecycleListener _lifecycle;
  late bool _appVisible;
  ModalRoute<dynamic>? _route;
  bool _routeCurrent = false;
  bool _closing = false;
  int _activityRevision = 0;
  Future<void>? _operation;
  Completer<void>? _released;

  bool get working => _operation != null;
  bool get _active => !_closing && _appVisible && _routeCurrent;

  @override
  void initState() {
    super.initState();
    _appVisible = _isVisible(WidgetsBinding.instance.lifecycleState);
    _lifecycle = AppLifecycleListener(onStateChange: _appStateChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wasActive = _active;
    _route = ModalRoute.of(context);
    _routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    if (wasActive && !_active) _becameInactive();
  }

  static bool _isVisible(AppLifecycleState? state) => switch (state) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => false,
    _ => true,
  };

  void _appStateChanged(AppLifecycleState state) {
    final wasActive = _active;
    _appVisible = _isVisible(state);
    if (wasActive && !_active) _becameInactive();
  }

  void _becameInactive() {
    _activityRevision++;
    stopActiveMedia();
  }

  bool isCurrentActivity(int revision) =>
      _active && (_route?.isCurrent ?? true) && revision == _activityRevision;

  Future<void> _startWhenAvailable(
    Future<void> Function(int revision) action,
    int revision,
  ) async {
    while (isCurrentActivity(revision)) {
      final owner = _owner;
      if (owner == null) {
        _owner = this;
        _released = Completer<void>();
      } else if (owner != this) {
        await owner._released!.future;
        continue;
      }
      await action(revision);
      return;
    }
  }

  void _releaseOwnership() {
    if (_owner != this) return;
    _owner = null;
    _released?.complete();
    _released = null;
  }

  void _releaseWhenIdle() {
    if (!_closing && !working && !hasActiveMedia) _releaseOwnership();
  }

  Future<void> runMedia(
    Future<void> Function(int revision) action, {
    bool stopping = false,
  }) async {
    if (working ||
        _closing ||
        (!stopping && !isCurrentActivity(_activityRevision))) {
      return;
    }
    final revision = _activityRevision;
    final operation = stopping
        ? action(revision)
        : _startWhenAvailable(action, revision);
    setState(() {
      _operation = operation;
    });
    try {
      await operation;
    } finally {
      if (!_closing) {
        setState(() => _operation = null);
        if (!_active) stopActiveMedia();
        _releaseWhenIdle();
      }
    }
  }

  void stopActiveMedia();
  Future<void> closeMedia();
  bool get hasActiveMedia;

  Future<void> _close() async {
    try {
      await _operation;
    } finally {
      try {
        await closeMedia();
      } finally {
        _releaseOwnership();
      }
    }
  }

  @override
  void dispose() {
    _closing = true;
    _lifecycle.dispose();
    unawaited(_close());
    super.dispose();
  }
}

class _RecordVoicePage extends StatefulWidget {
  const _RecordVoicePage();

  @override
  State<_RecordVoicePage> createState() => _RecordVoicePageState();
}

class _RecordVoicePageState extends _VoicePageState<_RecordVoicePage> {
  final recorder = AudioRecorder();
  final elapsed = Stopwatch();
  Directory? temporary;
  Timer? ticker;
  bool recording = false;
  WorkJson? result;
  String? error;
  String? path;

  @override
  bool get hasActiveMedia => recording;

  Future<void> _start() => runMedia(_startRecording);

  Future<void> _startRecording(int revision) async {
    setState(() => error = null);
    var startRequested = false;
    try {
      final allowed = await recorder.hasPermission();
      if (!isCurrentActivity(revision)) return;
      if (!allowed) {
        setState(
          () => error = 'Microphone access is required. Allow it in device settings, then try again.',
        );
        return;
      }
      final directory = await getTemporaryDirectory();
      if (!isCurrentActivity(revision)) return;
      final session = temporary = await directory.createTemp('nags-voice-');
      if (!isCurrentActivity(revision)) return;
      final name = '${session.path}/voice-note.m4a';
      path = name;
      startRequested = true;
      await recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          sampleRate: 44100,
          bitRate: 64000,
          numChannels: 1,
        ),
        path: name,
      );
      if (!isCurrentActivity(revision)) return;
      elapsed
        ..reset()
        ..start();
      setState(() {
        recording = true;
        result = null;
      });
      ticker = Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(_tick()),
      );
    } on Exception {
      if (isCurrentActivity(revision)) {
        setState(
          () => error = 'The microphone could not start. Check device access and try again.',
        );
      }
    } finally {
      if (!recording) {
        if (startRequested) {
          await _discardCapture();
        } else {
          await _removeTemporary();
        }
      }
    }
  }

  Future<void> _tick() async {
    if (!mounted || !recording || working) return;
    setState(() {});
    final current = path;
    if (current == null) return;
    try {
      final size = await File(current).length();
      if (size >= 25 * 1024 * 1024 && current == path) {
        await _finish();
      }
    } on FileSystemException {
      // An active recorder may not have finished creating its output file.
    }
  }

  Future<void> _finish() async {
    if (recording) await runMedia(_finishRecording);
  }

  Future<void> _finishRecording(int revision) async {
    ticker?.cancel();
    elapsed.stop();
    setState(() => recording = false);
    var stopped = false;
    try {
      final location = await recorder.stop();
      stopped = true;
      if (!isCurrentActivity(revision)) return;
      if (location == null) {
        throw const FormatException('No voice note was recorded.');
      }
      final voice = File(location);
      final size = await voice.length();
      if (size == 0 || size > 25 * 1024 * 1024) {
        throw const FormatException(
          'The voice note is empty or exceeds 25 MB.',
        );
      }
      final bytes = await voice.readAsBytes();
      if (!isCurrentActivity(revision)) return;
      final attachment = createWorkAttachment('voice-note.m4a', bytes);
      setState(() => result = attachment);
    } on FormatException catch (failure) {
      if (isCurrentActivity(revision)) setState(() => error = failure.message);
    } on Exception {
      if (isCurrentActivity(revision)) {
        setState(() => error = 'Could not read the recording. Try again.');
      }
    } finally {
      if (!isCurrentActivity(revision) && result == null) elapsed.reset();
      if (stopped) {
        await _removeTemporary();
      } else {
        await _discardCapture();
      }
    }
  }

  Future<void> _removeTemporary() async {
    final directory = temporary;
    temporary = null;
    path = null;
    if (directory == null) return;
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // The operating system can purge this private cache directory.
    }
  }

  Future<void> _discardCapture() async {
    try {
      await recorder.cancel();
    } on Exception {
      // The platform can already have closed the microphone on interruption.
    } finally {
      await _removeTemporary();
    }
  }

  @override
  void stopActiveMedia() {
    if (!recording) return;
    unawaited(
      runMedia((_) async {
        ticker?.cancel();
        elapsed
          ..stop()
          ..reset();
        setState(() => recording = false);
        await _discardCapture();
      }, stopping: true),
    );
  }

  @override
  Future<void> closeMedia() async {
    ticker?.cancel();
    if (recording) await _discardCapture();
    try {
      await recorder.dispose();
    } on Exception {
      // The platform can already have released the recorder.
    }
  }

  @override
  Widget build(BuildContext context) {
    final seconds = elapsed.elapsed.inSeconds;
    final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
    final remainder = (seconds % 60).toString().padLeft(2, '0');
    final note = result;
    return WorkFormScaffold(
      title: 'Voice note',
      busy: working,
      busyLabel: 'Preparing recording',
      submitLabel: recording
          ? 'Stop recording'
          : note != null
          ? 'Use recording'
          : 'Start recording',
      onSubmit: recording
          ? _finish
          : note != null
          ? () => Navigator.pop(context, note)
          : _start,
      body: WorkFormBody(
        error: error,
        children: [
          _AudioStatus(
            label: recording
                ? 'Recording'
                : note != null
                ? 'Ready to attach'
                : 'Ready to record',
            icon: recording
                ? Icons.fiber_manual_record
                : Icons.mic_none_rounded,
            recording: recording,
            duration: '$minutes:$remainder',
          ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: working
                        ? null
                        : () => showWorkAudio(
                            context,
                            workAttachmentBytes(note),
                            title: workLabel(context, 'Voice note'),
                            contentType: 'audio/mp4',
                          ),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(workLabel(context, 'Listen')),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: working ? null : _start,
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(workLabel(context, 'Record again')),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _WorkAudioPage extends StatefulWidget {
  const _WorkAudioPage({
    required this.bytes,
    required this.title,
    required this.contentType,
  });
  final Uint8List bytes;
  final String title;
  final String contentType;

  @override
  State<_WorkAudioPage> createState() => _WorkAudioPageState();
}

enum _Playback { ready, playing, paused }

class _WorkAudioPageState extends _VoicePageState<_WorkAudioPage> {
  final player = AudioPlayer();
  late final StreamSubscription<void> _completion;
  late final StreamSubscription<Duration> _positions;
  late final StreamSubscription<Duration> _durations;
  int _completionCount = 0;
  _Playback _playback = _Playback.ready;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double? _scrubMilliseconds;
  String? error;

  @override
  bool get hasActiveMedia => _playback != _Playback.ready;

  @override
  void initState() {
    super.initState();
    player.positionUpdater = TimerPositionUpdater(
      interval: const Duration(milliseconds: 250),
      getPosition: player.getCurrentPosition,
    );
    _positions = player.onPositionChanged.listen((position) {
      if (_active && hasActiveMedia && _scrubMilliseconds == null) {
        setState(() => _position = position);
      }
    });
    _durations = player.onDurationChanged.listen((duration) {
      if (_active && duration > Duration.zero) {
        setState(() => _duration = duration);
      }
    }, onError: (Object _) {});
    _completion = player.onPlayerComplete.listen((_) {
      _completionCount++;
      _resetTimeline();
      _releaseWhenIdle();
    }, onError: (Object _) {});
  }

  Future<void> _toggle() => runMedia(_changePlayback);

  Future<void> _changePlayback(int revision) async {
    setState(() => error = null);
    final completions = _completionCount;
    final pause = _playback == _Playback.playing;
    try {
      if (pause) {
        await player.pause();
      } else {
        if (_playback == _Playback.ready) {
          await player.setSource(
            BytesSource(widget.bytes, mimeType: widget.contentType),
          );
        }
        if (!isCurrentActivity(revision)) {
          await _stopPlayback();
          return;
        }
        await player.resume();
      }
      if (!isCurrentActivity(revision) || completions != _completionCount) {
        await _stopPlayback();
        return;
      }
      setState(() => _playback = pause ? _Playback.paused : _Playback.playing);
    } on Exception {
      await _stopPlayback();
      if (isCurrentActivity(revision)) {
        setState(() => error = 'This voice note could not be played.');
      }
    }
  }

  Future<void> _seek(double milliseconds) => runMedia((revision) async {
    final target = Duration(milliseconds: milliseconds.round());
    final completions = _completionCount;
    setState(() => error = null);
    try {
      await player.seek(target);
      if (!isCurrentActivity(revision)) {
        await _stopPlayback();
      } else if (completions == _completionCount) {
        setState(() => _position = target);
      }
    } on Exception {
      if (isCurrentActivity(revision)) {
        setState(() => error = 'Could not seek in this voice note.');
      } else {
        await _stopPlayback();
      }
    } finally {
      if (!_closing) setState(() => _scrubMilliseconds = null);
    }
  });

  void _resetTimeline() {
    if (_closing) return;
    setState(() {
      _playback = _Playback.ready;
      _position = Duration.zero;
      _scrubMilliseconds = null;
    });
  }

  Future<void> _stopPlayback() async {
    _resetTimeline();
    try {
      await player.stop();
    } on Exception {
      // The platform can already have stopped playback on interruption.
    }
  }

  @override
  void stopActiveMedia() {
    if (hasActiveMedia) {
      unawaited(runMedia((_) => _stopPlayback(), stopping: true));
    }
  }

  @override
  Future<void> closeMedia() async {
    await Future.wait([
      _completion.cancel(),
      _positions.cancel(),
      _durations.cancel(),
    ]);
    try {
      await player.dispose();
    } on Exception {
      // The platform can already have released the player.
    }
  }

  @override
  Widget build(BuildContext context) => WorkFormScaffold(
    title: widget.title,
    busy: working,
    busyLabel: 'Working with attachment',
    submitLabel: switch (_playback) {
      _Playback.ready => 'Play voice note',
      _Playback.playing => 'Pause playback',
      _Playback.paused => 'Resume playback',
    },
    onSubmit: _toggle,
    body: WorkFormBody(
      error: error,
      children: [
        _AudioStatus(
          label: switch (_playback) {
            _Playback.ready => 'Ready to play',
            _Playback.playing => 'Playing',
            _Playback.paused => 'Paused',
          },
          icon: _playback == _Playback.playing
              ? Icons.graphic_eq
              : Icons.audio_file_outlined,
        ),
        if (hasActiveMedia && _duration > Duration.zero) _timeline(context),
      ],
    ),
  );

  Widget _timeline(BuildContext context) {
    final maximum = _duration.inMilliseconds.toDouble();
    final current = (_scrubMilliseconds ?? _position.inMilliseconds)
        .clamp(0, maximum)
        .toDouble();
    String playTime(double milliseconds) {
      final seconds = milliseconds ~/ 1000;
      final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
      final remainder = (seconds % 60).toString().padLeft(2, '0');
      return '$minutes:$remainder';
    }

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          Semantics(
            label: workLabel(context, 'Playback position'),
            child: Slider(
              value: current,
              max: maximum,
              semanticFormatterCallback: playTime,
              onChanged: working
                  ? null
                  : (value) => setState(() => _scrubMilliseconds = value),
              onChangeEnd: _seek,
            ),
          ),
          ExcludeSemantics(
            child: Text('${playTime(current)} / ${playTime(maximum)}'),
          ),
        ],
      ),
    );
  }
}

class _AudioStatus extends StatelessWidget {
  const _AudioStatus({
    required this.label,
    required this.icon,
    this.recording = false,
    this.duration,
  });

  final String label;
  final IconData icon;
  final bool recording;
  final String? duration;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Icon(
              icon,
              size: 28,
              color: recording ? colors.error : colors.onSurfaceVariant,
            ),
            const SizedBox(height: 10),
            Semantics(
              liveRegion: true,
              child: Text(
                workLabel(context, label),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
            ),
            if (duration case final time?) ...[
              const SizedBox(height: 10),
              Semantics(
                label: workLabel(context, 'Recording duration'),
                value: time,
                excludeSemantics: true,
                child: Text(
                  time,
                  style: theme.textTheme.displaySmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
