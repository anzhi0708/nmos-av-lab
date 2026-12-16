/// MediaEngine: unifies RtpRouter subscriptions, ReceiverPlayers and playback
/// state for all Receivers on a node.
library;

import 'dart:async';
import 'dart:io';

import 'package:nmos_core/nmos_core.dart';

import 'receiver_player.dart';
import 'h264_transport_stream.dart';
import 'rtp_router.dart';
import 'rtp_statistics.dart';
import 'sdp_rewriter.dart';

class ReceiverRuntime {
  ReceiverRuntime({
    required this.receiverId,
    required this.target,
    this.subscriptionId,
  });

  final String receiverId;
  final RtpTarget target;
  DateTime startedAt = DateTime.now();
  bool waitingForRtp = false;
  Future<void>? reopening;
  final String? subscriptionId;
}

class MediaEngine {
  MediaEngine({
    required this.workDirectory,
    this.log,
    RtpRouter? router,
    this.signalTimeout = const Duration(seconds: 2),
    this.lowLatency = true,
  }) : router = router ?? RtpRouter(log: log) {
    this.router.log = log;
  }

  final Directory workDirectory;
  final LogSink? log;
  final RtpRouter router;
  final Duration signalTimeout;
  final bool lowLatency;

  final Map<String, ReceiverRuntime> _runtimes = {};
  final Map<String, ReceiverPlayer> _players = {};
  final Map<String, PlaybackSnapshot> _snapshots = {};
  final Map<String, Timer> _watchdogs = {};
  final StreamController<Map<String, PlaybackSnapshot>> _stateController =
      StreamController<Map<String, PlaybackSnapshot>>.broadcast();
  bool _disposed = false;

  Stream<Map<String, PlaybackSnapshot>> get playbackStates =>
      _stateController.stream;

  Map<String, PlaybackSnapshot> get snapshots => Map.unmodifiable(_snapshots);

  PlaybackSnapshot snapshotFor(String receiverId) =>
      _snapshots[receiverId] ?? PlaybackSnapshot.idle;

  /// Returns the current media_kit VideoController for [receiverId], or null
  /// before the first activation. The UI casts this to VideoController.
  Object? controllerFor(String receiverId) =>
      _players[receiverId]?.controllerRef;

  /// Returns the RTP statistics for the subscription currently feeding
  /// [receiverId], or null when it is not subscribed.
  RtpStatisticsSnapshot? statsForReceiver(String receiverId) {
    final runtime = _runtimes[receiverId];
    if (runtime == null) return null;
    final subId = runtime.subscriptionId;
    if (subId == null) return null;
    return router.statisticsForSubscriptionId(subId)?.snapshot();
  }

  void _notifyState() {
    if (!_stateController.isClosed) {
      _stateController.add(Map.of(_snapshots));
    }
  }

  ReceiverPlayer _playerFor(String receiverId) {
    var player = _players[receiverId];
    if (player == null) {
      player = ReceiverPlayer(
        receiverKey: receiverId,
        workDirectory: workDirectory,
        log: log,
        lowLatency: lowLatency,
        onStatusChanged: (key, snapshot) {
          _snapshots[key] = snapshot;
          _notifyState();
        },
      );
      _players[receiverId] = player;
    }
    return player;
  }

  /// Activates a Receiver: subscribes to RTP, repackages H264 for loopback and starts libmpv on the local forwarded port.
  Future<void> activateReceiver(
    String receiverId,
    ReceiverActiveConfig active,
  ) async {
    if (_disposed) return;
    if (!active.isReceiving) {
      await disconnectReceiver(receiverId);
      return;
    }
    final sdp = active.transportFile.data;
    if (sdp == null || sdp.isEmpty) {
      throw NmosApiException(
        400,
        'Receiver activation requires a transport file',
      );
    }
    final params = active.transportParams.first;
    if (params.destinationPort is! int) {
      throw NmosApiException(
        400,
        'destination_port must resolve to an integer',
      );
    }
    final port = params.destinationPort as int;
    final interfaceIp = params.interfaceIp == 'auto'
        ? '0.0.0.0'
        : params.interfaceIp;
    final key = RtpSubscriptionKey(
      interfaceIp: interfaceIp,
      destinationAddress: params.multicastIp ?? interfaceIp,
      destinationPort: port,
      sourceAddress:
          params.sourceIp ?? SdpStreamInfo.fromSdp(sdp).sourceFilterAddress,
    );
    final mux = H264TransportStream(sdp);
    await disconnectReceiver(receiverId, keepSurface: true);
    final target = await router.subscribe(
      receiverKey: receiverId,
      key: key,
      mux: mux,
    );
    _runtimes[receiverId] = ReceiverRuntime(
      receiverId: receiverId,
      target: target,
      subscriptionId: key.id,
    );
    try {
      await _playerFor(receiverId).playStream(target.localRtpPort);
      _startWatchdog(receiverId);
    } catch (_) {
      await disconnectReceiver(receiverId);
      rethrow;
    }
  }

  DateTime _lastStatsNotify = DateTime.fromMillisecondsSinceEpoch(0);

  void _startWatchdog(String receiverId) {
    _watchdogs.remove(receiverId)?.cancel();
    _watchdogs[receiverId] = Timer.periodic(const Duration(milliseconds: 500), (
      _,
    ) {
      _checkSignal(receiverId);
      // Refresh live RTP statistics in the UI (pps / kbps / packet count)
      // roughly once per second while any receiver is active.
      final now = DateTime.now();
      if (now.difference(_lastStatsNotify) >
          const Duration(milliseconds: 900)) {
        _lastStatsNotify = now;
        _notifyState();
      }
    });
  }

  void _checkSignal(String receiverId) {
    final runtime = _runtimes[receiverId];
    final player = _players[receiverId];
    if (runtime == null || player == null) return;
    final stats = router.statisticsForSubscriptionId(
      runtime.subscriptionId ?? '',
    );
    final last = stats?.lastPacketAt;
    final now = DateTime.now();
    if (runtime.reopening != null) return;
    if (now.difference(last ?? runtime.startedAt) > signalTimeout) {
      runtime.waitingForRtp = true;
      player.markNoSignal('No RTP packets received');
    } else if (runtime.waitingForRtp && last != null) {
      // mpv can leave its local UDP socket open but stop reading after a
      // long gap. Reset just the decoder once per outage, never the group.
      runtime.waitingForRtp = false;
      runtime.reopening = _resume(runtime, player).whenComplete(() {
        runtime.reopening = null;
      });
    } else if (player.snapshot.status == PlaybackStatus.error) {
      return;
    } else if (now.difference(player.lastFrameAt ?? runtime.startedAt) >
        (player.lastFrameAt == null
            ? const Duration(seconds: 6)
            : signalTimeout)) {
      player.markNoSignal('Waiting for decoded H264 video');
    }
  }

  Future<void> _resume(ReceiverRuntime runtime, ReceiverPlayer player) async {
    final id = runtime.receiverId;
    try {
      await player.stop();
      if (_runtimes[id] != runtime || _disposed) return;
      runtime.startedAt = DateTime.now();
      log?.info('PLAYER[$id]', 'RTP resumed, reopening local MPEG-TS');
      await player.playStream(runtime.target.localRtpPort);
    } on Object catch (e) {
      log?.warning('PLAYER[$id]', 'Reopen failed: $e');
      player.markError(e.toString());
    }
  }

  /// Stops a Receiver: unsubscribes (reference counted) and stops playback.
  Future<void> disconnectReceiver(
    String receiverId, {
    bool keepSurface = false,
  }) async {
    _watchdogs.remove(receiverId)?.cancel();
    await _runtimes.remove(receiverId)?.reopening;
    await router.unsubscribe(receiverId);
    final player = _players[receiverId];
    if (player != null) {
      await player.stop();
    }
    _snapshots[receiverId] = PlaybackSnapshot(
      status: PlaybackStatus.idle,
      updatedAt: DateTime.now(),
    );
    if (!keepSurface) _notifyState();
  }

  /// Removes a Receiver completely, releasing its player resources.
  Future<void> removeReceiver(String receiverId) async {
    _watchdogs.remove(receiverId)?.cancel();
    await _runtimes.remove(receiverId)?.reopening;
    await router.unsubscribe(receiverId);
    final player = _players.remove(receiverId);
    await player?.dispose();
    _snapshots.remove(receiverId);
    _notifyState();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final t in _watchdogs.values) {
      t.cancel();
    }
    _watchdogs.clear();
    final pending = _runtimes.values
        .map((r) => r.reopening)
        .whereType<Future<void>>()
        .toList();
    _runtimes.clear();
    await Future.wait(pending);
    await router.close();
    for (final p in _players.values) {
      await p.dispose();
    }
    _players.clear();
    await _stateController.close();
  }
}
