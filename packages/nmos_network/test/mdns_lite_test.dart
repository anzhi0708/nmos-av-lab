import 'dart:typed_data';

import 'package:nmos_network/nmos_network.dart';
import 'package:nmos_network/src/mdns_lite.dart';
import 'package:test/test.dart';

/// Builds a synthetic DNS response packet containing PTR, SRV, TXT and A
/// records so the decoder can be verified without a network.
Uint8List buildResponse() {
  final b = BytesBuilder();
  // Header: id=0, flags=0x8400 (response, authoritative), qd=0, an=4
  b.add([0, 0, 0x84, 0x00, 0, 0, 0, 4, 0, 0, 0, 0]);

  void writeName(String name) {
    for (final label in name.split('.').where((p) => p.isNotEmpty)) {
      b.addByte(label.length);
      b.add(label.codeUnits);
    }
    b.addByte(0);
  }

  void writeRecord(String name, int type, List<int> rdata) {
    writeName(name);
    b.add([(type >> 8) & 0xFF, type & 0xFF]);
    b.add([0x80, 0x01]); // class IN with cache-flush
    b.add([0, 0, 0, 60]); // TTL 60
    b.add([(rdata.length >> 8) & 0xFF, rdata.length & 0xFF]);
    b.add(rdata);
  }

  // PTR _nmos-register._tcp.local -> reg._nmos-register._tcp.local
  final ptrRdata = BytesBuilder();
  for (final label in ['reg', '_nmos-register', '_tcp', 'local']) {
    ptrRdata.addByte(label.length);
    ptrRdata.add(label.codeUnits);
  }
  ptrRdata.addByte(0);
  writeRecord('_nmos-register._tcp.local', MdnsType.ptr, ptrRdata.toBytes());

  // SRV instance -> host.local:3212
  final srvRdata = BytesBuilder();
  srvRdata.add([0, 0, 0, 0, 0x0C, 0x8C]); // priority 0, weight 0, port 3212
  for (final label in ['host', 'local']) {
    srvRdata.addByte(label.length);
    srvRdata.add(label.codeUnits);
  }
  srvRdata.addByte(0);
  writeRecord('reg._nmos-register._tcp.local', MdnsType.srv, srvRdata.toBytes());

  // TXT
  final txtItems = [
    'api_ver=v1.3',
    'api_proto=http',
    'api_auth=false',
    'pri=100',
  ];
  final txtRdata = <int>[];
  for (final item in txtItems) {
    txtRdata.add(item.length);
    txtRdata.addAll(item.codeUnits);
  }
  writeRecord('reg._nmos-register._tcp.local', MdnsType.txt, txtRdata);

  // A host.local -> 10.200.0.1
  writeRecord('host.local', MdnsType.a, [10, 200, 0, 1]);

  return b.toBytes();
}

void main() {
  group('mdns_lite', () {
    test('encodeMdnsQuery produces a valid single-question QU query', () {
      final q = encodeMdnsQuery('_nmos-register._tcp.local', MdnsType.ptr);
      // Header 12 bytes + labels + terminator + type(2) + class(2)
      final labelsLength = '_nmos-register'.length + '_tcp'.length + 'local'.length;
      expect(q.length, 12 + labelsLength + 3 + 1 + 4);
      expect(q.sublist(0, 6), [0, 0, 0, 0, 0, 1]); // QDCOUNT=1
      expect(q.sublist(6, 12), [0, 0, 0, 0, 0, 0]); // AN/NS/AR=0
      expect(q.sublist(q.length - 4), [0, 12, 0x80, 0x01]); // PTR + QU bit
    });

    test('encodeMdnsQuery unicast flag off uses QM', () {
      final q = encodeMdnsQuery('_nmos-register._tcp.local', MdnsType.ptr,
          unicastResponse: false);
      expect(q.sublist(q.length - 2), [0x00, 0x01]);
    });

    test('decodeMdnsResponse decodes PTR, SRV, TXT and A records', () {
      final records = decodeMdnsResponse(buildResponse());
      expect(records.length, 4);

      final ptr = records.firstWhere((r) => r.type == MdnsType.ptr);
      expect(ptr.name, '_nmos-register._tcp.local');
      expect(ptr.ptrDomain, 'reg._nmos-register._tcp.local');

      final srv = records.firstWhere((r) => r.type == MdnsType.srv);
      expect(srv.srvTarget, 'host.local');
      expect(srv.srvPort, 3212);
      expect(srv.srvPriority, 0);

      final txt = records.firstWhere((r) => r.type == MdnsType.txt);
      final parsed = parseTxtRecord(txt.txt!);
      expect(parsed['api_ver'], 'v1.3');
      expect(parsed['api_proto'], 'http');
      expect(txtRecordCompatible(parsed), isTrue);

      final a = records.firstWhere((r) => r.type == MdnsType.a);
      expect(a.address, '10.200.0.1');
    });

    test('decodeMdnsResponse ignores queries and malformed packets', () {
      final query = encodeMdnsQuery('_nmos-register._tcp.local', MdnsType.ptr);
      expect(decodeMdnsResponse(query), isEmpty);
      expect(decodeMdnsResponse(Uint8List.fromList([1, 2, 3])), isEmpty);
      expect(decodeMdnsResponse(Uint8List.fromList([0, 0, 0x84, 0x00, 0, 0, 0, 1])), isEmpty);
    });
  });
}
