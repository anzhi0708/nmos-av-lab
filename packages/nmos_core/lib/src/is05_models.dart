/// AMWA NMOS IS-05 v1.1 connection management data models and validators.
library;

import 'tai.dart';

class NmosApiException implements Exception {
  NmosApiException(this.statusCode, this.message, {this.debug});

  final int statusCode;
  final String message;
  final String? debug;

  Map<String, dynamic> toJson() => {
        'code': statusCode,
        'error': message,
        'debug': debug,
      };

  @override
  String toString() => 'NmosApiException($statusCode, $message)';
}

bool isIPv4(String value) {
  final parts = value.split('.');
  if (parts.length != 4) return false;
  for (final p in parts) {
    if (p.isEmpty || p.length > 3) return false;
    if (!RegExp(r'^[0-9]+$').hasMatch(p)) return false;
    if (p.length > 1 && p.startsWith('0')) return false;
    final n = int.tryParse(p);
    if (n == null || n < 0 || n > 255) return false;
  }
  return true;
}

bool isMulticastIPv4(String value) {
  if (!isIPv4(value)) return false;
  final first = int.parse(value.split('.').first);
  return first >= 224 && first <= 239;
}

bool isLoopbackIPv4(String value) =>
    isIPv4(value) && value.split('.').first == '127';

class Activation {
  const Activation({
    this.mode,
    this.requestedTime,
    this.activationTime,
  });

  factory Activation.fromJson(Map<String, dynamic> json) => Activation(
        mode: json['mode']?.toString(),
        requestedTime: json['requested_time']?.toString(),
        activationTime: json['activation_time']?.toString(),
      );

  static const Activation none = Activation();

  final String? mode;
  final String? requestedTime;
  final String? activationTime;

  bool get isImmediate => mode == 'activate_immediate';
  bool get hasScheduledMode =>
      mode == 'activate_scheduled_absolute' ||
      mode == 'activate_scheduled_relative';

  Activation respondWithTime(String stamp) => Activation(
        mode: mode,
        requestedTime: requestedTime,
        activationTime: stamp,
      );

  Map<String, dynamic> toJson() => {
        'mode': mode,
        'requested_time': requestedTime,
        'activation_time': activationTime,
      };

  /// Staged endpoint GET representation after an activation has completed.
  Map<String, dynamic> toStagedNoneJson() =>
      const Activation().toJson();

  /// Validates an incoming activation object from a PATCH.
  static Activation parseRequest(Object? raw) {
    if (raw == null) return Activation.none;
    if (raw is! Map) {
      throw NmosApiException(400, 'activation must be an object');
    }
    final allowed = {'mode', 'requested_time', 'activation_time'};
    for (final key in raw.keys) {
      if (!allowed.contains(key)) {
        throw NmosApiException(400, 'Unsupported activation field: $key');
      }
    }
    final mode = raw['mode'];
    if (mode == null) {
      return Activation.none;
    }
    if (mode is! String) {
      throw NmosApiException(400, 'activation.mode must be a string or null');
    }
    const validModes = {
      'activate_immediate',
      'activate_scheduled_absolute',
      'activate_scheduled_relative',
    };
    if (!validModes.contains(mode)) {
      throw NmosApiException(400, 'Invalid activation mode: $mode');
    }
    if (mode != 'activate_immediate') {
      throw NmosApiException(
        501,
        'Only immediate activation is implemented; $mode is not supported',
      );
    }
    final requested = raw['requested_time'];
    if (requested != null && requested is! String) {
      throw NmosApiException(400, 'activation.requested_time must be a string');
    }
    return Activation(mode: mode, requestedTime: null);
  }
}

class TransportFile {
  const TransportFile({this.data, this.type});

  factory TransportFile.fromJson(Object? raw) {
    if (raw == null) return const TransportFile();
    if (raw is! Map) {
      throw NmosApiException(400, 'transport_file must be an object');
    }
    final allowed = {'data', 'type'};
    for (final key in raw.keys) {
      if (!allowed.contains(key)) {
        throw NmosApiException(400, 'Unsupported transport_file field: $key');
      }
    }
    final data = raw['data'];
    final type = raw['type'];
    if (data != null && data is! String) {
      throw NmosApiException(400, 'transport_file.data must be a string or null');
    }
    if (type != null && type is! String) {
      throw NmosApiException(400, 'transport_file.type must be a string or null');
    }
    if ((data == null) != (type == null)) {
      throw NmosApiException(
        400,
        'transport_file.data and transport_file.type must both be strings or both null',
      );
    }
    if (type != null && type != 'application/sdp') {
      throw NmosApiException(
        400,
        'Only application/sdp or null transport_file is supported',
      );
    }
    return TransportFile(data: data, type: type);
  }

  final String? data;
  final String? type;

  bool get isEmpty => data == null || type == null;

  Map<String, dynamic> toJson() => {'data': data, 'type': type};
}

// ---------------------------------------------------------------------------
// Sender transport parameters
// ---------------------------------------------------------------------------

class SenderTransportParams {
  const SenderTransportParams({
    this.sourceIp = 'auto',
    this.destinationIp = 'auto',
    this.sourcePort = 'auto',
    this.destinationPort = 'auto',
    this.rtpEnabled = false,
  });

  final String sourceIp;
  final String destinationIp;
  final Object sourcePort; // int or 'auto'
  final Object destinationPort; // int or 'auto'
  final bool rtpEnabled;

  static const Set<String> supportedKeys = {
    'source_ip',
    'destination_ip',
    'source_port',
    'destination_port',
    'rtp_enabled',
  };

  SenderTransportParams copyWith({
    String? sourceIp,
    String? destinationIp,
    Object? sourcePort,
    Object? destinationPort,
    bool? rtpEnabled,
  }) =>
      SenderTransportParams(
        sourceIp: sourceIp ?? this.sourceIp,
        destinationIp: destinationIp ?? this.destinationIp,
        sourcePort: sourcePort ?? this.sourcePort,
        destinationPort: destinationPort ?? this.destinationPort,
        rtpEnabled: rtpEnabled ?? this.rtpEnabled,
      );

  Map<String, dynamic> toJson() => {
        'source_ip': sourceIp,
        'destination_ip': destinationIp,
        'source_port': sourcePort,
        'destination_port': destinationPort,
        'rtp_enabled': rtpEnabled,
      };

  /// Applies a partial JSON object on top of this parameter set.
  SenderTransportParams mergePatch(Map<String, dynamic> patch) {
    for (final key in patch.keys) {
      if (!supportedKeys.contains(key)) {
        throw NmosApiException(400, 'Unsupported transport parameter: $key');
      }
    }
    var result = this;
    if (patch.containsKey('source_ip')) {
      final v = patch['source_ip'];
      if (v is! String) {
        throw NmosApiException(400, 'source_ip must be a string');
      }
      result = result.copyWith(sourceIp: v);
    }
    if (patch.containsKey('destination_ip')) {
      final v = patch['destination_ip'];
      if (v is! String) {
        throw NmosApiException(400, 'destination_ip must be a string');
      }
      result = result.copyWith(destinationIp: v);
    }
    if (patch.containsKey('source_port')) {
      result = result.copyWith(sourcePort: _parsePort(v: patch['source_port'], name: 'source_port', allowZero: true));
    }
    if (patch.containsKey('destination_port')) {
      result = result.copyWith(
          destinationPort: _parsePort(v: patch['destination_port'], name: 'destination_port'));
    }
    if (patch.containsKey('rtp_enabled')) {
      final v = patch['rtp_enabled'];
      if (v is! bool) {
        throw NmosApiException(400, 'rtp_enabled must be boolean');
      }
      result = result.copyWith(rtpEnabled: v);
    }
    return result;
  }
}

class SenderStagedConfig {
  const SenderStagedConfig({
    this.receiverId,
    this.masterEnable = false,
    this.activation = Activation.none,
    required this.transportParams,
  });

  final String? receiverId;
  final bool masterEnable;
  final Activation activation;
  final List<SenderTransportParams> transportParams;

  SenderStagedConfig copyWith({
    Object? receiverId = _sentinel,
    bool? masterEnable,
    Activation? activation,
    List<SenderTransportParams>? transportParams,
  }) =>
      SenderStagedConfig(
        receiverId: identical(receiverId, _sentinel)
            ? this.receiverId
            : receiverId as String?,
        masterEnable: masterEnable ?? this.masterEnable,
        activation: activation ?? this.activation,
        transportParams: transportParams ?? this.transportParams,
      );

  Map<String, dynamic> toJson({bool includeActivationTime = true}) => {
        'receiver_id': receiverId,
        'master_enable': masterEnable,
        'activation': includeActivationTime
            ? activation.toJson()
            : const Activation().toJson(),
        'transport_params': transportParams.map((e) => e.toJson()).toList(),
      };

  Map<String, dynamic> toStagedGetJson() => {
        'receiver_id': receiverId,
        'master_enable': masterEnable,
        'activation': const Activation().toJson(),
        'transport_params': transportParams.map((e) => e.toJson()).toList(),
      };
}

class SenderActiveConfig {
  const SenderActiveConfig({
    this.receiverId,
    this.masterEnable = false,
    this.activation = Activation.none,
    required this.transportParams,
  });

  final String? receiverId;
  final bool masterEnable;
  final Activation activation;
  final List<SenderTransportParams> transportParams;

  bool get isSending {
    if (!masterEnable || transportParams.isEmpty) return false;
    return transportParams.first.rtpEnabled;
  }

  Map<String, dynamic> toJson() => {
        'receiver_id': receiverId,
        'master_enable': masterEnable,
        'activation': activation.toJson(),
        'transport_params': transportParams.map((e) => e.toJson()).toList(),
      };
}

// ---------------------------------------------------------------------------
// Receiver transport parameters
// ---------------------------------------------------------------------------

class ReceiverTransportParams {
  const ReceiverTransportParams({
    this.sourceIp,
    this.multicastIp,
    this.interfaceIp = 'auto',
    this.destinationPort = 'auto',
    this.rtpEnabled = false,
  });

  final String? sourceIp;
  final String? multicastIp;
  final String interfaceIp; // IPv4 or 'auto'
  final Object destinationPort; // int or 'auto'
  final bool rtpEnabled;

  static const Set<String> supportedKeys = {
    'source_ip',
    'multicast_ip',
    'interface_ip',
    'destination_port',
    'rtp_enabled',
  };

  ReceiverTransportParams copyWith({
    Object? sourceIp = _sentinel,
    Object? multicastIp = _sentinel,
    String? interfaceIp,
    Object? destinationPort,
    bool? rtpEnabled,
  }) =>
      ReceiverTransportParams(
        sourceIp: identical(sourceIp, _sentinel)
            ? this.sourceIp
            : sourceIp as String?,
        multicastIp: identical(multicastIp, _sentinel)
            ? this.multicastIp
            : multicastIp as String?,
        interfaceIp: interfaceIp ?? this.interfaceIp,
        destinationPort: destinationPort ?? this.destinationPort,
        rtpEnabled: rtpEnabled ?? this.rtpEnabled,
      );

  Map<String, dynamic> toJson() => {
        'source_ip': sourceIp,
        'multicast_ip': multicastIp,
        'interface_ip': interfaceIp,
        'destination_port': destinationPort,
        'rtp_enabled': rtpEnabled,
      };

  ReceiverTransportParams mergePatch(Map<String, dynamic> patch) {
    for (final key in patch.keys) {
      if (!supportedKeys.contains(key)) {
        throw NmosApiException(400, 'Unsupported transport parameter: $key');
      }
    }
    var result = this;
    if (patch.containsKey('source_ip')) {
      final v = patch['source_ip'];
      if (v != null && v is! String) {
        throw NmosApiException(400, 'source_ip must be a string or null');
      }
      result = result.copyWith(sourceIp: v as String?);
    }
    if (patch.containsKey('multicast_ip')) {
      final v = patch['multicast_ip'];
      if (v != null && v is! String) {
        throw NmosApiException(400, 'multicast_ip must be a string or null');
      }
      result = result.copyWith(multicastIp: v as String?);
    }
    if (patch.containsKey('interface_ip')) {
      final v = patch['interface_ip'];
      if (v is! String) {
        throw NmosApiException(400, 'interface_ip must be a string');
      }
      result = result.copyWith(interfaceIp: v);
    }
    if (patch.containsKey('destination_port')) {
      result = result.copyWith(
          destinationPort: _parsePort(
              v: patch['destination_port'], name: 'destination_port'));
    }
    if (patch.containsKey('rtp_enabled')) {
      final v = patch['rtp_enabled'];
      if (v is! bool) {
        throw NmosApiException(400, 'rtp_enabled must be boolean');
      }
      result = result.copyWith(rtpEnabled: v);
    }
    return result;
  }
}

class ReceiverStagedConfig {
  const ReceiverStagedConfig({
    this.senderId,
    this.masterEnable = false,
    this.activation = Activation.none,
    this.transportFile = const TransportFile(),
    required this.transportParams,
  });

  final String? senderId;
  final bool masterEnable;
  final Activation activation;
  final TransportFile transportFile;
  final List<ReceiverTransportParams> transportParams;

  ReceiverStagedConfig copyWith({
    Object? senderId = _sentinel,
    bool? masterEnable,
    Activation? activation,
    TransportFile? transportFile,
    List<ReceiverTransportParams>? transportParams,
  }) =>
      ReceiverStagedConfig(
        senderId: identical(senderId, _sentinel)
            ? this.senderId
            : senderId as String?,
        masterEnable: masterEnable ?? this.masterEnable,
        activation: activation ?? this.activation,
        transportFile: transportFile ?? this.transportFile,
        transportParams: transportParams ?? this.transportParams,
      );

  Map<String, dynamic> toJson() => {
        'sender_id': senderId,
        'master_enable': masterEnable,
        'activation': activation.toJson(),
        'transport_file': transportFile.toJson(),
        'transport_params': transportParams.map((e) => e.toJson()).toList(),
      };

  Map<String, dynamic> toStagedGetJson() => {
        'sender_id': senderId,
        'master_enable': masterEnable,
        'activation': const Activation().toJson(),
        'transport_file': transportFile.toJson(),
        'transport_params': transportParams.map((e) => e.toJson()).toList(),
      };
}

class ReceiverActiveConfig {
  const ReceiverActiveConfig({
    this.senderId,
    this.masterEnable = false,
    this.activation = Activation.none,
    this.transportFile = const TransportFile(),
    required this.transportParams,
  });

  final String? senderId;
  final bool masterEnable;
  final Activation activation;
  final TransportFile transportFile;
  final List<ReceiverTransportParams> transportParams;

  bool get isReceiving {
    if (!masterEnable || transportParams.isEmpty) return false;
    return transportParams.first.rtpEnabled;
  }

  Map<String, dynamic> toJson() => {
        'sender_id': senderId,
        'master_enable': masterEnable,
        'activation': activation.toJson(),
        'transport_file': transportFile.toJson(),
        'transport_params': transportParams.map((e) => e.toJson()).toList(),
      };
}

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

const Object _sentinel = Object();

Object _parsePort({required Object? v, required String name, bool allowZero = false}) {
  if (v == 'auto') return 'auto';
  if (v is int) {
    final min = allowZero ? 0 : 1;
    if (v < min || v > 65535) {
      throw NmosApiException(400, 'Invalid $name: $v');
    }
    return v;
  }
  throw NmosApiException(400, '$name must be an integer or "auto"');
}

List<Map<String, dynamic>> singleLegJson(Object? raw, String name) {
  if (raw is! List) {
    throw NmosApiException(400, '$name must be an array');
  }
  if (raw.length != 1) {
    throw NmosApiException(400, 'Exactly one RTP leg is supported in $name');
  }
  final leg = raw.first;
  if (leg is! Map) {
    throw NmosApiException(400, '$name[0] must be an object');
  }
  return [leg.cast<String, dynamic>()];
}

/// Resolves "auto" source/destination port to concrete integer.
int resolvePort(Object value, int fallback) =>
    value is int ? value : fallback;

/// Returns ISO timestamp formatted activation time for immediate activations.
String activationTimestamp() => Tai.now();

/// Validates that a sender can actually be started with the given parameters.
void validateSenderActive(SenderActiveConfig active, String transportUrn) {
  final leg = active.transportParams.first;
  if (leg.sourceIp != 'auto' && !isIPv4(leg.sourceIp)) {
    throw NmosApiException(400, 'Invalid source_ip: ${leg.sourceIp}');
  }
  if (leg.destinationIp != 'auto' && !isIPv4(leg.destinationIp)) {
    throw NmosApiException(400, 'Invalid destination_ip: ${leg.destinationIp}');
  }
  if (leg.sourcePort != 'auto' && leg.sourcePort is! int) {
    throw NmosApiException(400, 'Invalid source_port');
  }
  if (leg.destinationPort != 'auto' && leg.destinationPort is! int) {
    throw NmosApiException(400, 'Invalid destination_port');
  }
  if (transportUrn.endsWith('.mcast') &&
      leg.destinationIp != 'auto' &&
      !isMulticastIPv4(leg.destinationIp)) {
    throw NmosApiException(
      400,
      'destination_ip must be multicast for an mcast sender',
    );
  }
  if (active.receiverId != null && active.receiverId!.length != 36) {
    throw NmosApiException(400, 'Invalid receiver_id');
  }
}

/// Validates receiver parameters before activation, applying the narrow Riedel
/// unicast compatibility workaround when [unicastCompat] is enabled.
ReceiverTransportParams validateReceiverParams({
  required ReceiverTransportParams params,
  required List<String> allowedInterfaceIps,
  required String localInterfaceIp,
  required bool unicastCompat,
  required void Function(String message) log,
}) {
  var p = params;
  if (p.interfaceIp != 'auto' && !allowedInterfaceIps.contains(p.interfaceIp)) {
    throw NmosApiException(
      400,
      'interface_ip must be auto or one of: ${allowedInterfaceIps.join(', ')}',
    );
  }
  // Compatibility: some controllers put the receiver's own unicast address
  // into multicast_ip. Only accept this receiver's own address, and only when
  // the compatibility mode is explicitly enabled.
  if (unicastCompat && p.multicastIp == localInterfaceIp && isIPv4(p.multicastIp!)) {
    log('Riedel unicast compat: multicast_ip=${p.multicastIp} (local address) normalized to null');
    p = p.copyWith(multicastIp: null);
  }
  if (p.sourceIp != null && !isIPv4(p.sourceIp!)) {
    throw NmosApiException(400, 'source_ip must be a valid IPv4 address or null');
  }
  if (p.multicastIp != null) {
    if (!isIPv4(p.multicastIp!)) {
      throw NmosApiException(400, 'multicast_ip must be a valid IPv4 address or null');
    }
    if (!isMulticastIPv4(p.multicastIp!)) {
      throw NmosApiException(400, 'multicast_ip must be a multicast address');
    }
  }
  if (p.destinationPort != 'auto' && p.destinationPort is! int) {
    throw NmosApiException(400, 'Invalid destination_port');
  }
  return p;
}
