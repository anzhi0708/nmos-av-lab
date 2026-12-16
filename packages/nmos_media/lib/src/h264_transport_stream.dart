import 'dart:convert';
import 'dart:typed_data';

import 'package:nmos_core/nmos_core.dart';

/// RFC 6184 non-interleaved H.264 -> single-program MPEG-TS for local mpv.
/// The bundled libmpv has an MPEG-TS demuxer but no SDP demuxer.
class H264TransportStream {
  H264TransportStream(String sdp) {
    final media = SdpDescription.parseSingleH264Video(sdp).media.single;
    final mapping = media.rtpMaps
        .where(
          (m) =>
              m.isH264 &&
              m.clockRate == 90000 &&
              media.formats.contains(m.payloadType.toString()),
        )
        .firstOrNull;
    if (mapping == null) throw SdpFormatException('Missing H264/90000 payload');
    payload = mapping.payloadType;
    final params = media.fmtps
        .where((f) => f.payloadType == payload)
        .firstOrNull
        ?.parameters;
    if (!['0', '1'].contains(params?['packetization-mode'] ?? '0')) {
      throw SdpFormatException('Interleaved H264 is unsupported');
    }
    final sets = params?['sprop-parameter-sets'];
    if (sets != null) {
      for (final value in sets.split(',')) {
        final nal = base64Decode(value.trim());
        if (nal.isEmpty || ![7, 8].contains(nal.first & 31)) {
          throw SdpFormatException('Invalid H264 parameter set');
        }
        _parameters.add(nal);
      }
    }
  }

  late final int payload;
  final _parameters = <Uint8List>[];
  final _frame = BytesBuilder(copy: false);
  final _continuity = <int, int>{};
  int? _timestamp, _nextSeq, _ssrc;
  int _pts = 0;
  bool _fragment = false, _broken = false, _key = false, _waiting = true;

  void _reset() {
    _frame.clear();
    _fragment = _broken = _key = false;
  }

  void _nal(Uint8List bytes) {
    if (bytes.isEmpty || (bytes[0] & 31) == 0 || (bytes[0] & 31) > 23) {
      _broken = true;
      return;
    }
    if ((bytes[0] & 31) == 5) _key = true;
    _frame.add(const [0, 0, 0, 1]);
    _frame.add(bytes);
  }

  /// Emits at most seven TS packets per UDP datagram. Never decode a partial
  /// access unit after a sequence gap. Resume at a clean IDR.
  void add(Uint8List packet, void Function(Uint8List) emit) {
    if (packet.length < 13 ||
        packet[0] >> 6 != 2 ||
        packet[1] & 127 != payload) {
      return;
    }
    final h = ByteData.sublistView(packet);
    var i = 12 + 4 * (packet[0] & 15);
    if (packet[0] & 16 != 0) {
      if (i + 4 > packet.length) return;
      i += 4 + 4 * h.getUint16(i + 2);
    }
    final end = packet.length - (packet[0] & 32 != 0 ? packet.last : 0);
    if (i >= end) return;
    final seq = h.getUint16(2), time = h.getUint32(4), source = h.getUint32(8);
    if (source != _ssrc) {
      _reset();
      _ssrc = source;
      _nextSeq = _timestamp = null;
      _waiting = true;
    }
    if (time != _timestamp) {
      if (_frame.isNotEmpty || _broken) _waiting = true;
      _reset();
      if (_timestamp != null) {
        _pts = (_pts + ((time - _timestamp!) & 0xffffffff)) & 0x1ffffffff;
      }
      _timestamp = time;
    }
    if (_nextSeq != null && seq != _nextSeq) _broken = true;
    _nextSeq = (seq + 1) & 65535;
    if (_broken) return;
    final type = packet[i] & 31;
    if (type != 28 && _fragment) _broken = true;
    if (type == 24) {
      // STAP-A
      i++;
      while (i + 2 <= end) {
        final size = h.getUint16(i);
        i += 2;
        if (size == 0 || i + size > end) {
          _broken = true;
          break;
        }
        _nal(Uint8List.sublistView(packet, i, i + size));
        i += size;
      }
      if (i != end) _broken = true;
    } else if (type == 28 && i + 2 < end) {
      // FU-A
      final flags = packet[i + 1];
      if (flags & 128 != 0) {
        if (_fragment) _broken = true;
        _nal(Uint8List.fromList([(packet[i] & 224) | (flags & 31)]));
        _fragment = true;
      }
      if (!_fragment) _broken = true;
      _frame.add(Uint8List.sublistView(packet, i + 2, end));
      if (flags & 64 != 0) _fragment = false;
    } else {
      _nal(Uint8List.sublistView(packet, i, end));
    }
    if (_frame.length > 8 * 1024 * 1024) _broken = true;
    if (packet[1] & 128 == 0) return;
    if (_broken || _fragment || _frame.isEmpty) {
      _waiting = true;
    } else {
      if (_key) _waiting = false;
      if (!_waiting) _mux(_frame.takeBytes(), emit);
    }
    _reset();
  }

  // ISO 13818-1. PAT -> PMT PID 4096 -> AVC and PCR PID 256.
  static Uint8List _section(List<int> data) {
    var crc = 0xffffffff;
    for (final byte in data) {
      crc ^= byte << 24;
      for (var i = 0; i < 8; i++) {
        crc =
            ((crc << 1) ^ (crc & 0x80000000 != 0 ? 0x04c11db7 : 0)) &
            0xffffffff;
      }
    }
    return Uint8List.fromList([
      0,
      ...data,
      crc >> 24,
      crc >> 16,
      crc >> 8,
      crc,
    ]);
  }

  static final _pat = _section([0, 0xb0, 13, 0, 1, 0xc1, 0, 0, 0, 1, 0xf0, 0]);
  static final _pmt = _section([
    2,
    0xb0,
    18,
    0,
    1,
    0xc1,
    0,
    0,
    0xe1,
    0,
    0xf0,
    0,
    0x1b,
    0xe1,
    0,
    0xf0,
    0,
  ]);

  void _mux(Uint8List frame, void Function(Uint8List) emit) {
    final out = BytesBuilder(copy: false);
    void write(int pid, Uint8List data) {
      for (var offset = 0; offset < data.length;) {
        final first = offset == 0;
        final pcr = first && pid == 256;
        final n = (data.length - offset).clamp(1, pcr ? 176 : 184);
        final pad = 184 - n;
        final cc = _continuity[pid] ?? 0;
        _continuity[pid] = (cc + 1) & 15;
        final b = Uint8List(188);
        b.setAll(0, [
          0x47,
          (first ? 64 : 0) | (pid >> 8),
          pid,
          (pad > 0 ? 48 : 16) | cc,
        ]);
        if (pad > 0) b[4] = pad - 1;
        if (pad > 1) {
          b.fillRange(6, 4 + pad, 255);
          if (pcr) {
            final t = _pts;
            b.setAll(5, [
              _key ? 0x50 : 0x10,
              t >> 25,
              t >> 17,
              t >> 9,
              t >> 1,
              (t << 7) | 126,
              0,
            ]);
          }
        }
        b.setRange(4 + pad, 188, data, offset);
        offset += n;
        out.add(b);
        if (out.length == 7 * 188) emit(out.takeBytes());
      }
    }

    if (_key) {
      write(0, _pat);
      write(4096, _pmt);
    }
    final t = _pts;
    final pes = BytesBuilder(copy: false)
      ..add([
        0,
        0,
        1,
        0xe0,
        0,
        0,
        128,
        128,
        5,
        0x21 | ((t >> 29) & 14),
        t >> 22,
        (t >> 14) | 1,
        t >> 7,
        (t << 1) | 1,
      ])
      ..add([0, 0, 0, 1, 9, 0xf0]);
    if (_key) {
      for (final nal in _parameters) {
        pes.add([0, 0, 0, 1]);
        pes.add(nal);
      }
    }
    pes.add(frame);
    write(256, pes.takeBytes());
    if (out.isNotEmpty) emit(out.takeBytes());
  }
}
