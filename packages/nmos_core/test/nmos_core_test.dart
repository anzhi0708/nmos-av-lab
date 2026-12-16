import 'dart:convert';
import 'dart:io';

import 'package:nmos_core/nmos_core.dart';
import 'package:test/test.dart';

const _sdp = '''v=0
o=- 0 0 IN IP4 127.0.0.1
s=No Name
c=IN IP4 239.100.0.1/1
t=0 0
a=tool:libavformat 63.6.100
m=video 5004 RTP/AVP 96
b=AS:1000
a=framerate:30
a=rtpmap:96 H264/90000
a=fmtp:96 packetization-mode=1
''';

NmosNodeState _buildNode() {
  final clock = TaiVersionClock();
  final node = NmosNode(
    id: '11111111-1111-4111-8111-111111111111',
    version: clock.next(),
    label: 'Test Node',
    description: 'test',
    href: 'http://10.0.0.5:8890/',
    hostname: '10.0.0.5',
    api: const NodeApi(
      endpoints: [NodeApiEndpoint(host: '10.0.0.5', port: 8890)],
    ),
  );
  final device = NmosDevice(
    id: '22222222-2222-4222-8222-222222222222',
    version: clock.next(),
    label: 'Device',
    description: 'test',
    nodeId: node.id,
  );
  return NmosNodeState(node: node, device: device, clock: clock);
}

void main() {
  group('TAI', () {
    test('format and compare', () {
      expect(Tai.parseToNanos('1:000000001'), 1000000001);
      expect(Tai.compare('1:000000002', '1:000000001') > 0, isTrue);
      expect(Tai.isValid('123:456'), isTrue);
      expect(Tai.isValid('abc'), isFalse);
    });

    test('TaiVersionClock is strictly monotonic', () {
      final clock = TaiVersionClock();
      final a = clock.next();
      final b = clock.next();
      final c = clock.next();
      expect(Tai.compare(b, a) > 0, isTrue);
      expect(Tai.compare(c, b) > 0, isTrue);
    });
  });

  group('IS-04 resource models', () {
    test('round-trip JSON for all resources', () {
      final state = _buildNode();
      state.addSender(
        id: '33333333-3333-4333-8333-333333333333',
        sourceId: '44444444-4444-4444-8444-444444444444',
        flowId: '55555555-5555-4555-8555-555555555555',
        label: 'Sender A',
        interfaceName: 'eth0',
      );
      state.addReceiver(
        id: '66666666-6666-4666-8666-666666666666',
        label: 'RX 1',
        interfaceName: 'eth0',
      );
      for (final r in state.allResources()) {
        final json = r.toJson();
        expect(json['id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
        expect(json['version'], matches(RegExp(r'^[0-9]+:[0-9]+$')));
        expect(json['tags'], isA<Map>());
        final decoded = jsonDecode(jsonEncode(json)) as Map<String, dynamic>;
        switch (r) {
          case NmosNode():
            expect(NmosNode.fromJson(decoded).toJson(), json);
          case NmosDevice():
            expect(NmosDevice.fromJson(decoded).toJson(), json);
          case NmosSource():
            expect(NmosSource.fromJson(decoded).toJson(), json);
          case NmosFlow():
            expect(NmosFlow.fromJson(decoded).toJson(), json);
          case NmosSender():
            expect(NmosSender.fromJson(decoded).toJson(), json);
          case NmosReceiver():
            expect(NmosReceiver.fromJson(decoded).toJson(), json);
          default:
            fail('unexpected resource');
        }
      }
    });

    test('UUID validation rejects uppercase/invalid', () {
      expect(isNmosUuid('11111111-1111-4111-8111-111111111111'), isTrue);
      expect(isNmosUuid('not-a-uuid'), isFalse);
      expect(isNmosUuid(null), isFalse);
    });
  });

  group('SDP parser', () {
    test('parses FFmpeg-style H264 SDP', () {
      final parsed = SdpDescription.parseSingleH264Video(_sdp);
      final media = parsed.media.single;
      expect(media.type, 'video');
      expect(media.port, 5004);
      expect(media.protocol, 'RTP/AVP');
      expect(media.isH264, isTrue);
      expect(media.rtpMaps.single.payloadType, 96);
      expect(media.rtpMaps.single.clockRate, 90000);
      expect(media.fmtps.single.packetizationMode, 1);
      expect(media.framerate, '30');
      expect(parsed.connectionFor(media)!.address, '239.100.0.1');
      expect(parsed.connectionFor(media)!.isMulticast, isTrue);
      expect(parsed.connectionFor(media)!.ttl, 1);
    });

    test('parses source-filter and rtcp and media-level connection', () {
      const sdp = '''v=0
o=- 0 0 IN IP4 127.0.0.1
s=test
c=IN IP4 239.0.0.1
t=0 0
m=video 6000 RTP/AVP 96 97
c=IN IP4 239.1.2.3
a=source-filter: incl IN IP4 239.1.2.3 10.0.0.9
a=rtcp:6001 IN IP4 239.1.2.3
a=rtpmap:96 H264/90000
a=fmtp:96 packetization-mode=1;profile-level-id=42e01f
''';
      final parsed = SdpDescription.parseSingleH264Video(sdp);
      final m = parsed.media.single;
      expect(parsed.connectionFor(m)!.address, '239.1.2.3');
      expect(parsed.sourceFilterFor(m)!.sourceAddress, '10.0.0.9');
      expect(m.rtcp!.port, 6001);
      expect(m.fmtps.single.parameters['profile-level-id'], '42e01f');
    });

    test('rejects non-H264, audio and multi-leg SDP', () {
      expect(
        () => SdpDescription.parseSingleH264Video(
            _sdp.replaceFirst('H264/90000', 'opus/48000')),
        throwsA(isA<SdpFormatException>()),
      );
      expect(
        () => SdpDescription.parseSingleH264Video(
            _sdp.replaceFirst('m=video', 'm=audio')),
        throwsA(isA<SdpFormatException>()),
      );
      expect(
        () => SdpDescription.parseSingleH264Video('$_sdp${_sdp.split('\n').skip(6).join('\n')}'),
        throwsA(isA<SdpFormatException>()),
      );
      expect(
        () => SdpDescription.parseSingleH264Video('garbage'),
        throwsA(isA<SdpFormatException>()),
      );
    });
  });

  group('IS-05 server logic', () {
    late NmosNodeState state;
    late Is05Server is05;
    late List<NmosResource> updated;
    late Map<String, SenderActiveConfig> senderEvents;
    late Map<String, ReceiverActiveConfig> receiverEvents;
    const senderId = '33333333-3333-4333-8333-333333333333';
    const sourceId = '44444444-4444-4444-8444-444444444444';
    const flowId = '55555555-5555-4555-8555-555555555555';
    const receiverId = '66666666-6666-4666-8666-666666666666';

    setUp(() {
      state = _buildNode();
      state.addSender(
        id: senderId,
        sourceId: sourceId,
        flowId: flowId,
        label: 'Sender A',
        interfaceName: 'eth0',
      );
      state.addReceiver(id: receiverId, label: 'RX 1', interfaceName: 'eth0');
      updated = [];
      senderEvents = {};
      receiverEvents = {};
      is05 = Is05Server(
        nodeState: state,
        nodeId: () => state.node.id,
        onResourceUpdated: (r) async => updated.add(r),
      );
      is05.addSender(SenderConnection(
        id: senderId,
        transportUrn: transportRtpMulticast,
        staged: const SenderStagedConfig(
          transportParams: [
            SenderTransportParams(sourceIp: 'auto', destinationIp: 'auto'),
          ],
        ),
        active: const SenderActiveConfig(transportParams: []),
        allowedSourceIps: {'10.0.0.5'},
        defaultDestinationIp: '239.100.0.1',
        defaultSourcePort: 16004,
        defaultDestinationPort: 5004,
        onActivate: (id, config) async {
          senderEvents[id] = config;
        },
        transportFileProvider: (id) => _sdp,
      ));
      is05.addReceiver(ReceiverConnection(
        id: receiverId,
        staged: const ReceiverStagedConfig(
          transportParams: [ReceiverTransportParams(interfaceIp: 'auto')],
        ),
        active: const ReceiverActiveConfig(
          transportParams: [ReceiverTransportParams(interfaceIp: '10.0.0.5')],
        ),
        localInterfaceIp: '10.0.0.5',
        defaultDestinationPort: 5004,
        onActivate: (id, config) async {
          receiverEvents[id] = config;
        },
      ));
    });

    test('rebind active media without activating pending edits', () async {
      const immediate = {'mode': 'activate_immediate'};
      await is05.patchSenderStaged(senderId, {
        'master_enable': true,
        'transport_params': [
          {'source_ip': '10.0.0.5', 'destination_port': 6010, 'rtp_enabled': true}
        ],
        'activation': immediate,
      });
      await is05.patchReceiverStaged(receiverId, {
        'sender_id': senderId,
        'master_enable': true,
        'transport_file': {'type': 'application/sdp', 'data': _sdp},
        'transport_params': [
          {'interface_ip': '10.0.0.5', 'destination_port': 6010, 'rtp_enabled': true}
        ],
        'activation': immediate,
      });
      await is05.patchSenderStaged(senderId, {
        'transport_params': [{'destination_port': 7000}],
      });
      await is05.patchReceiverStaged(receiverId, {'master_enable': false});
      state.updateEndpoint(host: '10.1.0.2', port: 8890, interfaces: const [
        NodeInterface(name: 'wlan0', chassisId: null, portId: '02-00-00-00-00-01'),
      ]);
      await is05.rebindMedia('10.1.0.2');
      expect(state.senders[senderId]!.interfaceBindings, ['wlan0']);
      expect(state.receivers[receiverId]!.interfaceBindings, ['wlan0']);
      expect(state.senders[senderId]!.manifestHref, startsWith('http://10.1.0.2:8890/'));
      expect(senderEvents[senderId]!.transportParams.single.sourceIp, '10.1.0.2');
      expect(senderEvents[senderId]!.transportParams.single.destinationPort, 6010);
      expect(is05.senders[senderId]!.staged.transportParams.single.destinationPort, 7000);
      final active = receiverEvents[receiverId]!;
      expect(active.isReceiving, isTrue);
      expect(active.senderId, senderId);
      expect(active.transportParams.single.interfaceIp, '10.1.0.2');
      expect(active.transportParams.single.destinationPort, 6010);
      expect(active.transportFile.data, _sdp);
      expect(is05.receivers[receiverId]!.staged.masterEnable, isFalse);
    });

    test('rebind leaves stopped senders and receivers off', () async {
      await is05.rebindMedia('10.1.0.2');
      expect(senderEvents, isEmpty);
      expect(receiverEvents, isEmpty);
      expect(is05.receivers[receiverId]!.allowedInterfaceIps, {'10.1.0.2'});
      expect(is05.senders[senderId]!.allowedSourceIps, {'10.1.0.2'});
    });

    test('encoder exits before USB link loss, retry unless explicitly stopped', () async {
      final tx = is05.senders[senderId]!;
      const immediate = {'mode': 'activate_immediate'};
      await is05.patchSenderStaged(senderId, {
        'master_enable': true,
        'transport_params': [{'rtp_enabled': true}],
        'activation': immediate,
      });
      void exitEncoder() {
        tx.interrupted = tx.active;
        tx.active = SenderActiveConfig(transportParams: tx.active.transportParams);
        state.updateSenderSubscription(senderId, active: false);
        senderEvents.clear();
      }
      exitEncoder();
      await is05.rebindMedia('10.1.0.2');
      expect(senderEvents[senderId]!.isSending, isTrue);
      expect(state.senders[senderId]!.subscription.active, isTrue);
      expect(tx.interrupted, isNull);
      exitEncoder();
      await is05.patchSenderStaged(senderId, {
        'master_enable': false, 'activation': immediate,
      });
      senderEvents.clear();
      await is05.rebindMedia('10.1.0.3');
      expect(senderEvents, isEmpty);
      expect(tx.interrupted, isNull);
    });

    test('sender staged-only PATCH does not activate', () async {
      final res = await is05.patchSenderStaged(senderId, {
        'master_enable': true,
        'transport_params': [
          {'rtp_enabled': true}
        ],
      });
      expect(senderEvents, isEmpty);
      expect(res['master_enable'], true);
      expect(res['activation']['mode'], isNull);
    });

    test('sender immediate activation resolves auto params and updates subscription', () async {
      final res = await is05.patchSenderStaged(senderId, {
        'master_enable': true,
        'transport_params': [
          {'source_ip': 'auto', 'destination_ip': 'auto', 'rtp_enabled': true}
        ],
        'activation': {'mode': 'activate_immediate', 'requested_time': null},
      });
      expect(senderEvents[senderId], isNotNull);
      final active = senderEvents[senderId]!;
      expect(active.transportParams.first.sourceIp, '10.0.0.5');
      expect(active.transportParams.first.destinationIp, '239.100.0.1');
      expect(active.transportParams.first.sourcePort, 16004);
      expect(active.transportParams.first.destinationPort, 5004);
      expect(res['activation']['mode'], 'activate_immediate');
      expect(res['activation']['activation_time'], isNotNull);
      expect(state.senders[senderId]!.subscription.active, isTrue);
      expect(updated.any((r) => r is NmosSender), isTrue);
      // Subsequent GET-like view has activation cleared.
      final stagedGet = is05.senders[senderId]!.staged.toStagedGetJson();
      expect(stagedGet['activation']['mode'], isNull);
    });

    test('sender rejects scheduled activation with 501', () async {
      expect(
        () => is05.patchSenderStaged(senderId, {
          'activation': {'mode': 'activate_scheduled_relative', 'requested_time': '1:0'},
        }),
        throwsA(isA<NmosApiException>().having((e) => e.statusCode, 'code', 501)),
      );
    });

    test('sender rejects multicast destination for unicast sender', () async {
      is05.senders[senderId] = SenderConnection(
        id: senderId,
        transportUrn: transportRtpUnicast,
        staged: const SenderStagedConfig(
          transportParams: [
            SenderTransportParams(sourceIp: 'auto', destinationIp: 'auto'),
          ],
        ),
        active: const SenderActiveConfig(transportParams: []),
        allowedSourceIps: {'10.0.0.5'},
        onActivate: (id, config) async {},
      );
      expect(
        () => is05.patchSenderStaged(senderId, {
          'master_enable': true,
          'transport_params': [
            {'destination_ip': '239.100.0.1'}
          ],
          'activation': {'mode': 'activate_immediate'},
        }),
        throwsA(isA<NmosApiException>()),
      );
    });

    test('receiver immediate activation parses SDP and applies Riedel unicast compat', () async {
      final res = await is05.patchReceiverStaged(receiverId, {
        'sender_id': senderId,
        'master_enable': true,
        'transport_file': {'data': _sdp, 'type': 'application/sdp'},
        // Controller mistakenly puts this receiver's own address in multicast_ip.
        'transport_params': [
          {
            'source_ip': null,
            'multicast_ip': '10.0.0.5',
            'interface_ip': 'auto',
            'destination_port': 'auto',
          }
        ],
        'activation': {'mode': 'activate_immediate'},
      });
      expect(res['master_enable'], true);
      final active = receiverEvents[receiverId]!;
      final p = active.transportParams.first;
      expect(p.multicastIp, isNull); // normalized to null
      expect(p.interfaceIp, '10.0.0.5');
      expect(p.destinationPort, 5004);
      expect(p.rtpEnabled, isTrue);
      expect(state.receivers[receiverId]!.subscription.active, isTrue);
      expect(state.receivers[receiverId]!.subscription.senderId, senderId);
    });

    test('receiver rejects non-multicast multicast_ip that is not local address', () async {
      expect(
        () => is05.patchReceiverStaged(receiverId, {
          'master_enable': true,
          'transport_file': {'data': _sdp, 'type': 'application/sdp'},
          'transport_params': [
            {'multicast_ip': '10.0.0.99'}
          ],
          'activation': {'mode': 'activate_immediate'},
        }),
        throwsA(isA<NmosApiException>().having((e) => e.statusCode, 'code', 400)),
      );
    });

    test('receiver rejects activation without transport file', () async {
      expect(
        () => is05.patchReceiverStaged(receiverId, {
          'master_enable': true,
          'activation': {'mode': 'activate_immediate'},
        }),
        throwsA(isA<NmosApiException>()),
      );
    });

    test('receiver explicit transport params override SDP values', () async {
      await is05.patchReceiverStaged(receiverId, {
        'master_enable': true,
        'transport_file': {'data': _sdp, 'type': 'application/sdp'},
        'transport_params': [
          {'destination_port': 6004}
        ],
        'activation': {'mode': 'activate_immediate'},
      });
      final p = receiverEvents[receiverId]!.transportParams.first;
      expect(p.destinationPort, 6004);
      expect(p.multicastIp, '239.100.0.1');
    });

    test('bulk receiver returns per-resource codes', () async {
      final results = await is05.bulkReceiver([
        {
          'id': receiverId,
          'params': {
            'master_enable': false,
            'activation': {'mode': 'activate_immediate'},
          },
        },
        {
          'id': '77777777-7777-4777-8777-777777777777',
          'params': {
            'master_enable': false,
            'activation': {'mode': 'activate_immediate'},
          },
        },
      ]);
      expect(results[0].code, 200);
      expect(results[1].code, 404);
    });
  });

  group('Embedded HTTP server', () {
    test('serves IS-04 Node API and IS-05 endpoints end-to-end', () async {
      final state = _buildNode();
      const senderId = '33333333-3333-4333-8333-333333333333';
      state.addSender(
        id: senderId,
        sourceId: '44444444-4444-4444-8444-444444444444',
        flowId: '55555555-5555-4555-8555-555555555555',
        label: 'Sender A',
        interfaceName: 'eth0',
      );
      final is05 = Is05Server(
        nodeState: state,
        nodeId: () => state.node.id,
        onResourceUpdated: (_) async {},
      );
      is05.addSender(SenderConnection(
        id: senderId,
        transportUrn: transportRtpMulticast,
        staged: const SenderStagedConfig(
          transportParams: [
            SenderTransportParams(sourceIp: '10.0.0.5', destinationIp: '239.100.0.1'),
          ],
        ),
        active: const SenderActiveConfig(transportParams: []),
        allowedSourceIps: {'10.0.0.5'},
        onActivate: (id, config) async {},
        transportFileProvider: (id) => is05.senders[id]!.active.isSending ? _sdp : null,
      ));
      final server = NmosHttpServer(nodeState: state, connectionServer: is05);
      await server.start(host: '127.0.0.1', port: 0);
      final client = HttpClient();
      try {
        Future<(int, String, String)> get(String path) async {
          final req = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}$path'));
          final res = await req.close();
          return (
            res.statusCode,
            res.headers.contentType?.mimeType ?? '',
            await res.transform(utf8.decoder).join(),
          );
        }

        Future<(int, String)> patch(String path, Object body) async {
          final req = await client.patchUrl(Uri.parse('http://127.0.0.1:${server.port}$path'));
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(body));
          final res = await req.close();
          return (res.statusCode, await res.transform(utf8.decoder).join());
        }

        expect((await get('/x-nmos/')).$1, 200);
        expect((await get('/x-nmos/node/v1.3/')).$3, contains('self/'));
        final self = await get('/x-nmos/node/v1.3/self/');
        expect(self.$1, 200);
        expect(jsonDecode(self.$3)['id'], state.node.id);
        final senders = await get('/x-nmos/node/v1.3/senders/');
        expect((jsonDecode(senders.$3) as List).single['id'], senderId);
        final single = await get('/x-nmos/node/v1.3/senders/$senderId/');
        expect(single.$1, 200);

        expect((await get('/x-nmos/connection/v1.1/')).$1, 200);
        final list = await get('/x-nmos/connection/v1.1/single/senders/');
        expect(list.$3, contains(senderId));
        final constraints = await get('/x-nmos/connection/v1.1/single/senders/$senderId/constraints/');
        expect((jsonDecode(constraints.$3) as List).single['source_ip']['enum'], contains('10.0.0.5'));
        expect((await get('/x-nmos/connection/v1.1/single/senders/$senderId/transporttype/')).$3, contains('urn:x-nmos:transport:rtp'));

        // Not active yet -> 404 transportfile.
        expect((await get('/x-nmos/connection/v1.1/single/senders/$senderId/transportfile/')).$1, 404);

        // Activate.
        final (code, body) = await patch(
          '/x-nmos/connection/v1.1/single/senders/$senderId/staged/',
          {
            'master_enable': true,
            'transport_params': [
              {'rtp_enabled': true}
            ],
            'activation': {'mode': 'activate_immediate', 'requested_time': null},
          },
        );
        expect(code, 200, reason: body);
        final tf = await get('/x-nmos/connection/v1.1/single/senders/$senderId/transportfile/');
        expect(tf.$1, 200);
        expect(tf.$2, 'application/sdp');
        expect(tf.$3, contains('m=video'));

        // Invalid PATCH returns structured error, no crash.
        final (badCode, badBody) = await patch(
          '/x-nmos/connection/v1.1/single/senders/$senderId/staged/',
          {'master_enable': 'yes'},
        );
        expect(badCode, 400);
        expect(jsonDecode(badBody)['code'], 400);

        // Unknown resource 404.
        expect((await get('/x-nmos/node/v1.3/senders/00000000-0000-4000-8000-000000000000/')).$1, 404);
      } finally {
        client.close(force: true);
        await server.stop();
      }
    });
  });

  group('Registration client', () {
    test('normalizeRegistrationUrl', () {
      expect(
        RegistryClient.normalizeRegistrationUrl('192.168.1.10:3212'),
        'http://192.168.1.10:3212/x-nmos/registration/v1.3',
      );
      expect(
        RegistryClient.normalizeRegistrationUrl('http://10.0.0.1:3212/x-nmos/registration/'),
        'http://10.0.0.1:3212/x-nmos/registration/v1.3',
      );
      expect(
        RegistryClient.normalizeRegistrationUrl('http://h:3212/x-nmos/registration/v1.3/'),
        'http://h:3212/x-nmos/registration/v1.3',
      );
    });

    test('registration updates do not delete the node and its children', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final calls = <String>[];
      server.listen((req) async {
        calls.add(req.method);
        await req.drain<void>();
        req.response.statusCode = 200;
        req.response.write('{}');
        await req.response.close();
      });
      final state = _buildNode();
      final manager = RegistrationManager(
        client: RegistryClient(registrationUrl: 'http://127.0.0.1:${server.port}'),
        getResources: state.allResources,
        nodeId: () => state.node.id,
      );
      try {
        await manager.registerAll();
        expect(calls, ['POST', 'POST', 'POST']);
        expect(manager.state, RegistrationState.registered);
        manager.detach();
        await manager.registerAll();
        expect(calls.length, 3);
      } finally {
        manager.client.close();
        await server.close(force: true);
      }
    });

    test('registration failure is classified as unavailable', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        req.response.statusCode = 503;
        req.response.write('down');
        await req.response.close();
      });
      final client = RegistryClient(
        registrationUrl: 'http://127.0.0.1:${server.port}/x-nmos/registration/v1.3',
      );
      final state = _buildNode();
      try {
        await expectLater(
          client.register(state.node),
          throwsA(isA<NmosRegistryUnavailable>()),
        );
      } finally {
        client.close();
        await server.close(force: true);
      }
    });
  });
}
