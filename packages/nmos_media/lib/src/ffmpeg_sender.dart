/// FFmpeg Sender management: one FFmpeg process per Sender, dynamic start/stop,
/// stderr capture, real SDP generation and cleanup.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nmos_core/nmos_core.dart';

/// Configuration for a desktop FFmpeg Sender.
class SenderMediaConfig {
  const SenderMediaConfig({
    required this.sourceIp,
    required this.destinationIp,
    required this.destinationPort,
    required this.sourcePort,
    this.width = 640,
    this.height = 360,
    this.frameRate = 30,
    this.bitrate = '1M',
    this.gop = 30,
    this.preset = 'ultrafast',
    this.tune = 'zerolatency',
    this.ttl = 1,
    this.packetSize = 1200,
    this.pattern = 'testsrc2',
    this.localVideoPath,
    this.ffmpegPath = 'ffmpeg',
    this.extraInputArgs = const [],
  });

  final String sourceIp;
  final String destinationIp;
  final int destinationPort;
  final int sourcePort;
  final int width;
  final int height;
  final int frameRate;
  final String bitrate;
  final int gop;
  final String preset;
  final String tune;
  final int ttl;
  final int packetSize;
  final String pattern; // testsrc2 | testsrc | smptebars etc.
  final String? localVideoPath; // when set, loop the local file instead
  final String ffmpegPath;
  final List<String> extraInputArgs;

  bool get usesLocalFile =>
      localVideoPath != null && localVideoPath!.trim().isNotEmpty;

  /// Builds the FFmpeg argument array (never passed through a shell).
  List<String> buildArguments(String sdpPath) {
    final url = 'rtp://$destinationIp:$destinationPort'
        '?ttl=$ttl'
        '&localaddr=$sourceIp'
        '&localrtpport=$sourcePort'
        '&localrtcpport=${sourcePort + 1}'
        '&pkt_size=$packetSize';
    final args = <String>[
      '-nostdin',
      '-hide_banner',
      '-loglevel',
      'warning',
      '-re',
    ];
    if (usesLocalFile) {
      args.addAll([
        '-stream_loop',
        '-1',
        '-i',
        localVideoPath!,
      ]);
    } else {
      args.addAll([
        '-f',
        'lavfi',
        '-i',
        '$pattern=size=${width}x$height:rate=$frameRate',
      ]);
    }
    args.addAll(extraInputArgs);
    args.addAll([
      '-an',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-preset',
      preset,
      '-tune',
      tune,
      '-b:v',
      bitrate,
      '-g',
      '$gop',
      '-f',
      'rtp',
      '-sdp_file',
      sdpPath,
      url,
    ]);
    return args;
  }

  List<String> describeCommand(String sdpPath) =>
      [ffmpegPath, ...buildArguments(sdpPath)];
}

class FfmpegSenderStatus {
  const FfmpegSenderStatus({
    required this.running,
    this.pid,
    this.startedAt,
    this.lastExitCode,
    this.error,
  });

  final bool running;
  final int? pid;
  final DateTime? startedAt;
  final int? lastExitCode;
  final String? error;
}

/// Manages one FFmpeg Sender process.
class FfmpegSender {
  FfmpegSender({
    required this.id,
    required this.workDirectory,
    this.log,
    this.onUnexpectedExit,
    this.onStatusChanged,
  });

  final String id;
  final Directory workDirectory;
  final LogSink? log;
  final void Function(String id, int exitCode)? onUnexpectedExit;
  final void Function(String id)? onStatusChanged;

  Process? _process;
  StreamSubscription<String>? _stderrSub;
  final List<String> _recentLogs = [];
  String? _sdp;
  String? _sdpPath;
  DateTime? _startedAt;
  bool _stopping = false;
  int? _lastExitCode;
  String? _error;

  bool get isRunning => _process != null;
  String? get sdp => _sdp;
  String? get sdpPath => _sdpPath;
  List<String> get recentLogs => List.unmodifiable(_recentLogs);
  FfmpegSenderStatus get status => FfmpegSenderStatus(
        running: isRunning,
        pid: _process?.pid,
        startedAt: _startedAt,
        lastExitCode: _lastExitCode,
        error: _error,
      );

  /// Starts FFmpeg and waits for the real generated SDP file.
  ///
  /// Throws [SenderStartException] if FFmpeg exits early or produces no SDP.
  Future<String> start(SenderMediaConfig config) async {
    await stop();
    await workDirectory.create(recursive: true);
    final sdpFile = File('${workDirectory.path}${Platform.pathSeparator}sender-$id.sdp');
    if (await sdpFile.exists()) {
      await sdpFile.delete();
    }
    _sdpPath = sdpFile.path;
    _sdp = null;
    _lastExitCode = null;
    _error = null;
    _stopping = false;
    _recentLogs.clear();

    final args = config.buildArguments(sdpFile.path);
    log?.info('FFMPEG', 'Starting sender $id: ${config.ffmpegPath} ${args.join(' ')}');

    Process process;
    try {
      process = await Process.start(config.ffmpegPath, args);
    } on Object catch (e) {
      _error = 'Failed to start FFmpeg (${config.ffmpegPath}): $e';
      log?.error('FFMPEG', _error!);
      throw SenderStartException(_error!);
    }
    _process = process;
    _startedAt = DateTime.now();
    onStatusChanged?.call(id);

    _stderrSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) return;
      _recentLogs.add(trimmed);
      if (_recentLogs.length > 100) _recentLogs.removeAt(0);
      log?.debug('FFMPEG[$id]', trimmed);
    });
    process.stdout.drain<void>().ignore();

    unawaited(process.exitCode.then((code) {
      _lastExitCode = code;
      final wasStopping = _stopping;
      if (identical(_process, process)) {
        _process = null;
      }
      if (!wasStopping && code != 0) {
        _error = 'FFmpeg exited unexpectedly with code $code';
        log?.error('FFMPEG', '$id: $_error');
        onUnexpectedExit?.call(id, code);
      }
      onStatusChanged?.call(id);
    }));

    // Wait for the SDP file generated by FFmpeg itself.
    final deadline = DateTime.now().add(const Duration(seconds: 6));
    while (DateTime.now().isBefore(deadline)) {
      if (process.hashCode != _process?.hashCode) {
        // Process exited.
        final detail = _recentLogs.isEmpty ? '' : ': ${_recentLogs.join(' | ')}';
        _error = 'FFmpeg exited before generating SDP (code $_lastExitCode)$detail';
        throw SenderStartException(_error!);
      }
      if (await sdpFile.exists() && await sdpFile.length() > 0) {
        final text = await sdpFile.readAsString();
        if (text.contains('m=video') && text.contains('a=rtpmap:')) {
          _sdp = text;
          log?.info('FFMPEG', 'Sender $id SDP generated (${text.length} bytes)');
          onStatusChanged?.call(id);
          return text;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    _error = 'Timed out waiting for FFmpeg to generate SDP';
    await stop();
    throw SenderStartException(_error!);
  }

  Future<void> stop() async {
    _stopping = true;
    await _stderrSub?.cancel();
    _stderrSub = null;
    final process = _process;
    _process = null;
    if (process != null) {
      try {
        process.kill(ProcessSignal.sigterm);
      } on Object {
        try {
          process.kill();
        } on Object {
          // ignore
        }
      }
      try {
        await process.exitCode.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        process.kill(ProcessSignal.sigkill);
        try {
          await process.exitCode.timeout(const Duration(seconds: 2));
        } on Object {
          // ignore
        }
      }
    }
    _startedAt = null;
    _sdp = null;
    final path = _sdpPath;
    if (path != null) {
      final file = File(path);
      if (await file.exists()) {
        try {
          await file.delete();
        } on Object {
          // ignore
        }
      }
    }
    onStatusChanged?.call(id);
  }
}

class SenderStartException implements Exception {
  SenderStartException(this.message);

  final String message;

  @override
  String toString() => 'SenderStartException: $message';
}

/// Verifies FFmpeg is available and reports the version line.
Future<String?> probeFfmpeg(String ffmpegPath) async {
  try {
    final result = await Process.run(ffmpegPath, ['-version'], runInShell: false);
    if (result.exitCode != 0) return null;
    final firstLine = '${result.stdout}'.split('\n').first.trim();
    return firstLine.isEmpty ? null : firstLine;
  } on Object {
    return null;
  }
}
