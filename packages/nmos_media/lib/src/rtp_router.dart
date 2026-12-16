/// RTP Router: shared multicast/unicast socket subscriptions with reference
/// counting and loopback forwarding to per-Receiver local ports.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:nmos_core/nmos_core.dart';

import 'rtp_statistics.dart';
import 'h264_transport_stream.dart';

class RtpSubscriptionKey {
  const RtpSubscriptionKey({
    required this.interfaceIp,
    required this.destinationAddress,
    required this.destinationPort,
    this.sourceAddress,
  });

  final String interfaceIp;
  final String destinationAddress;
  final int destinationPort;
  final String? sourceAddress;

  String get id =>
      '$interfaceIp|$destinationAddress|$destinationPort|${sourceAddress ?? '*'}';

  bool get isMulticast => isMulticastIPv4(destinationAddress);

  @override
  bool operator ==(Object other) =>
      other is RtpSubscriptionKey && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class RtpTarget {
  RtpTarget({
    required this.localHost,
    required this.localRtpPort,
    required this.localRtcpPort,
    this.receiverId,
    this.mux,
  });

  final String localHost;
  final int localRtpPort;
  final int localRtcpPort;
  final String? receiverId;
  final H264TransportStream? mux;
}

/// One shared network subscription (one UDP socket per unique stream).
class RtpSubscription {
  RtpSubscription(this.key) : stats = RtpStatistics();

  final RtpSubscriptionKey key;
  final RtpStatistics stats;
  final Map<String, RtpTarget> _targets = {};
  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _sub;
  bool _closed = false;
  String? lastError;
  DateTime? startedAt;

  bool get isOpen => _socket != null && !_closed;
  int get targetCount => _targets.length;
  bool get isMulticast => key.isMulticast;

  Future<void> open() async {
    if (_socket != null) return;
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        key.destinationPort,
        reuseAddress: true,
        reusePort: false,
      );
      _socket = socket;
      socket.writeEventsEnabled = false;
      // Winsock defaults can drop an entire IDR burst before Dart wakes up.
      if (Platform.isWindows) {
        const soRcvBuf = 0x1002;
        socket.setRawOption(
          RawSocketOption.fromInt(
            RawSocketOption.levelSocket,
            soRcvBuf,
            1024 * 1024,
          ),
        );
      }
      if (isMulticast) {
        socket.multicastLoopback = true;
        NetworkInterface? chosen;
        final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4,
          includeLoopback: true,
          includeLinkLocal: false,
        );
        if (key.interfaceIp != '0.0.0.0' && key.interfaceIp.isNotEmpty) {
          for (final ni in interfaces) {
            if (ni.addresses.any((a) => a.address == key.interfaceIp)) {
              chosen = ni;
              break;
            }
          }
        }
        if (chosen != null) {
          socket.joinMulticast(InternetAddress(key.destinationAddress), chosen);
        } else {
          socket.joinMulticast(InternetAddress(key.destinationAddress));
        }
      }
      startedAt = DateTime.now();
      _sub = socket.listen(
        (event) {
          if (event == RawSocketEvent.write) {
            _drain();
            return;
          }
          if (event != RawSocketEvent.read) return;
          final datagram = socket.receive();
          if (datagram == null) return;
          _onDatagram(datagram.data, datagram.address.address);
        },
        onError: (Object e) {
          lastError = '$e';
        },
        cancelOnError: false,
      );
    } on Object catch (e) {
      lastError = '$e';
      await close();
      rethrow;
    }
  }

  void _onDatagram(Uint8List data, String sourceAddress) {
    if (_closed) return;
    // Application-layer source filter (for unicast and ASM SDP source-filter).
    // This is NOT network-layer SSM; it simply drops packets from other senders.
    final wanted = key.sourceAddress;
    if (wanted != null && wanted.isNotEmpty && sourceAddress != wanted) {
      return;
    }
    // RFC 5761: RTP/RTCP demux by payload type (64-95 are RTCP for dynamic PTs)
    final isRtcp =
        data.length >= 2 && ((data[1] & 0x7F) >= 64 && (data[1] & 0x7F) <= 95);
    if (!isRtcp) {
      stats.onPacket(data);
    }
    for (final target in _targets.values) {
      final mux = target.mux;
      if (mux != null && isRtcp) continue;
      final port = isRtcp ? target.localRtcpPort : target.localRtpPort;
      final address = InternetAddress(target.localHost);
      void forward(Uint8List bytes) {
        if (_pending.length >= 512) {
          lastError = 'Loopback send queue full';
          return;
        }
        _pending.add((bytes, address, port));
        if (_pending.length == 1) _drain();
      }

      if (mux == null) {
        forward(data);
      } else {
        mux.add(data, forward);
      }
    }
  }

  // On Windows a UDP send can return zero while the previous send is
  // outstanding. Keep datagrams in order and retry on the next write event.
  final _pending = Queue<(Uint8List, InternetAddress, int)>();

  void _drain() {
    final socket = _socket;
    if (socket == null || _closed) return;
    while (_pending.isNotEmpty) {
      final (data, address, port) = _pending.first;
      try {
        if (data.isNotEmpty && socket.send(data, address, port) == 0) {
          socket.writeEventsEnabled = true;
          return;
        }
      } on SocketException catch (e) {
        lastError = e.toString();
      }
      _pending.removeFirst();
    }
  }

  void addTarget(RtpTarget target) {
    _targets[_targetKey(target)] = target;
  }

  void removeTarget(RtpTarget target) {
    _targets.remove(_targetKey(target));
    _pending.removeWhere(
      (entry) =>
          entry.$3 == target.localRtpPort || entry.$3 == target.localRtcpPort,
    );
  }

  String _targetKey(RtpTarget t) =>
      '${t.localHost}:${t.localRtpPort}:${t.localRtcpPort}';

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _sub?.cancel();
    } on Object {
      // ignore
    }
    _sub = null;
    try {
      if (isMulticast && _socket != null) {
        try {
          _socket!.leaveMulticast(InternetAddress(key.destinationAddress));
        } on Object {
          // Some platforms fail to leave; still close the socket.
        }
      }
      _socket?.close();
    } on Object {
      // ignore
    }
    _socket = null;
    _pending.clear();
    _targets.clear();
  }
}

/// Keeps track of active subscriptions by stream key with reference counting,
/// and allocates unique local forwarding ports (default base 15004, even ports
/// for RTP and +1 for RTCP).
class RtpRouter {
  RtpRouter({this.log, this.localPortBase = 15004});

  LogSink? log;
  final int localPortBase;
  final Map<String, RtpSubscription> _subscriptions = {};
  final Map<String, _TargetEntry> _targets = {};
  int _nextPort = 0;

  List<RtpSubscription> get subscriptions =>
      _subscriptions.values.toList(growable: false);

  int get subscriptionCount => _subscriptions.length;

  RtpSubscription? subscriptionForId(String id) => _subscriptions[id];
  RtpStatistics? statisticsForSubscriptionId(String id) =>
      _subscriptions[id]?.stats;

  /// Subscribes [receiverKey] to a stream. Returns the local forwarding target
  /// that libmpv should listen on.
  Future<RtpTarget> subscribe({
    required String receiverKey,
    required RtpSubscriptionKey key,
    String localHost = '127.0.0.1',
    H264TransportStream? mux,
  }) async {
    final existingLocal = _targets[receiverKey];
    if (existingLocal != null) {
      final sub = _subscriptions[existingLocal.subscriptionId];
      if (sub != null && sub.key == key) {
        return existingLocal.target;
      }
      await unsubscribe(receiverKey);
    }

    var sub = _subscriptions[key.id];
    if (sub == null) {
      sub = RtpSubscription(key);
      try {
        await sub.open();
      } on Object catch (e) {
        log?.error(
          'RTP',
          'Failed to open ${key.destinationAddress}:${key.destinationPort} on ${key.interfaceIp}: $e',
        );
        rethrow;
      }
      _subscriptions[key.id] = sub;
      log?.info(
        'RTP',
        'Subscribed ${key.destinationAddress}:${key.destinationPort} '
            'iface=${key.interfaceIp}'
            '${key.sourceAddress != null ? ' source_filter=${key.sourceAddress} (application layer)' : ''}',
      );
    } else {
      log?.debug(
        'RTP',
        'Reusing existing subscription ${key.id} (refcount ${sub.targetCount}->${sub.targetCount + 1})',
      );
    }

    int rtpPort;
    var attempts = 0;
    do {
      if (++attempts > 32768) {
        if (sub.targetCount == 0) {
          _subscriptions.remove(key.id);
          await sub.close();
        }
        throw StateError('No available forwarding port');
      }
      if (localPortBase + 2 * _nextPort > 65534) _nextPort = 0;
      rtpPort = localPortBase + 2 * _nextPort++;
    } while (_subscriptions.values.any(
          (s) =>
              s.key.destinationPort == rtpPort ||
              s.key.destinationPort == rtpPort + 1,
        ) ||
        _targets.values.any((t) => t.target.localRtpPort == rtpPort));
    final target = RtpTarget(
      localHost: localHost,
      localRtpPort: rtpPort,
      localRtcpPort: rtpPort + 1,
      receiverId: receiverKey,
      mux: mux,
    );
    sub.addTarget(target);
    _targets[receiverKey] = _TargetEntry(
      subscriptionId: key.id,
      target: target,
    );
    log?.info(
      'RTP',
      'Forward $receiverKey: ${key.destinationAddress}:${key.destinationPort} -> $localHost:$rtpPort',
    );
    return target;
  }

  Future<void> unsubscribe(String receiverKey) async {
    final entry = _targets.remove(receiverKey);
    if (entry == null) return;
    final sub = _subscriptions[entry.subscriptionId];
    if (sub == null) return;
    sub.removeTarget(entry.target);
    if (sub.targetCount == 0 && sub.isMulticast) {
      _subscriptions.remove(entry.subscriptionId);
      await sub.close();
      log?.info(
        'RTP',
        'Unsubscribed ${sub.key.destinationAddress}:${sub.key.destinationPort} (refcount 0)',
      );
    } else if (sub.targetCount == 0) {
      // Unicast: also close when last target goes away.
      _subscriptions.remove(entry.subscriptionId);
      await sub.close();
      log?.info(
        'RTP',
        'Unsubscribed ${sub.key.destinationAddress}:${sub.key.destinationPort} (refcount 0)',
      );
    }
  }

  RtpStatistics? statisticsFor(String receiverKey) {
    final entry = _targets[receiverKey];
    if (entry == null) return null;
    return _subscriptions[entry.subscriptionId]?.stats;
  }

  Future<void> close() async {
    final subs = _subscriptions.values.toList();
    _subscriptions.clear();
    _targets.clear();
    for (final sub in subs) {
      await sub.close();
    }
  }
}

class _TargetEntry {
  _TargetEntry({required this.subscriptionId, required this.target});

  final String subscriptionId;
  final RtpTarget target;
}
