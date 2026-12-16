/// RTP statistics for a subscription.
library;

class RtpStatisticsSnapshot {
  const RtpStatisticsSnapshot({
    required this.packets,
    required this.bytes,
    required this.lostPackets,
    required this.outOfOrder,
    required this.bitrateKbps,
    required this.pps,
    this.lastPacketAt,
    this.lastPayloadType,
    this.lastSequence,
    this.ssrc,
  });

  final int packets;
  final int bytes;
  final int lostPackets;
  final int outOfOrder;
  final double bitrateKbps;
  final double pps;
  final DateTime? lastPacketAt;
  final int? lastPayloadType;
  final int? lastSequence;
  final int? ssrc;

  Map<String, dynamic> toJson() => {
    'packets': packets,
    'bytes': bytes,
    'lost_packets': lostPackets,
    'out_of_order': outOfOrder,
    'bitrate_kbps': bitrateKbps,
    'pps': pps,
    'last_packet_at': lastPacketAt?.toIso8601String(),
    'last_payload_type': lastPayloadType,
    'last_sequence': lastSequence,
    'ssrc': ssrc,
  };
}

/// Tracks RTP packets, bitrate, PPS and loss estimation.
class RtpStatistics {
  int packets = 0;
  int bytes = 0;
  int lostPackets = 0;
  int outOfOrder = 0;
  int? _lastSequence;

  int? _lastPayloadType;
  int? _ssrc;
  DateTime? _lastPacketAt;
  DateTime? _windowStart;
  int _windowPackets = 0;
  int _windowBytes = 0;
  double _bitrateKbps = 0;
  double _pps = 0;

  DateTime? get lastPacketAt => _lastPacketAt;
  int? get lastPayloadType => _lastPayloadType;
  int? get lastSequence => _lastSequence;
  int? get ssrc => _ssrc;

  /// Feeds an RTP packet. Returns false if the packet is not valid RTP/RTCP.
  bool onPacket(List<int> data, {DateTime? now}) {
    if (data.length < 12) return false;
    final b0 = data[0];
    final version = (b0 >> 6) & 0x03;
    if (version != 2) return false;
    final marker = (b0 & 0x80) != 0;
    final payloadType = data[1] & 0x7F;
    // RTCP packets (200-211) share the RTP header format in RFC 5761 range.
    if (payloadType >= 72 && payloadType <= 76) {
      // Not RTCP; RTCP is detected below via header structure.
    }
    final seq = (data[2] << 8) | data[3];
    final ssrc = (data[8] << 24) | (data[9] << 16) | (data[10] << 8) | data[11];
    final pt = data[1] & 0x7F;
    // RFC 5761: RTP payload types 64-95 are RTCP multiplexed. For our single
    // stream we accept normal dynamic PTs and ignore 200-204 style values.
    if (pt >= 64 && pt <= 95) return false;

    final t = now ?? DateTime.now();
    final prevSeq = _lastSequence;
    _lastPacketAt = t;
    _lastPayloadType = pt;
    _lastSequence = seq;
    _ssrc = ssrc;
    packets++;
    bytes += data.length;
    _windowPackets++;
    _windowBytes += data.length;

    if (prevSeq != null) {
      final diff = (seq - prevSeq) & 0xFFFF;
      if (diff == 0) {
        // duplicate
      } else if (diff < 0x8000) {
        final expected = diff - 1;
        if (expected > 0 && expected < 1000) {
          lostPackets += expected;
        }
      } else {
        outOfOrder++;
      }
    }

    _updateWindow(t);
    assert(marker || !marker || true);
    return true;
  }

  void _updateWindow(DateTime now) {
    final start = _windowStart;
    if (start == null) {
      _windowStart = now;
      _windowPackets = 0;
      _windowBytes = 0;
      return;
    }
    final elapsedMs = now.difference(start).inMilliseconds;
    if (elapsedMs >= 1000) {
      final secs = elapsedMs / 1000.0;
      _pps = _windowPackets / secs;
      _bitrateKbps = (_windowBytes * 8 / 1000.0) / secs;
      _windowPackets = 0;
      _windowBytes = 0;
      _windowStart = now;
    }
  }

  RtpStatisticsSnapshot snapshot({DateTime? now}) {
    final stale =
        _lastPacketAt == null ||
        (now ?? DateTime.now()).difference(_lastPacketAt!) >
            const Duration(seconds: 1);
    return RtpStatisticsSnapshot(
      packets: packets,
      bytes: bytes,
      lostPackets: lostPackets,
      outOfOrder: outOfOrder,
      bitrateKbps: stale ? 0 : _bitrateKbps,
      pps: stale ? 0 : _pps,
      lastPacketAt: _lastPacketAt,
      lastPayloadType: _lastPayloadType,
      lastSequence: _lastSequence,
      ssrc: _ssrc,
    );
  }

  void reset() {
    packets = 0;
    bytes = 0;
    lostPackets = 0;
    outOfOrder = 0;
    _lastSequence = null;

    _lastPayloadType = null;
    _ssrc = null;
    _lastPacketAt = null;
    _windowStart = null;
    _windowPackets = 0;
    _windowBytes = 0;
    _bitrateKbps = 0;
    _pps = 0;
  }
}
