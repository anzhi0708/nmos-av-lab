/// ReceiverPlayer: wraps one media_kit/libmpv playback instance for a Receiver.
///
/// Only the local MPEG-TS feed is opened by mpv.
library;

import 'dart:async';
import 'dart:io';

import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'package:nmos_core/nmos_core.dart';

/// Playback state kept strictly separate from IS-05 staged/active state.
enum PlaybackStatus { idle, connecting, playing, noSignal, error }

class PlaybackSnapshot {
  const PlaybackSnapshot({
    required this.status,
    this.detail,
    this.width,
    this.height,
    this.updatedAt,
  });

  final PlaybackStatus status;
  final String? detail;
  final int? width;
  final int? height;
  final DateTime? updatedAt;

  static const PlaybackSnapshot idle = PlaybackSnapshot(
    status: PlaybackStatus.idle,
  );

  bool get isPlaying => status == PlaybackStatus.playing;
}

class ReceiverPlayer {
  ReceiverPlayer({
    required this.receiverKey,
    required this.workDirectory,
    this.log,
    this.onStatusChanged,
    this.lowLatency = true,
  });

  final String receiverKey;
  final Directory workDirectory;
  final LogSink? log;
  final void Function(String receiverKey, PlaybackSnapshot snapshot)?
  onStatusChanged;
  final bool lowLatency;

  Player? _player;
  VideoController? _controller;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<PlayerLog>? _logSub;
  PlaybackSnapshot _snapshot = PlaybackSnapshot.idle;
  DateTime? lastFrameAt;
  bool _active = false;
  Future<void>? _optionsApplied;
  bool _disposed = false;

  PlaybackSnapshot get snapshot => _snapshot;
  VideoController? get controller => _controller;
  Object? get controllerRef => _controller;
  bool get hasPlayer => _player != null;

  void _emit(PlaybackStatus status, {String? detail}) {
    if (_disposed) return;
    _snapshot = PlaybackSnapshot(
      status: status,
      detail: detail,
      width: _player?.state.width,
      height: _player?.state.height,
      updatedAt: DateTime.now(),
    );
    onStatusChanged?.call(receiverKey, _snapshot);
  }

  void _ensurePlayer() {
    if (_player != null) return;
    MediaKit.ensureInitialized();
    final player = Player(
      configuration: PlayerConfiguration(
        title: 'NMOS AV Lab Receiver $receiverKey',
        logLevel: MPVLogLevel.info,
        bufferSize: lowLatency ? 1024 * 1024 : 32 * 1024 * 1024,
        protocolWhitelist: const ['file', 'udp'],
        osc: false,
        muted: true,
      ),
    );
    _player = player;
    _controller = VideoController(
      player,
      configuration: const VideoControllerConfiguration(
        enableHardwareAcceleration: false,
      ),
    );
    _optionsApplied = _applyLowLatencyOptions(player);
    _positionSub = player.stream.position.listen((position) {
      if (!_active ||
          position <= Duration.zero ||
          (player.state.width ?? 0) <= 0 ||
          (player.state.height ?? 0) <= 0) {
        return;
      }
      lastFrameAt = DateTime.now();
      if (!_snapshot.isPlaying) {
        log?.info(
          'PLAYER[$receiverKey]',
          'Decoded video: ${player.state.width}x${player.state.height} at $position',
        );
        _emit(PlaybackStatus.playing);
      }
    });
    _errorSub = player.stream.error.listen((message) {
      if (!_active || message.trim().isEmpty) return;
      log?.warning('PLAYER[$receiverKey]', message.trim());
      markError(message.trim());
    });
    _logSub = player.stream.log.listen((entry) {
      final text = entry.text.trim();
      if (text.isEmpty) return;
      final line = '[${entry.prefix}] [${entry.level}] $text';
      log?.debug('MPV[$receiverKey]', line);
    });
  }

  Future<void> _applyLowLatencyOptions(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    final options = <String, String>{
      'demuxer': 'lavf',
      'demuxer-lavf-format': 'mpegts',
      'demuxer-lavf-analyzeduration': '0.15',
      if (lowLatency) ...{
        'untimed': 'yes',
        'video-sync': 'desync',
        'hr-seek': 'no',
        'cache': 'no',
        'demuxer-readahead-secs': '0',
      },
    };
    for (final entry in options.entries) {
      try {
        await platform.setProperty(entry.key, entry.value);
      } on Object catch (e) {
        log?.debug(
          'PLAYER[$receiverKey]',
          'mpv option ${entry.key} failed: $e',
        );
      }
    }
  }

  Future<void> playStream(int port) async {
    if (_disposed) return;
    _ensurePlayer();
    lastFrameAt = null;
    _emit(PlaybackStatus.connecting, detail: 'Waiting for H264 video');
    await _optionsApplied;
    final host = InternetAddress.loopbackIPv4.address;
    final uri = 'udp://$host:$port?localaddr=$host&overrun_nonfatal=1';
    log?.info('PLAYER[$receiverKey]', 'Opening MPEG-TS $uri');
    _active = true;
    // Player.open creates a plaintext playlist. mpv refuses UDP entries
    // there. Load only our generated loopback URL directly instead.
    final native = _player!.platform as NativePlayer;
    await native.command(['loadfile', uri, 'replace']);
    await _player!.play();
  }

  void markError(String reason) {
    _emit(PlaybackStatus.error, detail: reason);
  }

  void markNoSignal(String reason) {
    if (!_active ||
        (_snapshot.status == PlaybackStatus.noSignal &&
            _snapshot.detail == reason)) {
      return;
    }
    _emit(PlaybackStatus.noSignal, detail: reason);
  }

  Future<void> stop() async {
    _active = false;
    await _player?.stop();
    lastFrameAt = null;
    _emit(PlaybackStatus.idle);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _positionSub?.cancel();
    await _errorSub?.cancel();
    _active = false;
    await _logSub?.cancel();
    try {
      await _player?.dispose();
    } on Object {
      // ignore
    }
    _player = null;
    _controller = null;
  }
}
