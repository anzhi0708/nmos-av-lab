import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nmos_network/nmos_network.dart';

Future<bool> isRegistrationApi(String url) async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    Future<bool> check() async {
      final req = await client.getUrl(
        Uri.parse(url.endsWith('/') ? url : '$url/'),
      );
      req.followRedirects = false;
      final response = await req.close();
      if (response.statusCode != 200) return false;
      final data = jsonDecode(await utf8.decoder.bind(response).join());
      return data is List &&
          data.contains('health/') &&
          data.contains('resource/');
    }

    return await check().timeout(const Duration(seconds: 2));
  } on Object {
    return false;
  } finally {
    client.close(force: true);
  }
}

/// Owns only the child launched by this Studio session.
class PortableRegistry {
  PortableRegistry(this.log, {File? executable, this.port = 3212})
    : executable =
          executable ??
          File.fromUri(
            File(Platform.resolvedExecutable).parent.uri
                .resolve('nmos-cpp-registry.exe'),
          );

  final File executable;
  final int port;
  final void Function(String) log;
  final _listeners = <ServerSocket>[];
  final _connections = <Socket>{};
  Process? _child;
  RegistryAdvertiser? _advertiser;
  bool _closed = false;
  bool get running => _child != null && !_closed;

  Future<String?>? _pending;

  Future<String?> select(String ip, String? discovered) {
    return _pending ??= _select(
      ip,
      discovered,
    ).whenComplete(() => _pending = null);
  }

  Future<String?> _select(String ip, String? discovered) async {
    if (discovered != null || _closed || !Platform.isWindows) return discovered;
    String url(String host) => 'http://$host:$port/x-nmos/registration/v1.3/';
    for (final host in {ip, '127.0.0.1'}) {
      if (await isRegistrationApi(url(host))) return url(host);
    }
    if (_closed) return null;
    if (running) {
      log('Bundled Registry stopped responding, retrying discovery');
      await _release();
      return null;
    }
    if (!executable.existsSync()) {
      log('Bundled Registry missing: ${executable.path}');
      return null;
    }
    try {
      // HTTP.sys can reject non-loopback listeners for ordinary Windows users.
      // Let nmos-cpp map public HTTP/WS ports to two private loopback ports.
      final mappings = <Map<String, int>>[];
      final reservations = <ServerSocket>[];
      try {
        for (final external in [port, port + 1]) {
          final listener = await ServerSocket.bind(ip, external);
          _listeners.add(listener);
          final local = await ServerSocket.bind(
            InternetAddress.loopbackIPv4,
            0,
          );
          reservations.add(local);
          mappings.add({'client_port': external, 'server_port': local.port});
        }
      } finally {
        for (final s in reservations) {
          await s.close();
        }
      }
      if (_closed) return null;
      final settings = {
        'server_address': '127.0.0.1',
        'host_address': ip,
        'host_addresses': [ip],
        'http_port': port,
        'proxy_map': mappings,
        'domain': 'local.',
        'pri':
            2147483647, // Disable native advertising. Studio publishes DNS-SD.
        'registration_expiry_interval': 12,
        for (final api in [
          'admin',
          'settings',
          'logging',
          'mdns',
          'schemas',
          'system',
        ])
          '${api}_port': -1,
      };
      final child = _child = await Process.start(executable.path, [
        jsonEncode(settings),
      ], workingDirectory: executable.parent.path);
      child.stdout.drain<void>();
      child.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) {
            if (!_closed &&
                (line.contains('error:') || line.contains('fatal:'))) {
              log(line);
            }
          });
      child.exitCode.then((code) {
        if (!_closed) {
          log('Bundled Registry exited ($code)');
          unawaited(close());
        }
      });
      if (_closed) return null;
      for (var i = 0; i < _listeners.length; i++) {
        final target = mappings[i]['server_port']!;
        _listeners[i].listen(
          (socket) => _forward(socket, target),
          onError: (Object e) => log('$e'),
        );
      }
      for (var i = 0; i < 20 && !_closed; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (!_closed && await isRegistrationApi(url(ip)) && !_closed) {
          _advertiser = RegistryAdvertiser(ip, port);
          try {
            await _advertiser!.start((e) => log('mDNS: $e'));
          } on Object catch (e) {
            log('Cannot advertise Registry. Use ${url(ip)} manually: $e');
          }
          if (_closed) return null;
          log('Bundled Registry ready at ${url(ip)} (PID ${child.pid})');
          return url(ip);
        }
      }
      if (!_closed) throw StateError('Registry failed HTTP readiness check');
      return null;
    } finally {
      if (_closed || _advertiser == null) await _release();
    }
  }

  Future<void> _forward(Socket incoming, int target) async {
    _connections.add(incoming);
    Socket? backend;
    try {
      backend = await Socket.connect(
        InternetAddress.loopbackIPv4,
        target,
        timeout: const Duration(seconds: 2),
      );
      if (_closed) return;
      _connections.add(backend);
      await Future.any([
        backend.addStream(incoming),
        incoming.addStream(backend),
      ]);
    } on Object {
      // Clients can disconnect during startup and network changes.
    } finally {
      incoming.destroy();
      backend?.destroy();
      _connections.remove(incoming);
      _connections.remove(backend);
    }
  }

  Future<void> close() async {
    _closed = true;
    try {
      await _pending;
    } on Object {
      // The caller of select reports start failures.
    }
    await _release();
  }

  Future<void> _release() async {
    _closed = true;
    _advertiser?.close();
    final child = _child;
    _child = null;
    if (child != null) child.kill();
    for (final s in _connections.toList()) {
      s.destroy();
    }
    final listeners = _listeners.toList();
    _listeners.clear();
    for (final s in listeners) {
      await s.close();
    }
    if (child != null) await child.exitCode;
  }
}
