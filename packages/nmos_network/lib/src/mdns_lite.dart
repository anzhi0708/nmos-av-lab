/// Minimal cross-platform mDNS querier using dart:io RawDatagramSocket.
///
/// The `multicast_dns` package binds its socket with `reusePort: true`, which
/// throws on Windows (`reusePort not supported for Windows`, WSAENOPROTOOPT
/// / errno 10042), breaking discovery completely on Windows. This small
/// implementation uses per-interface ephemeral sockets with QU (unicast
/// response) queries, which works on Windows, Linux and Android without
/// binding port 5353 or requiring SO_REUSEPORT.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

class MdnsRecord {
  MdnsRecord({
    required this.name,
    required this.type,
    required this.ttl,
    this.ptrDomain,
    this.srvTarget,
    this.srvPort,
    this.srvPriority,
    this.srvWeight,
    this.txt,
    this.address,
  });

  final String name;
  final int type;
  final int ttl;
  final String? ptrDomain;
  final String? srvTarget;
  final int? srvPort;
  final int? srvPriority;
  final int? srvWeight;
  final String? txt;
  final String? address;
}

/// DNS resource record type numbers used by NMOS discovery.
class MdnsType {
  static const int a = 1;
  static const int ptr = 12;
  static const int txt = 16;
  static const int aaaa = 28;
  static const int srv = 33;
}

/// Encodes a DNS question message. When [unicastResponse] is true the QU bit
/// is set in the question class so responders reply directly to the source
/// socket (RFC 6762 section 5.4).
Uint8List encodeMdnsQuery(
  String name,
  int type, {
  bool unicastResponse = true,
  int id = 0,
}) {
  final labels = name
      .split('.')
      .where((p) => p.isNotEmpty)
      .toList(growable: false);
  final out = BytesBuilder();
  out.addByte(id >> 8 & 0xFF);
  out.addByte(id & 0xFF);
  out.addByte(0x00); // flags: standard query
  out.addByte(0x00);
  out.addByte(0x00);
  out.addByte(0x01); // QDCOUNT = 1
  for (var i = 0; i < 3; i++) {
    out.addByte(0);
    out.addByte(0);
  }
  for (final label in labels) {
    final bytes = label.codeUnits;
    if (bytes.length > 63) continue;
    out.addByte(bytes.length);
    for (final b in bytes) {
      out.addByte(b & 0xFF);
    }
  }
  out.addByte(0);
  out.addByte((type >> 8) & 0xFF);
  out.addByte(type & 0xFF);
  out.addByte(unicastResponse ? 0x80 : 0x00);
  out.addByte(0x01); // class IN
  return out.toBytes();
}

String _normalizeName(String name) =>
    name.toLowerCase().endsWith('.') ? name.substring(0, name.length - 1).toLowerCase() : name.toLowerCase();

class _DnsReader {
  _DnsReader(this.data);

  final Uint8List data;
  int offset = 0;

  int readU8() {
    if (offset >= data.length) throw const FormatException('DNS packet truncated');
    return data[offset++];
  }

  int readU16() {
    final hi = readU8();
    final lo = readU8();
    return (hi << 8) | lo;
  }

  int readU32() {
    final b0 = readU8();
    final b1 = readU8();
    final b2 = readU8();
    final b3 = readU8();
    return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
  }

  /// Reads a (possibly compressed) domain name. Compression pointers may point
  /// anywhere earlier in the message.
  String readName() {
    final labels = <String>[];
    var cursor = offset;
    var jumped = false;
    var guard = 0;
    while (true) {
      if (guard++ > 64) throw const FormatException('DNS name loop');
      if (cursor >= data.length) throw const FormatException('DNS name truncated');
      final len = data[cursor];
      if (len == 0) {
        if (!jumped) offset = cursor + 1;
        break;
      }
      if ((len & 0xC0) == 0xC0) {
        if (cursor + 1 >= data.length) throw const FormatException('DNS pointer truncated');
        final pointer = ((len & 0x3F) << 8) | data[cursor + 1];
        if (!jumped) offset = cursor + 2;
        jumped = true;
        cursor = pointer;
        continue;
      }
      if (len > 63) throw const FormatException('DNS label too long');
      if (cursor + 1 + len > data.length) {
        throw const FormatException('DNS label truncated');
      }
      final bytes = data.sublist(cursor + 1, cursor + 1 + len);
      labels.add(String.fromCharCodes(bytes));
      cursor += 1 + len;
      if (!jumped) offset = cursor;
    }
    return labels.join('.');
  }
}

/// Decodes all resource records in a DNS response (answers + authority +
/// additional sections). Truncated or malformed packets return what was parsed.
List<MdnsRecord> decodeMdnsResponse(Uint8List data) {
  final records = <MdnsRecord>[];
  try {
    final r = _DnsReader(data);
    if (data.length < 12) return records;
    final flags = (data[2] << 8) | data[3];
    final qdCount = (data[4] << 8) | data[5];
    final anCount = (data[6] << 8) | data[7];
    final nsCount = (data[8] << 8) | data[9];
    final arCount = (data[10] << 8) | data[11];
    r.offset = 12;
    // Only parse responses (QR bit set).
    if ((flags & 0x8000) == 0) return records;
    for (var i = 0; i < qdCount; i++) {
      r.readName();
      r.readU16();
      r.readU16();
    }
    final total = anCount + nsCount + arCount;
    for (var i = 0; i < total; i++) {
      final name = r.readName();
      final type = r.readU16();
      final cls = r.readU16();
      final ttl = r.readU32();
      final rdLength = r.readU16();
      final rdStart = r.offset;
      final rdEnd = rdStart + rdLength;
      if (rdEnd > data.length) break;
      if (type == MdnsType.ptr) {
        final target = r.readName();
        records.add(MdnsRecord(name: name, type: type, ttl: ttl, ptrDomain: target));
      } else if (type == MdnsType.srv) {
        final priority = r.readU16();
        final weight = r.readU16();
        final port = r.readU16();
        final target = r.readName();
        records.add(MdnsRecord(
          name: name,
          type: type,
          ttl: ttl,
          srvTarget: target,
          srvPort: port,
          srvPriority: priority,
          srvWeight: weight,
        ));
      } else if (type == MdnsType.txt) {
        final parts = <String>[];
        var p = rdStart;
        while (p < rdEnd) {
          final len = data[p++];
          final end = p + len;
          if (end > rdEnd) break;
          parts.add(String.fromCharCodes(data.sublist(p, end)));
          p = end;
        }
        records.add(MdnsRecord(name: name, type: type, ttl: ttl, txt: parts.join('\n')));
      } else if (type == MdnsType.a && rdLength == 4) {
        final addr = '${data[rdStart]}.${data[rdStart + 1]}.${data[rdStart + 2]}.${data[rdStart + 3]}';
        records.add(MdnsRecord(name: name, type: type, ttl: ttl, address: addr));
      } else if (type == MdnsType.aaaa && rdLength == 16) {
        final groups = <String>[];
        for (var g = 0; g < 16; g += 2) {
          groups.add(((data[rdStart + g] << 8) | data[rdStart + g + 1]).toRadixString(16));
        }
        records.add(MdnsRecord(name: name, type: type, ttl: ttl, address: groups.join(':')));
      }
      r.offset = rdEnd;
      // ignore cls (cache flush etc.)
      if (cls == -1) break;
    }
  } on Object {
    // Return records parsed so far; malformed trailing data is ignored.
  }
  return records;
}

class _InterfaceSocket {
  _InterfaceSocket(this.interfaceName, this.address, this.socket, this.subscription);

  final String interfaceName;
  final String address;
  final RawDatagramSocket socket;
  final StreamSubscription<RawSocketEvent> subscription;
}

/// Cross-platform mDNS client collecting records from all usable IPv4 LAN
/// interfaces using QU queries with fallback QM queries.
class MdnsQuerier {
  MdnsQuerier({Duration? defaultTimeout}) : defaultTimeout = defaultTimeout ?? const Duration(seconds: 3);

  final Duration defaultTimeout;
  final List<_InterfaceSocket> _sockets = [];
  final List<MdnsRecord> _records = [];
  final StreamController<MdnsRecord> _incoming = StreamController<MdnsRecord>.broadcast();
  bool _started = false;
  final List<String> errors = [];

  static const String mdnsGroup = '224.0.0.251';
  static const int mdnsPort = 5353;

  bool get isStarted => _started;
  List<MdnsRecord> get cachedRecords => List.unmodifiable(_records);

  /// Returns operational non-loopback IPv4 interfaces with at least one
  /// routable IPv4 address.
  static Future<List<NetworkInterface>> usableInterfaces() async {
    final list = await NetworkInterface.list(
      includeLoopback: false,
      includeLinkLocal: false,
      type: InternetAddressType.IPv4,
    );
    return list.where((ni) => ni.addresses.any((a) {
          if (a.type != InternetAddressType.IPv4) return false;
          final raw = a.rawAddress;
          final linkLocal = raw.length == 4 && raw[0] == 169 && raw[1] == 254;
          return !a.isLoopback && !linkLocal;
        })).toList(growable: false);
  }

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _records.clear();
    errors.clear();
    List<NetworkInterface> interfaces;
    try {
      interfaces = await usableInterfaces();
    } on Object catch (e) {
      errors.add('interface enumeration failed: $e');
      return;
    }
    for (final ni in interfaces) {
      InternetAddress? ipv4;
      for (final a in ni.addresses) {
        if (a.type == InternetAddressType.IPv4 && !a.isLoopback) {
          final raw = a.rawAddress;
          final linkLocal = raw.length == 4 && raw[0] == 169 && raw[1] == 254;
          if (!linkLocal) {
            ipv4 = a;
            break;
          }
        }
      }
      if (ipv4 == null) continue;
      final bindAddr = InternetAddress(ipv4.address);
      try {
        final socket = await RawDatagramSocket.bind(bindAddr, 0, reuseAddress: true);
        // The Registry can run on the same host as Studio.
        socket.multicastLoopback = true;
        final sub = socket.listen((event) {
          if (event != RawSocketEvent.read) return;
          while (true) {
            final datagram = socket.receive();
            if (datagram == null) break;
            final parsed = decodeMdnsResponse(datagram.data);
            for (final record in parsed) {
              _remember(record);
              if (!_incoming.isClosed) _incoming.add(record);
            }
          }
        }, onError: (Object e) => errors.add('socket ${bindAddr.address}: $e'));
        _sockets.add(_InterfaceSocket(ni.name, bindAddr.address, socket, sub));
      } on Object catch (e) {
        errors.add('bind ${bindAddr.address}: $e');
      }
    }
  }

  void _remember(MdnsRecord record) {
    _records.add(record);
    // Bound memory during long sessions.
    if (_records.length > 2000) {
      _records.removeRange(0, _records.length - 2000);
    }
  }

  void stop() {
    if (!_started) return;
    _started = false;
    for (final s in _sockets) {
      try {
        s.subscription.cancel();
        s.socket.close();
      } on Object {
        // ignore
      }
    }
    _sockets.clear();
  }

  Future<void> dispose() async {
    stop();
    await _incoming.close();
  }

  /// Sends a query for [name]/[type] from every interface socket and returns
  /// matching records received within [timeout]. Cached records from earlier
  /// responses in this run are considered as well.
  Future<List<MdnsRecord>> query(
    String name,
    int type, {
    Duration? timeout,
    bool unicastResponse = true,
  }) async {
    if (!_started) {
      await start();
    }
    final wanted = _normalizeName(name);
    final cached = _records
        .where((r) => r.type == type && _normalizeName(r.name) == wanted)
        .toList();
    // An additional A record in a PTR/SRV answer can be just the
    // registry host's virtual NIC. Always ask for the SRV target explicitly
    // and merge late answers from all interfaces.
    if (cached.isNotEmpty && type != MdnsType.a) return cached;

    final results = <MdnsRecord>[];
    final completer = Completer<void>();
    Timer? settle;
    final sub = _incoming.stream.listen((record) {
      if (record.type != type) return;
      if (_normalizeName(record.name) != wanted) return;
      if (!results.contains(record)) results.add(record);
      // Multiple service instances and host addresses can arrive separately.
      if (type == MdnsType.a || type == MdnsType.ptr) return;
      settle ??= Timer(const Duration(milliseconds: 400), () {
        if (!completer.isCompleted) completer.complete();
      });
    });
    final packet = encodeMdnsQuery(name, type, unicastResponse: unicastResponse);
    final group = InternetAddress(mdnsGroup);
    for (final s in _sockets) {
      try {
        s.socket.send(packet, group, mdnsPort);
      } on Object catch (e) {
        errors.add('send ${s.address}: $e');
      }
    }
    final wait = timeout ?? defaultTimeout;
    final deadline = Timer(wait, () {
      if (!completer.isCompleted) completer.complete();
    });
    await completer.future;
    settle?.cancel();
    deadline.cancel();
    await sub.cancel();
    // Merge anything cached (e.g. arrived via another answer).
    for (final r in _records) {
      if (r.type == type && _normalizeName(r.name) == wanted && !results.contains(r)) {
        results.add(r);
      }
    }
    return results;
  }
}

/// Match DNS-SD questions, including compressed names in multi-question packets.
bool asksForService(Uint8List data, Set<String> names) {
  try {
    final r = _DnsReader(data)..readU16();
    if (r.readU16() & 0xf800 != 0) return false;
    final count = r.readU16();
    r.offset = 12;
    for (var i = 0; i < count; i++) {
      final name = r.readName().toLowerCase();
      final type = r.readU16();
      final cls = r.readU16() & 0x7fff;
      if (cls == 1 && const {1, 12, 16, 33, 255}.contains(type) &&
          names.contains(name)) {
        return true;
      }
    }
  } on FormatException {
    return false;
  }
  return false;
}
