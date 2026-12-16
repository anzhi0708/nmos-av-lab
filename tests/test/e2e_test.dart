// Cross-package integration test: IS-04 Node API + IS-05 activation over HTTP
// drives the media RTP Router / SDP rewriter and forwards RTP to a loopback
// player port. No media_kit/libmpv is involved.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nmos_core/nmos_core.dart';
import 'package:nmos_media/nmos_media.dart';
import 'package:nmos_network/nmos_network.dart';

Uint8List rtpPacket(int seq) {
  final data = Uint8List(64);
  data[0] = 0x80;
  data[1] = 96;
  data[2] = (seq >> 8) & 0xFF;
  data[3] = seq & 0xFF;
  data[8] = 0xAA;
  data[9] = 0xBB;
  data[10] = 0xCC;
  data[11] = 0xDD;
  return data;
}

void main() {
  test('PATCH activate receiver over HTTP -> RtpRouter forwards RTP to loopback', () async {
    const nodeId = '11111111-1111-4111-8111-111111111111';
    const deviceId = '22222222-2222-4222-8222-222222222222';
    const receiverId = '66666666-6666-4666-8666-666666666666';
    final clock = TaiVersionClock();
    final node = NmosNode(
      id: nodeId,
      version: clock.next(),
      label: 'IT Node',
      description: 'integration',
      href: 'http://127.0.0.1/',
      api: const NodeApi(endpoints: [NodeApiEndpoint(host: '127.0.0.1', port: 8889)]),
    );
    final device = NmosDevice(
      id: deviceId,
      version: clock.next(),
      label: 'IT Device',
      description: 'integration',
      nodeId: nodeId,
    );
    final state = NmosNodeState(node: node, device: device, clock: clock);
    state.addReceiver(id: receiverId, label: 'IT RX', interfaceName: 'lo');

    final router = RtpRouter(localPortBase: 19004);
    RtpTarget? target;
    final is05 = Is05Server(
      nodeState: state,
      nodeId: () => state.node.id,
      onResourceUpdated: (_) async {},
    );
    is05.addReceiver(ReceiverConnection(
      id: receiverId,
      staged: const ReceiverStagedConfig(
        transportParams: [ReceiverTransportParams(interfaceIp: 'auto')],
      ),
      active: const ReceiverActiveConfig(
        transportParams: [ReceiverTransportParams(interfaceIp: '127.0.0.1')],
      ),
      localInterfaceIp: '127.0.0.1',
      defaultDestinationPort: 5004,
      onActivate: (id, active) async {
        final p = active.transportParams.first;
        // Unicast media to loopback for this integration test.
        target = await router.subscribe(
          receiverKey: id,
          key: RtpSubscriptionKey(
            interfaceIp: '127.0.0.1',
            destinationAddress: '127.0.0.1',
            destinationPort: p.destinationPort as int,
          ),
        );
      },
    ));

    final server = NmosHttpServer(nodeState: state, connectionServer: is05);
    await server.start(host: '127.0.0.1', port: 0);
    final client = HttpClient();
    final localUdp = 19876;
    final playerSocket = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 19004);

    try {
      // 1. Node API exposes the receiver.
      final listReq = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/x-nmos/node/v1.3/receivers/'));
      final listRes = await listReq.close();
      final listBody = jsonDecode(await listRes.transform(utf8.decoder).join()) as List;
      expect(listBody.single['id'], receiverId);

      // 2. Unicast SDP addressed to 127.0.0.1:localUdp.
      final sdp = 'v=0\r\n'
          'o=- 0 0 IN IP4 127.0.0.1\r\n'
          's=IT\r\n'
          'c=IN IP4 127.0.0.1\r\n'
          't=0 0\r\n'
          'm=video $localUdp RTP/AVP 96\r\n'
          'a=rtpmap:96 H264/90000\r\n'
          'a=fmtp:96 packetization-mode=1\r\n';

      // 3. Controller-style PATCH with immediate activation.
      final patchReq = await client.patchUrl(
        Uri.parse('http://127.0.0.1:${server.port}/x-nmos/connection/v1.1/single/receivers/$receiverId/staged/'),
      );
      patchReq.headers.contentType = ContentType.json;
      patchReq.write(jsonEncode({
        'sender_id': '33333333-3333-4333-8333-333333333333',
        'master_enable': true,
        'transport_file': {'data': sdp, 'type': 'application/sdp'},
        'transport_params': [
          {'interface_ip': 'auto', 'destination_port': 'auto', 'rtp_enabled': true}
        ],
        'activation': {'mode': 'activate_immediate', 'requested_time': null},
      }));
      final patchRes = await patchReq.close();
      final patchBody = await patchRes.transform(utf8.decoder).join();
      expect(patchRes.statusCode, 200, reason: patchBody);
      final parsedPatch = jsonDecode(patchBody) as Map<String, dynamic>;
      expect(parsedPatch['activation']['mode'], 'activate_immediate');
      expect(parsedPatch['activation']['activation_time'], isNotNull);

      // 4. Active endpoint shows resolved parameters and IS-04 subscription updated.
      final activeReq = await client.getUrl(
        Uri.parse('http://127.0.0.1:${server.port}/x-nmos/connection/v1.1/single/receivers/$receiverId/active/'),
      );
      final activeBody = jsonDecode(await (await activeReq.close()).transform(utf8.decoder).join()) as Map<String, dynamic>;
      final activeParams = (activeBody['transport_params'] as List).first as Map<String, dynamic>;
      expect(activeParams['interface_ip'], '127.0.0.1');
      expect(activeParams['destination_port'], localUdp);
      expect(state.receivers[receiverId]!.subscription.active, isTrue);

      // 5. Router subscribed and rewrote SDP for the local player.
      expect(router.subscriptionCount, 1);
      expect(target, isNotNull);
      final rewritten = SdpRewriter.rewriteForLocalPlayer(sdp, localPort: target!.localRtpPort);
      final reparsed = SdpDescription.parseSingleH264Video(rewritten.sdp);
      expect(reparsed.media.single.port, target!.localRtpPort);
      expect(reparsed.connectionFor(reparsed.media.single)!.address, '127.0.0.1');

      // 6. Send RTP to the subscribed port: player loopback port receives it.
      final received = <int>[];
      final sub = playerSocket.listen((e) {
        if (e == RawSocketEvent.read) {
          final d = playerSocket.receive();
          if (d != null) received.add(d.data.length);
        }
      });
      final sender = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      for (var i = 1; i <= 4; i++) {
        sender.send(rtpPacket(i), InternetAddress.loopbackIPv4, localUdp);
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      final deadline = DateTime.now().add(const Duration(milliseconds: 800));
      while (received.length < 2 && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      sender.close();
      await sub.cancel();
      expect(received.length, greaterThanOrEqualTo(2));

      // 7. Disconnect -> router unsubscribes and IS-04 subscription clears.
      final discReq = await client.patchUrl(
        Uri.parse('http://127.0.0.1:${server.port}/x-nmos/connection/v1.1/single/receivers/$receiverId/staged/'),
      );
      discReq.headers.contentType = ContentType.json;
      discReq.write(jsonEncode({
        'master_enable': false,
        'activation': {'mode': 'activate_immediate', 'requested_time': null},
      }));
      final discRes = await discReq.close();
      await discRes.drain<void>();
      expect(discRes.statusCode, 200);
      expect(state.receivers[receiverId]!.subscription.active, isFalse);
    } finally {
      playerSocket.close();
      client.close(force: true);
      await server.stop();
      await router.close();
    }
  });

  test('registry TXT compatibility helper accepts v1.3 dev registry', () {
    final txt = parseTxtRecord('api_ver=v1.3\napi_proto=http\napi_auth=false\npri=100');
    expect(txtRecordCompatible(txt), isTrue);
  });
}
