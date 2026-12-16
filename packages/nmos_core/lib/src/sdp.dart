/// Generic SDP parser for single-leg H.264 video over RTP (RFC 4566).
///
/// The parser is line-oriented and handles session-level and media-level
/// attributes explicitly instead of relying on a regex tailored to one
/// FFmpeg output.
library;

class SdpFormatException implements Exception {
  SdpFormatException(this.message);

  final String message;

  @override
  String toString() => 'SdpFormatException: $message';
}

class SdpConnection {
  const SdpConnection({
    required this.address,
    this.networkType = 'IN',
    this.addressType = 'IP4',
    this.ttl,
    this.count,
  });

  final String networkType;
  final String addressType;
  final String address;
  final int? ttl;
  final int? count;

  bool get isMulticast {
    if (addressType != 'IP4') return false;
    final first = int.tryParse(address.split('.').first);
    return first != null && first >= 224 && first <= 239;
  }

  @override
  String toString() =>
      '$networkType $addressType $address${ttl != null ? '/$ttl' : ''}${count != null ? '/$count' : ''}';
}

class SdpRtpMap {
  const SdpRtpMap({
    required this.payloadType,
    required this.encodingName,
    required this.clockRate,
    this.encodingParameters,
  });

  final int payloadType;
  final String encodingName;
  final int clockRate;
  final String? encodingParameters;

  bool get isH264 => encodingName.toUpperCase() == 'H264';
}

class SdpFmtp {
  const SdpFmtp({
    required this.payloadType,
    required this.parameters,
    required this.raw,
  });

  final int payloadType;
  final Map<String, String> parameters;
  final String raw;

  /// Packetization mode from `packetization-mode=1`, defaulting to 0? The
  /// RFC 6184 default is 0 when absent; FFmpeg normally sets 1.
  int get packetizationMode =>
      int.tryParse(parameters['packetization-mode'] ?? '') ?? 0;
}

class SdpSourceFilter {
  const SdpSourceFilter({
    required this.mode,
    required this.networkType,
    required this.addressType,
    required this.destinationAddress,
    required this.sourceAddress,
  });

  final String mode;
  final String networkType;
  final String addressType;
  final String destinationAddress;
  final String sourceAddress;
}

class SdpRtcp {
  const SdpRtcp({
    required this.port,
    this.connection,
  });

  final int port;
  final SdpConnection? connection;
}

class SdpMedia {
  SdpMedia({
    required this.type,
    required this.port,
    required this.protocol,
    required this.formats,
    this.title,
    this.connection,
    this.sourceFilter,
    this.rtcp,
    this.rtpMaps = const [],
    this.fmtps = const [],
    this.attributes = const {},
    this.bandwidth,
    this.framerate,
  });

  final String type;
  final int port;
  final String protocol;
  final List<String> formats;
  final String? title;
  final SdpConnection? connection;
  final SdpSourceFilter? sourceFilter;
  final SdpRtcp? rtcp;
  final List<SdpRtpMap> rtpMaps;
  final List<SdpFmtp> fmtps;
  final Map<String, String> attributes;
  final int? bandwidth;
  final String? framerate;

  bool get isVideo => type == 'video';
  bool get isRtpAvp => protocol.toUpperCase().startsWith('RTP/');
  bool get isH264 => rtpMaps.any((m) => m.isH264);
  bool get isSingleLegVideoRtp => isVideo && isRtpAvp;
}

class SdpDescription {
  SdpDescription({
    required this.version,
    required this.origin,
    required this.sessionName,
    this.connection,
    this.sourceFilter,
    this.rtcp,
    this.bandwidth,
    this.framerate,
    required this.media,
    this.attributes = const {},
  });

  final String version;
  final String origin;
  final String sessionName;
  final SdpConnection? connection;
  final SdpSourceFilter? sourceFilter;
  final SdpRtcp? rtcp;
  final int? bandwidth;
  final String? framerate;
  final List<SdpMedia> media;
  final Map<String, String> attributes;

  /// Effective connection for media (media-level overrides session-level).
  SdpConnection? connectionFor(SdpMedia m) => m.connection ?? connection;

  SdpSourceFilter? sourceFilterFor(SdpMedia m) => m.sourceFilter ?? sourceFilter;

  static SdpDescription parse(String sdp) {
    final sessionLines = <String>[];
    final mediaLines = <List<String>>[];
    List<String>? current;

    for (final raw in sdp.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.length < 2 || line[1] != '=') {
        throw SdpFormatException('Invalid SDP line: "$line"');
      }
      if (line.startsWith('m=')) {
        current = <String>[];
        mediaLines.add(current);
      }
      if (current != null) {
        current.add(line);
      } else {
        sessionLines.add(line);
      }
    }

    String? version;
    String? origin;
    String? sessionName;
    SdpConnection? sessionConnection;
    SdpSourceFilter? sessionSourceFilter;
    SdpRtcp? sessionRtcp;
    final sessionAttributes = <String, String>{};
    int? sessionBandwidth;
    String? sessionFramerate;

    for (final line in sessionLines) {
      final key = line[0];
      final value = line.substring(2);
      switch (key) {
        case 'v':
          version = value.trim();
          break;
        case 'o':
          origin = value.trim();
          break;
        case 's':
          sessionName = value;
          break;
        case 'c':
          sessionConnection = _parseConnection(value);
          break;
        case 'b':
          final b = _parseBandwidth(value);
          if (b != null) sessionBandwidth = b;
          break;
        case 't':
          break;
        case 'a':
          _applyAttribute(
            value,
            attributes: sessionAttributes,
            onSourceFilter: (f) => sessionSourceFilter = f,
            onRtcp: (r) => sessionRtcp = r,
            onFramerate: (f) => sessionFramerate = f,
          );
          break;
        default:
          break;
      }
    }

    if (version == null || origin == null || sessionName == null) {
      throw SdpFormatException('SDP missing required v=, o= or s= line');
    }
    if (version.trim() != '0') {
      throw SdpFormatException('Unsupported SDP version: $version');
    }

    final media = <SdpMedia>[];
    for (final lines in mediaLines) {
      media.add(_parseMedia(
        lines,
        sessionAttributes: sessionAttributes,
        sessionBandwidth: sessionBandwidth,
        sessionFramerate: sessionFramerate,
      ));
    }
    if (media.isEmpty) {
      throw SdpFormatException('SDP contains no media sections');
    }

    return SdpDescription(
      version: version.trim(),
      origin: origin,
      sessionName: sessionName,
      connection: sessionConnection,
      sourceFilter: sessionSourceFilter,
      rtcp: sessionRtcp,
      bandwidth: sessionBandwidth,
      framerate: sessionFramerate,
      media: media,
      attributes: sessionAttributes,
    );
  }

  /// Parses an SDP intended as an IS-05 receiver transport file. Only a single
  /// H.264 video RTP media leg is accepted; anything else is rejected clearly.
  static SdpDescription parseSingleH264Video(String sdp) {
    final parsed = parse(sdp);
    if (parsed.media.length != 1) {
      throw SdpFormatException(
        'Exactly one media section is supported (found ${parsed.media.length})',
      );
    }
    final m = parsed.media.single;
    if (!m.isVideo) {
      throw SdpFormatException('Only video media is supported (found ${m.type})');
    }
    if (!m.isRtpAvp) {
      throw SdpFormatException('Only RTP/AVP media is supported (found ${m.protocol})');
    }
    if (m.rtpMaps.isEmpty) {
      throw SdpFormatException('SDP media has no rtpmap');
    }
    if (!m.isH264) {
      throw SdpFormatException('Only H264 video is supported');
    }
    final h264 = m.rtpMaps.firstWhere((r) => r.isH264);
    if (h264.clockRate != 90000) {
      throw SdpFormatException('H264 clock rate must be 90000');
    }
    final conn = parsed.connectionFor(m);
    if (conn == null) {
      throw SdpFormatException('SDP has no connection (c=) line');
    }
    if (conn.addressType != 'IP4') {
      throw SdpFormatException('Only IPv4 SDP is supported');
    }
    return parsed;
  }

  static SdpMedia _parseMedia(
    List<String> lines, {
    required Map<String, String> sessionAttributes,
    int? sessionBandwidth,
    String? sessionFramerate,
  }) {
    final mLine = lines.first;
    final fields = mLine.substring(2).trim().split(RegExp(r'\s+'));
    if (fields.length < 3) {
      throw SdpFormatException('Malformed m= line: "$mLine"');
    }
    final portField = fields[1].split('/').first;
    final port = int.tryParse(portField);
    if (port == null || port < 0 || port > 65535) {
      throw SdpFormatException('Invalid media port in m= line');
    }
    final media = SdpMedia(
      type: fields[0].toLowerCase(),
      port: port,
      protocol: fields[2],
      formats: fields.sublist(3),
      attributes: Map<String, String>.from(sessionAttributes),
      bandwidth: sessionBandwidth,
      framerate: sessionFramerate,
    );
    final rtpMaps = <SdpRtpMap>[];
    final fmtps = <SdpFmtp>[];
    String? title;
    SdpConnection? connection;
    SdpSourceFilter? sourceFilter;
    SdpRtcp? rtcp;
    int? bandwidth = media.bandwidth;
    String? framerate = media.framerate;
    final attributes = <String, String>{...media.attributes};

    for (final line in lines.skip(1)) {
      final key = line[0];
      final value = line.substring(2);
      switch (key) {
        case 'i':
          title = value;
          break;
        case 'c':
          connection = _parseConnection(value);
          break;
        case 'b':
          final b = _parseBandwidth(value);
          if (b != null) bandwidth = b;
          break;
        case 'a':
          _applyAttribute(
            value,
            attributes: attributes,
            onSourceFilter: (f) => sourceFilter = f,
            onRtcp: (r) => rtcp = r,
            onFramerate: (f) => framerate = f,
            onRtpMap: (r) => rtpMaps.add(r),
            onFmtp: (f) => fmtps.add(f),
          );
          break;
        default:
          break;
      }
    }

    return SdpMedia(
      type: media.type,
      port: port,
      protocol: media.protocol,
      formats: media.formats,
      title: title,
      connection: connection,
      sourceFilter: sourceFilter,
      rtcp: rtcp,
      rtpMaps: rtpMaps,
      fmtps: fmtps,
      attributes: attributes,
      bandwidth: bandwidth,
      framerate: framerate,
    );
  }

  static void _applyAttribute(
    String value, {
    required Map<String, String> attributes,
    void Function(SdpSourceFilter)? onSourceFilter,
    void Function(SdpRtcp)? onRtcp,
    void Function(String)? onFramerate,
    void Function(SdpRtpMap)? onRtpMap,
    void Function(SdpFmtp)? onFmtp,
  }) {
    final colon = value.indexOf(':');
    final name = colon < 0 ? value : value.substring(0, colon);
    final rest = colon < 0 ? '' : value.substring(colon + 1);
    switch (name) {
      case 'rtpmap':
        final parsed = _parseRtpMap(rest);
        if (parsed != null) onRtpMap?.call(parsed);
        break;
      case 'fmtp':
        final parsed = _parseFmtp(rest);
        if (parsed != null) onFmtp?.call(parsed);
        break;
      case 'source-filter':
        final parsed = _parseSourceFilter(rest);
        if (parsed != null) onSourceFilter?.call(parsed);
        break;
      case 'rtcp':
        final parsed = _parseRtcp(rest);
        if (parsed != null) onRtcp?.call(parsed);
        break;
      case 'framerate':
        onFramerate?.call(rest.trim());
        attributes[name] = rest.trim();
        break;
      default:
        attributes[name] = rest;
        break;
    }
  }

  static SdpConnection _parseConnection(String value) {
    // c=IN IP4 239.100.0.1/1
    final fields = value.trim().split(RegExp(r'\s+'));
    if (fields.length < 3) {
      throw SdpFormatException('Malformed c= line: "$value"');
    }
    final addressParts = fields[2].split('/');
    final address = addressParts[0];
    final ttl = addressParts.length > 1 ? int.tryParse(addressParts[1]) : null;
    final count = addressParts.length > 2 ? int.tryParse(addressParts[2]) : null;
    if (fields[1] == 'IP4') {
      final parts = address.split('.');
      if (parts.length != 4) {
        throw SdpFormatException('Malformed IPv4 address in c= line: "$value"');
      }
      for (final p in parts) {
        final n = int.tryParse(p);
        if (n == null || n < 0 || n > 255) {
          throw SdpFormatException('Malformed IPv4 address in c= line: "$value"');
        }
      }
    }
    return SdpConnection(
      networkType: fields[0],
      addressType: fields[1],
      address: address,
      ttl: ttl,
      count: count,
    );
  }

  static int? _parseBandwidth(String value) {
    // b=AS:1000 (kbps) or b=TIAS:...
    final match = RegExp(r'^([A-Za-z-]+):(\d+)$').firstMatch(value.trim());
    if (match == null) return null;
    final n = int.tryParse(match.group(2)!);
    if (n == null) return null;
    if (match.group(1)!.toUpperCase() == 'AS') return n * 1000;
    return n;
  }

  static SdpRtpMap? _parseRtpMap(String value) {
    // 96 H264/90000 or 96 H264/90000/1
    final match = RegExp(r'^(\d+)\s+([^/\s]+)/(\d+)(?:/(\S+))?$')
        .firstMatch(value.trim());
    if (match == null) return null;
    final payloadType = int.tryParse(match.group(1)!);
    final clockRate = int.tryParse(match.group(3)!);
    if (payloadType == null || clockRate == null) return null;
    return SdpRtpMap(
      payloadType: payloadType,
      encodingName: match.group(2)!,
      clockRate: clockRate,
      encodingParameters: match.group(4),
    );
  }

  static SdpFmtp? _parseFmtp(String value) {
    // 96 packetization-mode=1;profile-level-id=...
    final match = RegExp(r'^(\d+)\s+(.*)$').firstMatch(value.trim());
    if (match == null) return null;
    final payloadType = int.tryParse(match.group(1)!);
    if (payloadType == null) return null;
    final raw = match.group(2)!.trim();
    final params = <String, String>{};
    for (final part in raw.split(';')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      final eq = trimmed.indexOf('=');
      if (eq < 0) {
        params[trimmed] = '';
      } else {
        params[trimmed.substring(0, eq).trim()] =
            trimmed.substring(eq + 1).trim();
      }
    }
    return SdpFmtp(payloadType: payloadType, parameters: params, raw: raw);
  }

  static SdpSourceFilter? _parseSourceFilter(String value) {
    // incl IN IP4 239.100.0.1 10.0.0.1
    final fields = value.trim().split(RegExp(r'\s+'));
    if (fields.length < 5) return null;
    return SdpSourceFilter(
      mode: fields[0],
      networkType: fields[1],
      addressType: fields[2],
      destinationAddress: fields[3],
      sourceAddress: fields[4],
    );
  }

  static SdpRtcp? _parseRtcp(String value) {
    // 5005 IN IP4 239.100.0.1
    final fields = value.trim().split(RegExp(r'\s+'));
    if (fields.isEmpty) return null;
    final port = int.tryParse(fields[0]);
    if (port == null) return null;
    SdpConnection? conn;
    if (fields.length >= 4) {
      try {
        conn = _parseConnection(fields.sublist(1).join(' '));
      } on SdpFormatException {
        conn = null;
      }
    }
    return SdpRtcp(port: port, connection: conn);
  }
}
