import 'dart:io';
import 'dart:typed_data';

import 'mdns_lite.dart';

/// Publish the selected LAN address without requiring a Bonjour installation.
class RegistryAdvertiser {
  RegistryAdvertiser(this.ip, this.port);
  final String ip;
  final int port;
  final _group = InternetAddress(MdnsQuerier.mdnsGroup);
  RawDatagramSocket? _socket;
  final _names = <String>{};

  Uint8List packet(int ttl) {
    List<int> word(int n) => [n >> 8 & 255, n & 255];
    List<int> name(String n) {
      _names.add(n);
      return [
        for (final part in n.split('.')) ...[part.length, ...part.codeUnits],
        0,
      ];
    }

    final id = 'studio-${ip.replaceAll('.', '-')}-$port';
    final host = '$id.local';
    final records = BytesBuilder();
    var count = 0;
    void add(String owner, int type, List<int> value) {
      count++;
      records.add([
        ...name(owner),
        ...word(type),
        ...word(type == 12 ? 1 : 0x8001),
        0,
        0,
        ...word(ttl),
        ...word(value.length),
        ...value,
      ]);
    }

    for (final api in ['register', 'registration', 'query']) {
      final service = '_nmos-$api._tcp.local';
      final instance = '$id.$service';
      add(service, MdnsType.ptr, name(instance));
      add(instance, MdnsType.srv, [0, 0, 0, 0, ...word(port), ...name(host)]);
      add(instance, MdnsType.txt, [
        for (final text in [
          'api_proto=http',
          'api_ver=v1.3',
          'api_auth=false',
          'pri=100',
        ]) ...[text.length, ...text.codeUnits],
      ]);
    }
    add(host, MdnsType.a, InternetAddress(ip).rawAddress);
    return Uint8List.fromList([
      0,
      0,
      0x84,
      0,
      0,
      0,
      ...word(count),
      0,
      0,
      0,
      0,
      ...records.takeBytes(),
    ]);
  }

  Future<void> start(void Function(Object) onError) async {
    final iface = (await MdnsQuerier.usableInterfaces()).firstWhere(
      (i) => i.addresses.any((a) => a.address == ip),
    );
    final socket = _socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      MdnsQuerier.mdnsPort,
      reuseAddress: true,
    );
    // Winsock IPPROTO_IP / IP_MULTICAST_IF takes a network-order IPv4.
    socket.setRawOption(RawSocketOption(0, 9, InternetAddress(ip).rawAddress));
    socket.multicastHops = 255;
    socket.joinMulticast(_group, iface);
    final response = packet(30);
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      try {
        final d = socket.receive();
        if (d == null || !asksForService(d.data, _names)) return;
        if (d.port == MdnsQuerier.mdnsPort) {
          socket.send(response, _group, d.port);
        } else {
          final reply = Uint8List.fromList(response)..setRange(0, 2, d.data);
          socket.send(reply, d.address, d.port);
        }
      } on SocketException catch (e) {
        onError(e);
      }
    }, onError: onError);
    socket.send(response, _group, MdnsQuerier.mdnsPort);
  }

  void close() {
    try {
      _socket?.send(packet(0), _group, MdnsQuerier.mdnsPort);
    } on SocketException {
      // The interface may already be gone.
    } finally {
      _socket?.close();
      _socket = null;
    }
  }
}
