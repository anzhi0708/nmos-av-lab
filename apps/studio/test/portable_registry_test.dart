import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studio/portable_registry.dart';

void main() {
  test('an existing Registry is used without starting a child', () async {
    final local = PortableRegistry((_) => fail('unexpected child'));
    const url = 'http://example.test:3212/x-nmos/registration/v1.3';
    expect(await local.select('127.0.0.1', url), url);
    expect(local.running, isFalse);
    await local.close();
    expect(await local.select('127.0.0.1', null), isNull);
  });

  test('an unrelated HTTP 200 is not a Registry', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) {
      req.response.write(req.uri.path == '/good/'
          ? '["resource/","health/"]'
          : '["not a registry"]');
      req.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';
    expect(await isRegistrationApi('$base/other'), isFalse);
    expect(await isRegistrationApi('$base/good'), isTrue);
  });
}
