import 'dart:io';
import 'dart:typed_data';

import 'package:nmos_core/nmos_core.dart';
import 'package:nmos_media/nmos_media.dart';
import 'package:nmos_media/src/h264_transport_stream.dart';
import 'package:flutter_test/flutter_test.dart';

const _sdp = '''v=0
o=- 0 0 IN IP4 127.0.0.1
s=No Name
c=IN IP4 239.100.0.1/1
t=0 0
m=video 5004 RTP/AVP 96
a=rtpmap:96 H264/90000
a=fmtp:96 packetization-mode=1
a=source-filter: incl IN IP4 239.100.0.1 10.0.0.5
a=rtcp:5005 IN IP4 239.100.0.1
''';

Uint8List _rtpPacket({int seq = 1, int pt = 96, int len = 120}) {
  final data = Uint8List(len);
  data[0] = 0x80;
  data[1] = pt;
  data[2] = (seq >> 8) & 0xFF;
  data[3] = seq & 0xFF;
  data[4] = 0;
  data[5] = 0;
  data[6] = 0x03;
  data[7] = 0x20;
  data[8] = 0x11;
  data[9] = 0x22;
  data[10] = 0x33;
  data[11] = 0x44;
  return data;
}

void main() {
  group('H264 loopback', () {
    final output = <Uint8List>[];
    late H264TransportStream mux;
    setUp(() {
      output.clear();
      mux = H264TransportStream(_sdp.replaceAll('96', '110'));
    });

    void send(
      int seq,
      int time,
      List<int> data, {
      bool last = true,
      int pt = 110,
    }) {
      final bytes = _rtpPacket(
        seq: seq,
        pt: pt | (last ? 128 : 0),
        len: 12 + data.length,
      );
      bytes[7] = time;
      bytes.setAll(12, data);
      mux.add(bytes, output.add);
    }

    test('filters payload, combines STAP-A and FU-A across sequence wrap', () {
      send(5, 0, [0x65, 0], pt: 96);
      send(65534, 1, [24, 0, 2, 0x67, 1, 0, 2, 0x68, 2], last: false);
      send(65535, 1, [0x7c, 0x85, 3], last: false);
      expect(output, isEmpty);
      send(0, 1, [0x7c, 0x45, 4]);
      final ts = output.single;
      expect(ts.length, 3 * 188);
      for (final offset in [0, 188, 376]) {
        expect(ts[offset], 0x47);
      }
      expect(ts.sublist(ts.length - 19), [
        0,
        0,
        0,
        1,
        0x67,
        1,
        0,
        0,
        0,
        1,
        0x68,
        2,
        0,
        0,
        0,
        1,
        0x65,
        3,
        4,
      ]);
    });

    test('drops incomplete frames and resumes on a clean IDR', () {
      send(1, 1, [0x7c, 0x85, 1], last: false);
      send(3, 1, [0x7c, 0x45, 2]);
      send(4, 2, [0x41, 3]);
      send(5, 3, [24, 0, 9, 1]);
      expect(output, isEmpty);
      send(6, 4, [0x65, ...List.filled(4000, 1)]);
      expect(output.length, greaterThan(1));
      for (final d in output) {
        expect(d.length % 188, 0);
        expect(d.length, lessThanOrEqualTo(1316));
      }
    });
  });

  group('SdpRewriter', () {
    test('rewrites connection, media port and strips source-filter/rtcp', () {
      final result = SdpRewriter.rewriteForLocalPlayer(_sdp, localPort: 15004);
      expect(result.localPort, 15004);
      expect(result.sourceAddress, '239.100.0.1');
      expect(result.sourcePort, 5004);
      expect(result.isMulticast, isTrue);
      expect(result.sdp, contains('c=IN IP4 127.0.0.1'));
      expect(result.sdp, contains('m=video 15004 RTP/AVP 96'));
      expect(result.sdp, isNot(contains('a=source-filter')));
      expect(result.sdp, isNot(contains('a=rtcp')));
      expect(result.sdp, contains('a=rtpmap:96 H264/90000'));
      // Rewritten SDP must still parse as a valid single-leg H264 SDP.
      final parsed = SdpDescription.parseSingleH264Video(result.sdp);
      expect(parsed.connectionFor(parsed.media.single)!.address, '127.0.0.1');
      expect(parsed.media.single.port, 15004);
      expect(parsed.connectionFor(parsed.media.single)!.isMulticast, isFalse);
    });

    test('SdpStreamInfo extracts stream parameters', () {
      final info = SdpStreamInfo.fromSdp(_sdp);
      expect(info.connectionAddress, '239.100.0.1');
      expect(info.port, 5004);
      expect(info.isMulticast, isTrue);
      expect(info.payloadTypes, [96]);
      expect(info.rtcpPort, 5005);
      expect(info.hasH264, isTrue);
    });
  });

  group('RtpStatistics', () {
    test('counts packets, loss and out-of-order', () {
      final stats = RtpStatistics();
      final t0 = DateTime.now();
      expect(stats.onPacket(_rtpPacket(seq: 1), now: t0), isTrue);
      expect(stats.onPacket(_rtpPacket(seq: 2), now: t0), isTrue);
      // jump: seq 3,4 missing -> 2 lost
      expect(stats.onPacket(_rtpPacket(seq: 5), now: t0), isTrue);
      // late packet -> out of order
      expect(stats.onPacket(_rtpPacket(seq: 3), now: t0), isTrue);
      final snap = stats.snapshot();
      expect(snap.packets, 4);
      expect(snap.lostPackets, 2);
      expect(snap.outOfOrder, 1);
      expect(snap.bytes, 480);
      expect(snap.lastPayloadType, 96);
      expect(snap.lastSequence, 3);
    });

    test('rejects non-RTP data and RTCP range payload types', () {
      final stats = RtpStatistics();
      expect(stats.onPacket([1, 2, 3]), isFalse);
      final nonV2 = Uint8List.fromList(_rtpPacket());
      nonV2[0] = 0x00;
      expect(stats.onPacket(nonV2), isFalse);
      expect(stats.onPacket(_rtpPacket(pt: 70)), isFalse);
      expect(stats.packets, 0);
    });

    test('computes bitrate and pps over a window', () {
      final stats = RtpStatistics();
      final t0 = DateTime.utc(2026, 1, 1, 0, 0, 0);
      for (var i = 0; i < 10; i++) {
        stats.onPacket(
          _rtpPacket(seq: i + 1, len: 1000),
          now: t0.add(Duration(milliseconds: i * 100)),
        );
      }
      // Advance past 1 second so the window rolls over.
      stats.onPacket(
        _rtpPacket(seq: 11, len: 1000),
        now: t0.add(const Duration(milliseconds: 1200)),
      );
      final snap = stats.snapshot(
        now: t0.add(const Duration(milliseconds: 1200)),
      );
      final stopped = stats.snapshot(now: t0.add(const Duration(seconds: 4)));
      expect(stopped.pps, 0);
      expect(stopped.bitrateKbps, 0);
      expect(stopped.packets, 11);
      expect(snap.pps, greaterThan(0));
      expect(snap.bitrateKbps, greaterThan(0));
    });
  });

  group('RtpRouter', () {
    test('shares one subscription with refcounting and forwards to distinct local ports', () async {
      final router = RtpRouter(localPortBase: 17004);
      final key = RtpSubscriptionKey(
        interfaceIp: '127.0.0.1',
        destinationAddress: '127.0.0.1',
        destinationPort: 17777,
      );
      try {
        final a = await router.subscribe(receiverKey: 'rx-a', key: key);
        final b = await router.subscribe(receiverKey: 'rx-b', key: key);
        expect(router.subscriptionCount, 1);
        expect(a.localRtpPort, isNot(b.localRtpPort));
        expect(a.localRtpPort % 2, 0);
        expect(router.subscriptionForId(key.id)!.targetCount, 2);

        // Send a datagram to the subscribed port and verify both local targets
        // receive the forwarded copy.
        final receiverA = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          a.localRtpPort,
        );
        final receiverB = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          b.localRtpPort,
        );
        final gotA = <List<int>>[];
        final gotB = <List<int>>[];
        receiverA.listen((e) {
          if (e == RawSocketEvent.read) {
            final d = receiverA.receive();
            if (d != null) gotA.add(d.data);
          }
        });
        receiverB.listen((e) {
          if (e == RawSocketEvent.read) {
            final d = receiverB.receive();
            if (d != null) gotB.add(d.data);
          }
        });
        final sender = await RawDatagramSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        sender.send(_rtpPacket(seq: 1), InternetAddress.loopbackIPv4, 17777);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        sender.close();
        receiverA.close();
        receiverB.close();

        expect(gotA.length, 1);
        expect(gotB.length, 1);
        expect(router.statisticsForSubscriptionId(key.id)!.packets, 1);

        // Unsubscribe one: subscription stays.
        await router.unsubscribe('rx-a');
        expect(router.subscriptionCount, 1);
        expect(router.subscriptionForId(key.id)!.targetCount, 1);
        // Unsubscribe last: subscription closed.
        await router.unsubscribe('rx-b');
        expect(router.subscriptionCount, 0);
      } finally {
        await router.close();
      }
    });

    test(
      're-subscribing same receiver to same key returns same target',
      () async {
        final router = RtpRouter(localPortBase: 17104);
        const key = RtpSubscriptionKey(
          interfaceIp: '127.0.0.1',
          destinationAddress: '127.0.0.1',
          destinationPort: 17778,
        );
        try {
          final a = await router.subscribe(receiverKey: 'rx', key: key);
          final b = await router.subscribe(receiverKey: 'rx', key: key);
          expect(a.localRtpPort, b.localRtpPort);
          expect(router.subscriptionCount, 1);
        } finally {
          await router.close();
        }
      },
    );
  });

  group('SenderMediaConfig', () {
    test('builds argument array without shell quoting', () {
      const cfg = SenderMediaConfig(
        sourceIp: '10.200.0.1',
        destinationIp: '239.100.0.1',
        destinationPort: 5004,
        sourcePort: 16004,
      );
      final args = cfg.buildArguments('C:\\temp\\sender-a.sdp');
      expect(
        args,
        containsAllInOrder([
          '-f',
          'lavfi',
          '-i',
          'testsrc2=size=640x360:rate=30',
        ]),
      );
      expect(
        args,
        containsAll([
          '-c:v',
          'libx264',
          '-preset',
          'ultrafast',
          '-tune',
          'zerolatency',
          '-g',
          '30',
        ]),
      );
      final url = args.last;
      expect(url, startsWith('rtp://239.100.0.1:5004?'));
      expect(url, contains('localaddr=10.200.0.1'));
      expect(url, contains('localrtpport=16004'));
      expect(url, contains('localrtcpport=16005'));
      expect(url, contains('ttl=1'));
      expect(url, contains('pkt_size=1200'));
    });

    test('uses local video file with loop when configured', () {
      const cfg = SenderMediaConfig(
        sourceIp: '10.200.0.1',
        destinationIp: '239.100.0.2',
        destinationPort: 5006,
        sourcePort: 16006,
        localVideoPath: 'C:\\videos\\clip.mp4',
      );
      final args = cfg.buildArguments('sender.sdp');
      expect(
        args,
        containsAllInOrder([
          '-stream_loop',
          '-1',
          '-i',
          'C:\\videos\\clip.mp4',
        ]),
      );
      expect(args, isNot(contains('lavfi')));
    });

    test('probeFfmpeg reports a version line or null', () async {
      final version = await probeFfmpeg('ffmpeg');
      if (version != null) {
        expect(version.toLowerCase(), contains('ffmpeg'));
      }
    });
  });
}
