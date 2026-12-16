import 'dart:convert';
import 'dart:io';

import 'package:nmos_network/nmos_network.dart';
import 'package:studio/portable_registry.dart';

// Exercise a real packaged Registry on a spare port on a private test LAN.
Future<void> main(List<String> args) async {
  final ip = args[0];
  final port = int.parse(args[1]);
  final exe = File(args[2]).absolute;
  final owner = PortableRegistry(stdout.writeln, port: port, executable: exe);
  final peer = PortableRegistry(stdout.writeln, port: port, executable: exe);
  final http = HttpClient()..findProxy = (_) => 'DIRECT';
  final base = 'http://$ip:$port/x-nmos';
  Future<dynamic> request(String path, [Object? body]) async {
    final r = await http.openUrl(
      body == null ? 'GET' : 'POST',
      Uri.parse(path),
    );
    if (body != null) {
      r.headers.contentType = ContentType.json;
      r.write(jsonEncode(body));
    }
    final resp = await r.close();
    final text = await utf8.decoder.bind(resp).join();
    if (resp.statusCode >= 300) throw StateError('${resp.statusCode} $text');
    return jsonDecode(text);
  }

  try {
    final url = await owner.select(ip, null);
    if (!owner.running || url == null) throw StateError('No new child');
    if (await peer.select(ip, null) != url || peer.running) {
      throw StateError('Duplicate');
    }
    await peer.close();
    final scan = await MdnRegistryDiscovery().discover(
      preferInterfaceIp: ip,
      duration: const Duration(seconds: 2),
      probe: (s) async =>
          Uri.parse(s).port == port && await isRegistrationApi(s),
    );
    stdout.writeln(scan.candidates.map((c) => c.selectedUrl));
    if (scan.selectedUrl != '$base/registration/v1.3') {
      throw StateError('mDNS failed');
    }
    if (args.length > 3) {
      final node = await request('${args[3]}/x-nmos/node/v1.3/self/');
      await request('$base/registration/v1.3/resource', {
        'type': 'node',
        'data': node,
      });
      final result = await request('$base/query/v1.3/nodes/${node["id"]}');
      if (result['id'] != node['id']) throw StateError('Query failed');
      stdout.writeln('Registered and queried ${result["id"]}');
    }
    final subscription = await request('$base/query/v1.3/subscriptions', {
      'max_update_rate_ms': 100,
      'persist': false,
      'resource_path': '/nodes',
      'params': {},
      'secure': false,
    });
    final ws = await WebSocket.connect(subscription['ws_href'] as String);
    stdout.writeln('WebSocket ${subscription["ws_href"]}');
    await ws.close();
  } finally {
    http.close(force: true);
    await owner.close();
    await peer.close();
  }
  if (await isRegistrationApi('$base/registration/v1.3/')) {
    throw StateError('Still running');
  }
  stdout.writeln('Registry checks passed');
}
