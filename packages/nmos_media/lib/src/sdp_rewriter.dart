/// SDP rewriting for local playback.
///
/// libmpv only plays from loopback; the RTP Router forwards the subscribed
/// network stream to a unique localhost port per Receiver player. This class
/// rewrites the SDP connection, media port, rtcp/source-filter lines so the
/// player listens on the forwarded loopback port.
library;

import 'package:nmos_core/nmos_core.dart';

class SdpRewriteResult {
  SdpRewriteResult({
    required this.sdp,
    required this.localPort,
    required this.sourceAddress,
    required this.sourcePort,
    required this.isMulticast,
  });

  final String sdp;
  final int localPort;
  final String sourceAddress;
  final int sourcePort;
  final bool isMulticast;
}

class SdpRewriter {
  /// Rewrites a validated single-leg H.264 video SDP so that its connection is
  /// `127.0.0.1` and the video media port is [localPort].
  ///
  /// Removes `a=source-filter` and `a=rtcp` lines because the local forwarder
  /// handles source filtering and does not need an RTCP port.
  static SdpRewriteResult rewriteForLocalPlayer(
    String originalSdp, {
    required int localPort,
    String loopback = '127.0.0.1',
    bool removeSourceFilter = true,
    bool removeRtcp = true,
  }) {
    final parsed = SdpDescription.parseSingleH264Video(originalSdp);
    final media = parsed.media.single;
    final conn = parsed.connectionFor(media)!;

    final out = <String>[];

    var mediaIndex = 0;

    for (final raw in originalSdp.split(RegExp(r'\r?\n'))) {
      final line = raw.trimRight();
      if (line.isEmpty) continue;
      if (line.startsWith('m=')) {

        mediaIndex++;
        if (mediaIndex == 1) {
          out.add('m=${media.type} $localPort ${media.protocol} ${media.formats.join(' ')}');
        }
        continue;
      }
      if (line.startsWith('c=')) {

        // Session-level connection in the original may contain TTL/count for
        // multicast; for loopback omit them.
        out.add('c=IN IP4 $loopback');
        continue;
      }
      if (removeSourceFilter && line.startsWith('a=source-filter:')) continue;
      if (removeRtcp && line.startsWith('a=rtcp:')) continue;
      out.add(line);
    }

    if (mediaIndex != 1) {
      throw SdpFormatException('Expected exactly one media section');
    }
    // Ensure a session-level c= line exists (parser guarantees effective one).
    final hasC = out.any((l) => l.startsWith('c='));
    if (!hasC) {
      final mIdx = out.indexWhere((l) => l.startsWith('m='));
      out.insert(mIdx, 'c=IN IP4 $loopback');
    }

    return SdpRewriteResult(
      sdp: '${out.join('\r\n')}\r\n',
      localPort: localPort,
      sourceAddress: conn.address,
      sourcePort: media.port,
      isMulticast: conn.isMulticast,
    );
  }

  /// Builds a minimal SDP describing a local UDP RTP source (used when only
  /// destination parameters are known, e.g. unicast without an SDP file).
  static String synthesizeLocalSdp({
    required int localPort,
    int payloadType = 96,
    String encoding = 'H264',
    int clockRate = 90000,
    String loopback = '127.0.0.1',
  }) =>
      'v=0\r\n'
      'o=- 0 0 IN IP4 $loopback\r\n'
      's=NMOS AV Lab local forward\r\n'
      'c=IN IP4 $loopback\r\n'
      't=0 0\r\n'
      'm=video $localPort RTP/AVP $payloadType\r\n'
      'a=rtpmap:$payloadType $encoding/$clockRate\r\n';
}

/// Extracts fields from an SDP relevant to the RTP router subscription.
class SdpStreamInfo {
  SdpStreamInfo({
    required this.connectionAddress,
    required this.port,
    required this.isMulticast,
    required this.payloadTypes,
    this.sourceFilterAddress,
    this.rtcpPort,
    this.hasH264,
  });

  final String connectionAddress;
  final int port;
  final bool isMulticast;
  final List<int> payloadTypes;
  final String? sourceFilterAddress;
  final int? rtcpPort;
  final bool? hasH264;

  static SdpStreamInfo fromSdp(String sdp) {
    final parsed = SdpDescription.parseSingleH264Video(sdp);
    final media = parsed.media.single;
    final conn = parsed.connectionFor(media)!;
    final filter = parsed.sourceFilterFor(media);

    final pts = <int>[];
    for (final f in media.formats) {
      final n = int.tryParse(f);
      if (n != null) pts.add(n);
    }
    return SdpStreamInfo(
      connectionAddress: conn.address,
      port: media.port,
      isMulticast: conn.isMulticast,
      payloadTypes: pts,
      sourceFilterAddress: filter?.sourceAddress,
      rtcpPort: media.rtcp?.port,
      hasH264: media.isH264,
    );
  }
}
