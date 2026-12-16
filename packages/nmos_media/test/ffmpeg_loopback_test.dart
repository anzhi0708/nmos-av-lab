import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nmos_media/nmos_media.dart';
import 'package:nmos_media/src/h264_transport_stream.dart';

void main() {
  test('FFmpeg RTP burst survives loopback and decodes to 30 frames', () async {
    final host = InternetAddress.loopbackIPv4;
    final input = await RawDatagramSocket.bind(host, 0);
    final port = input.port;
    var output = await RawDatagramSocket.bind(host, 0);
    while ((output.port - port).abs() < 2 || output.port > 65534) {
      final previous = output;
      output = await RawDatagramSocket.bind(host, 0);
      previous.close();
    }
    if (Platform.isWindows) {
      output.setRawOption(
        RawSocketOption.fromInt(
          RawSocketOption.levelSocket,
          0x1002,
          1024 * 1024,
        ),
      );
    }
    addTearDown(output.close);
    input.close();
    final dir = await Directory.systemTemp.createTemp('nmos-video-');
    addTearDown(() => dir.delete(recursive: true));
    final router = RtpRouter(localPortBase: output.port);
    addTearDown(router.close);
    final ts = BytesBuilder(copy: false);
    output.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = output.receive();
      if (datagram != null) ts.add(datagram.data);
    });
    final sdp =
        '''v=0
o=- 0 0 IN IP4 ${host.address}
s=loopback test
c=IN IP4 ${host.address}
t=0 0
m=video $port RTP/AVP 110
a=rtpmap:110 H264/90000
a=fmtp:110 packetization-mode=1
''';
    final target = await router.subscribe(
      receiverKey: 'test',
      key: RtpSubscriptionKey(
        interfaceIp: host.address,
        destinationAddress: host.address,
        destinationPort: port,
      ),
      mux: H264TransportStream(sdp),
    );
    expect(target.localRtpPort, output.port);
    final result = await Process.run('ffmpeg', [
      '-hide_banner',
      '-loglevel',
      'error',
      '-re',
      '-f',
      'lavfi',
      '-i',
      'testsrc2=size=640x360:rate=30',
      '-frames:v',
      '30',
      '-an',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-tune',
      'zerolatency',
      '-b:v',
      '1M',
      '-payload_type',
      '110',
      '-f',
      'rtp',
      'rtp://${host.address}:$port?pkt_size=1200',
    ], workingDirectory: dir.path);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(
      ts.length,
      greaterThan(0),
      reason: router.statisticsFor('test')!.snapshot().toJson().toString(),
    );
    await File('${dir.path}/video.ts').writeAsBytes(ts.takeBytes());
    final decode = await Process.run('ffmpeg', [
      '-v',
      'error',
      '-xerror',
      '-i',
      'video.ts',
      '-f',
      'framemd5',
      '-',
    ], workingDirectory: dir.path);
    expect(decode.exitCode, 0, reason: decode.stderr.toString());
    expect(
      RegExp(
        r'^0,',
        multiLine: true,
      ).allMatches(decode.stdout as String).length,
      30,
      reason:
          router.statisticsFor('test')!.snapshot().toJson().toString() +
          decode.stdout.toString(),
    );
  }, skip: Platform.environment['NMOS_TEST_FFMPEG'] != '1');
}
