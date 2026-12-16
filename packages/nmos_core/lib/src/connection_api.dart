/// AMWA NMOS IS-05 v1.1 Sender/Receiver Connection API state and validation.
///
/// Staged configuration, active configuration and actual playback state are
/// deliberately kept separate. This class only manages staged/active; media
/// playback state lives in the media engine.
library;

import 'dart:async';
import 'dart:convert';

import 'is05_models.dart';
import 'nmos_node.dart';
import 'resource_models.dart';
import 'sdp.dart';

typedef SenderActivationHandler = Future<void> Function(
  String senderId,
  SenderActiveConfig config,
);
typedef ReceiverActivationHandler = Future<void> Function(
  String receiverId,
  ReceiverActiveConfig config,
);
typedef TransportFileProvider = String? Function(String senderId);

class SenderConnection {
  SenderConnection({
    required this.id,
    required this.transportUrn,
    required this.staged,
    required this.active,
    required this.onActivate,
    this.defaultDestinationIp = '239.100.0.1',
    this.defaultSourcePort = 16004,
    this.defaultDestinationPort = 5004,
    this.transportFileProvider,
    Set<String>? allowedSourceIps,
  }) : allowedSourceIps = allowedSourceIps ?? <String>{};

  final String id;
  final String transportUrn;
  SenderStagedConfig staged;
  SenderActiveConfig active;

  // A dead encoder may be observed before the NIC loss. A subsequent
  // explicit activation (including stop) always supersedes this intent.
  SenderActiveConfig? interrupted;
  final SenderActivationHandler onActivate;
  final String defaultDestinationIp;
  final int defaultSourcePort;
  final int defaultDestinationPort;
  final TransportFileProvider? transportFileProvider;
  Set<String> allowedSourceIps;
  String? lastError;

  bool get isMulticast => transportUrn.endsWith('.mcast');
}

class ReceiverConnection {
  ReceiverConnection({
    required this.id,
    required this.staged,
    required this.active,
    required this.onActivate,
    required this.localInterfaceIp,
    required this.defaultDestinationPort,
    this.unicastCompat = true,
  }) : allowedInterfaceIps = {localInterfaceIp};

  final String id;
  ReceiverStagedConfig staged;
  ReceiverActiveConfig active;
  final ReceiverActivationHandler onActivate;
  String localInterfaceIp;
  final int defaultDestinationPort;
  bool unicastCompat;
  Set<String> allowedInterfaceIps;
  final List<String> recentLogs = [];
  String? lastError;

  void log(String message) {
    recentLogs.add(message);
    if (recentLogs.length > 50) recentLogs.removeAt(0);
  }
}

class BulkResult {
  BulkResult(this.id, this.code, {this.error, this.debug});

  final String id;
  final int code;
  final String? error;
  final String? debug;

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        if (code >= 300) 'error': error ?? 'Error',
        if (code >= 300) 'debug': debug,
      };
}

/// Parses the receiver staged patch and returns the candidate config, without
/// mutating current state.
class Is05Server {
  Is05Server({
    required this.nodeState,
    required this.nodeId,
    required this.onResourceUpdated,
    this.log,
  });

  final NmosNodeState nodeState;
  final String Function() nodeId;
  final Future<void> Function(NmosResource resource) onResourceUpdated;
  final void Function(String message)? log;

  final Map<String, SenderConnection> senders = {};
  final Map<String, ReceiverConnection> receivers = {};

  void _log(String message) => log?.call(message);

  void addSender(SenderConnection connection) {
    senders[connection.id] = connection;
  }

  void addReceiver(ReceiverConnection connection) {
    receivers[connection.id] = connection;
  }

  void removeSender(String id) {
    senders.remove(id);
  }

  void removeReceiver(String id) {
    receivers.remove(id);
  }

  void updateLocalInterfaceIp(String ip, Iterable<String> allowedSenderIps) {
    for (final rx in receivers.values) {
      rx.localInterfaceIp = ip;
      rx.allowedInterfaceIps = {ip};
    }
    for (final tx in senders.values) {
      tx.allowedSourceIps = allowedSenderIps.toSet();
    }
  }

  /// Rebind local addresses only. Never commit unrelated staged edits as a
  /// side effect of DHCP. The caller republishes the complete resource set.
  Future<void> rebindMedia(String ip) async {
    updateLocalInterfaceIp(ip, [ip]);
    for (final tx in senders.values.toList()) {
      final previous = tx.interrupted ?? tx.active;
      tx.interrupted = null;
      tx.staged = tx.staged.copyWith(transportParams: [
        for (final leg in tx.staged.transportParams)
          leg.sourceIp == 'auto' ? leg : leg.copyWith(sourceIp: ip),
      ]);
      SenderActiveConfig moved(bool enabled) => SenderActiveConfig(
        receiverId: previous.receiverId,
        masterEnable: enabled,
        activation: previous.activation,
        transportParams: [
          for (final leg in previous.transportParams) leg.copyWith(sourceIp: ip),
        ],
      );
      tx.active = moved(previous.masterEnable);
      if (!previous.isSending) continue;
      try {
        await tx.onActivate(tx.id, tx.active);
        nodeState.updateSenderSubscription(tx.id,
            receiverId: tx.active.receiverId, active: true);
        tx.lastError = null;
      } on Object catch (e) {
        tx.active = moved(false);
        tx.lastError = '$e';
        nodeState.updateSenderSubscription(tx.id, active: false);
        _log('Sender ${tx.id} restart failed on $ip: $e');
      }
    }
    for (final rx in receivers.values.toList()) {
      final previous = rx.active;
      rx.staged = rx.staged.copyWith(transportParams: [
        for (final leg in rx.staged.transportParams)
          leg.interfaceIp == 'auto' ? leg : leg.copyWith(interfaceIp: ip),
      ]);
      ReceiverActiveConfig moved(bool enabled) => ReceiverActiveConfig(
        senderId: previous.senderId,
        masterEnable: enabled,
        activation: previous.activation,
        transportFile: previous.transportFile,
        transportParams: [
          for (final leg in previous.transportParams) leg.copyWith(interfaceIp: ip),
        ],
      );
      rx.active = moved(previous.masterEnable);
      if (!previous.isReceiving) continue;
      try {
        await rx.onActivate(rx.id, rx.active);
        rx.lastError = null;
      } on Object catch (e) {
        rx.active = moved(false);
        rx.lastError = '$e';
        nodeState.updateReceiverSubscription(rx.id, active: false);
        _log('Receiver ${rx.id} restart failed on $ip: $e');
      }
    }
  }

  // -------------------------------------------------------------------------
  // Constraints / transporttype
  // -------------------------------------------------------------------------

  List<Map<String, dynamic>> senderConstraints(SenderConnection tx) {
    final sourceIps = <String>['auto', ...tx.allowedSourceIps];
    return [
      {
        'source_ip': {'enum': sourceIps},
        'destination_ip': <String, dynamic>{},
        'source_port': {'minimum': 0, 'maximum': 65535},
        'destination_port': {'minimum': 1, 'maximum': 65535},
        'rtp_enabled': <String, dynamic>{},
      }
    ];
  }

  List<Map<String, dynamic>> receiverConstraints(ReceiverConnection rx) {
    return [
      {
        'source_ip': <String, dynamic>{},
        'multicast_ip': <String, dynamic>{},
        'interface_ip': {
          'enum': ['auto', ...rx.allowedInterfaceIps],
        },
        'destination_port': {'minimum': 1, 'maximum': 65535},
        'rtp_enabled': <String, dynamic>{},
      }
    ];
  }

  String transportType() => transportRtp;

  String? senderTransportFile(String senderId) {
    final tx = senders[senderId];
    if (tx == null) return null;
    if (!tx.active.isSending) return null;
    final data = tx.transportFileProvider?.call(senderId);
    if (data == null || data.isEmpty) return null;
    return data;
  }

  // -------------------------------------------------------------------------
  // Sender
  // -------------------------------------------------------------------------

  Future<Map<String, dynamic>> patchSenderStaged(
    String senderId,
    Object? body, {
    bool recordActivationTime = true,
  }) async {
    final tx = senders[senderId];
    if (tx == null) {
      throw NmosApiException(404, 'Unknown Sender');
    }
    if (body is! Map) {
      throw NmosApiException(400, 'PATCH body must be a JSON object');
    }
    final patch = body.cast<String, dynamic>();
    const allowed = {
      'receiver_id',
      'master_enable',
      'activation',
      'transport_params',
    };
    for (final key in patch.keys) {
      if (!allowed.contains(key)) {
        throw NmosApiException(400, 'Unsupported PATCH field: $key');
      }
    }

    final activation = Activation.parseRequest(patch['activation']);
    if (!patch.containsKey('activation') || patch.containsKey('activation') && activation.mode == null) {
      // mode null means stage only.
    }

    var candidate = tx.staged.copyWith(activation: Activation.none);

    if (patch.containsKey('receiver_id')) {
      final value = patch['receiver_id'];
      if (value != null && (value is! String || !isNmosUuid(value))) {
        throw NmosApiException(400, 'receiver_id must be a valid UUID or null');
      }
      candidate = candidate.copyWith(receiverId: value as String?);
    }
    if (patch.containsKey('master_enable')) {
      final value = patch['master_enable'];
      if (value is! bool) {
        throw NmosApiException(400, 'master_enable must be boolean');
      }
      candidate = candidate.copyWith(masterEnable: value);
    }
    if (patch.containsKey('transport_params')) {
      final leg = singleLegJson(patch['transport_params'], 'transport_params').first;
      final merged = candidate.transportParams.first.mergePatch(leg);
      candidate = candidate.copyWith(transportParams: [merged]);
    }

    final candidateLeg = candidate.transportParams.first;
    _validateSenderStagedParams(tx, candidateLeg, senderId);

    if (activation.mode == null) {
      tx.staged = candidate.copyWith(activation: Activation.none);
      return tx.staged.toStagedGetJson();
    }

    // Immediate activation.
    final stamp = activationTimestamp();
    final resolvedLeg = _resolveSenderParams(tx, candidateLeg);
    final active = SenderActiveConfig(
      receiverId: candidate.receiverId,
      masterEnable: candidate.masterEnable,
      activation: Activation(
        mode: activation.mode,
        requestedTime: null,
        activationTime: stamp,
      ),
      transportParams: [resolvedLeg],
    );

    final enabled = active.isSending;
    if (enabled) {
      _checkSenderChannelConflict(tx, active);
    }
    try {
      await tx.onActivate(senderId, active);
    } on NmosApiException catch (e) {
      tx.lastError = e.message;
      _log('Sender $senderId activation rejected: ${e.message}');
      rethrow;
    } catch (e) {
      tx.lastError = '$e';
      _log('Sender $senderId activation failed: $e');
      throw NmosApiException(500, 'Sender activation failed: $e');
    }

    tx.interrupted = null;
    tx.active = active;
    final stagedAfter = candidate.copyWith(activation: Activation.none);
    tx.staged = stagedAfter;
    tx.lastError = null;

    final sender = nodeState.updateSenderSubscription(
      senderId,
      receiverId: active.receiverId,
      active: enabled,
    );
    if (sender != null) {
      await onResourceUpdated(sender);
    }
    _log('ACTIVATE sender=${nodeState.senders[senderId]?.label ?? senderId} '
        'enabled=$enabled params=${jsonEncode(resolvedLeg.toJson())}');

    final response = stagedAfter.copyWith(
      activation: Activation(
        mode: activation.mode,
        requestedTime: null,
        activationTime: recordActivationTime ? stamp : null,
      ),
    );
    return response.toJson();
  }

  void _validateSenderStagedParams(
    SenderConnection tx,
    SenderTransportParams p,
    String selfId,
  ) {
    if (p.sourceIp != 'auto' && !isIPv4(p.sourceIp)) {
      throw NmosApiException(400, 'Invalid source_ip: ${p.sourceIp}');
    }
    if (p.sourceIp != 'auto' &&
        tx.allowedSourceIps.isNotEmpty &&
        !tx.allowedSourceIps.contains(p.sourceIp)) {
      throw NmosApiException(
        400,
        'source_ip ${p.sourceIp} is not available on this node',
      );
    }
    if (p.destinationIp != 'auto' && !isIPv4(p.destinationIp)) {
      throw NmosApiException(400, 'Invalid destination_ip: ${p.destinationIp}');
    }
    if (tx.isMulticast) {
      if (p.destinationIp != 'auto' && !isMulticastIPv4(p.destinationIp)) {
        throw NmosApiException(
          400,
          'destination_ip must be a multicast address for a multicast sender',
        );
      }
    } else {
      if (p.destinationIp != 'auto' &&
          (isMulticastIPv4(p.destinationIp) || !isIPv4(p.destinationIp))) {
        throw NmosApiException(
          400,
          'destination_ip must be a unicast address for a unicast sender',
        );
      }
    }
    if (p.sourcePort != 'auto' && p.sourcePort is! int) {
      throw NmosApiException(400, 'Invalid source_port');
    }
    if (p.destinationPort != 'auto' && p.destinationPort is! int) {
      throw NmosApiException(400, 'Invalid destination_port');
    }
  }

  SenderTransportParams _resolveSenderParams(
    SenderConnection tx,
    SenderTransportParams p,
  ) {
    final localIps = tx.allowedSourceIps;
    final sourceIp = p.sourceIp == 'auto'
        ? (localIps.isNotEmpty ? localIps.first : '127.0.0.1')
        : p.sourceIp;
    final destinationIp =
        p.destinationIp == 'auto' ? tx.defaultDestinationIp : p.destinationIp;
    if (tx.isMulticast && !isMulticastIPv4(destinationIp)) {
      throw NmosApiException(
        400,
        'destination_ip must be multicast for a multicast sender',
      );
    }
    final sourcePort = p.sourcePort is int ? p.sourcePort as int : tx.defaultSourcePort;
    final destinationPort = p.destinationPort is int
        ? p.destinationPort as int
        : tx.defaultDestinationPort;
    return SenderTransportParams(
      sourceIp: sourceIp,
      destinationIp: destinationIp,
      sourcePort: sourcePort,
      destinationPort: destinationPort,
      rtpEnabled: p.rtpEnabled,
    );
  }

  void _checkSenderChannelConflict(SenderConnection tx, SenderActiveConfig active) {
    final leg = active.transportParams.first;
    for (final other in senders.values) {
      if (other.id == tx.id) continue;
      if (!other.active.isSending) continue;
      final o = other.active.transportParams.first;
      if (o.destinationIp == leg.destinationIp &&
          o.destinationPort == leg.destinationPort) {
        throw NmosApiException(
          400,
          'Channel conflict: ${leg.destinationIp}:${leg.destinationPort} '
          'is already used by sender ${other.id}',
        );
      }
    }
  }

  // -------------------------------------------------------------------------
  // Receiver
  // -------------------------------------------------------------------------

  Future<Map<String, dynamic>> patchReceiverStaged(
    String receiverId,
    Object? body,
  ) async {
    final rx = receivers[receiverId];
    if (rx == null) {
      throw NmosApiException(404, 'Unknown Receiver');
    }
    if (body is! Map) {
      throw NmosApiException(400, 'PATCH body must be a JSON object');
    }
    final patch = body.cast<String, dynamic>();
    const allowed = {
      'sender_id',
      'master_enable',
      'activation',
      'transport_file',
      'transport_params',
    };
    for (final key in patch.keys) {
      if (!allowed.contains(key)) {
        throw NmosApiException(400, 'Unsupported PATCH field: $key');
      }
    }

    _log('PATCH receiver=${nodeState.receivers[receiverId]?.label ?? receiverId} '
        '${jsonEncode(patch)}');

    final activation = Activation.parseRequest(patch['activation']);
    var candidate = rx.staged.copyWith(activation: Activation.none);
    var params = candidate.transportParams.first;
    var transportFile = candidate.transportFile;

    if (patch.containsKey('sender_id')) {
      final value = patch['sender_id'];
      if (value != null && (value is! String || !isNmosUuid(value))) {
        throw NmosApiException(400, 'sender_id must be a valid UUID or null');
      }
      candidate = candidate.copyWith(senderId: value as String?);
    }
    if (patch.containsKey('master_enable')) {
      final value = patch['master_enable'];
      if (value is! bool) {
        throw NmosApiException(400, 'master_enable must be boolean');
      }
      candidate = candidate.copyWith(masterEnable: value);
    }

    if (patch.containsKey('transport_file')) {
      final tf = TransportFile.fromJson(patch['transport_file']);
      transportFile = tf;
      if (tf.data != null) {
        final SdpDescription sdp;
        try {
          sdp = SdpDescription.parseSingleH264Video(tf.data!);
        } on SdpFormatException catch (e) {
          throw NmosApiException(400, 'Invalid SDP transport_file: ${e.message}');
        }
        final media = sdp.media.single;
        final conn = sdp.connectionFor(media)!;
        final filter = sdp.sourceFilterFor(media);
        params = params.copyWith(
          multicastIp: conn.isMulticast ? conn.address : null,
          sourceIp: filter?.sourceAddress ?? params.sourceIp,
          destinationPort: media.port,
          rtpEnabled: true,
        );
        rx.log('Parsed SDP: c=${conn.address} port=${media.port} '
            'rtpmap=${media.rtpMaps.map((m) => '${m.payloadType}:${m.encodingName}/${m.clockRate}').join(',')}');
      }
    }

    if (patch.containsKey('transport_params')) {
      final leg = singleLegJson(patch['transport_params'], 'transport_params').first;
      params = params.mergePatch(leg);
    }

    // Validate parameters against constraints and unicast compatibility.
    try {
      params = validateReceiverParams(
        params: params,
        allowedInterfaceIps: [...rx.allowedInterfaceIps, 'auto'],
        localInterfaceIp: rx.localInterfaceIp,
        unicastCompat: rx.unicastCompat,
        log: (message) {
          rx.log(message);
          _log('Receiver $receiverId: $message');
        },
      );
    } on NmosApiException catch (e) {
      rx.log('PATCH rejected: ${e.message}');
      rx.lastError = e.message;
      rethrow;
    }

    candidate = candidate.copyWith(
      transportFile: transportFile,
      transportParams: [params],
    );

    // Explicit transport_params were applied after SDP parsing, so they win on
    // conflict, as required by IS-05.

    if (activation.mode == null) {
      rx.staged = candidate.copyWith(activation: Activation.none);
      rx.lastError = null;
      return rx.staged.toStagedGetJson();
    }

    // Immediate activation.
    final stamp = activationTimestamp();
    final resolvedParams = _resolveReceiverParams(rx, params, transportFile);
    final active = ReceiverActiveConfig(
      senderId: candidate.senderId,
      masterEnable: candidate.masterEnable,
      activation: Activation(
        mode: activation.mode,
        requestedTime: null,
        activationTime: stamp,
      ),
      transportFile: transportFile,
      transportParams: [resolvedParams],
    );
    final enabled = active.isReceiving;
    if (active.masterEnable && (transportFile.data == null || transportFile.data!.isEmpty)) {
      const message =
          'Cannot activate receiver: a valid H.264 RTP transport_file (SDP) is required';
      rx.log('ACTIVATION rejected: $message');
      rx.lastError = message;
      throw NmosApiException(400, message);
    }

    try {
      await rx.onActivate(receiverId, active);
    } on NmosApiException catch (e) {
      rx.log('ACTIVATION rejected: ${e.message}');
      rx.lastError = e.message;
      _log('Receiver $receiverId activation rejected: ${e.message}');
      rethrow;
    } catch (e) {
      rx.log('ACTIVATION failed: $e');
      rx.lastError = '$e';
      _log('Receiver $receiverId activation failed: $e');
      throw NmosApiException(500, 'Receiver activation failed: $e');
    }

    rx.active = active;
    final stagedAfter = candidate.copyWith(activation: Activation.none);
    rx.staged = stagedAfter;
    rx.lastError = null;

    final receiver = nodeState.updateReceiverSubscription(
      receiverId,
      senderId: active.senderId,
      active: enabled,
    );
    if (receiver != null) {
      await onResourceUpdated(receiver);
    }
    rx.log('${enabled ? 'CONNECT' : 'DISCONNECT'} sender=${active.senderId} '
        'params=${jsonEncode(resolvedParams.toJson())}');
    _log('${enabled ? 'CONNECT' : 'DISCONNECT'} receiver='
        '${nodeState.receivers[receiverId]?.label ?? receiverId} '
        'sender=${active.senderId} params=${jsonEncode(resolvedParams.toJson())}');

    final response = stagedAfter.copyWith(
      activation: Activation(
        mode: activation.mode,
        requestedTime: null,
        activationTime: stamp,
      ),
    );
    return response.toJson();
  }

  ReceiverTransportParams _resolveReceiverParams(
    ReceiverConnection rx,
    ReceiverTransportParams p,
    TransportFile file,
  ) {
    var params = p;
    if (params.interfaceIp == 'auto') {
      params = params.copyWith(interfaceIp: rx.localInterfaceIp);
    }
    if (params.destinationPort == 'auto') {
      var port = rx.defaultDestinationPort;
      if (file.data != null) {
        try {
          final sdp = SdpDescription.parseSingleH264Video(file.data!);
          port = sdp.media.single.port;
        } on SdpFormatException {
          // validated earlier
        }
      }
      params = params.copyWith(destinationPort: port);
    }
    // In multicast mode interface_ip should be concrete.
    if (params.interfaceIp == 'auto') {
      params = params.copyWith(interfaceIp: rx.localInterfaceIp);
    }
    return params;
  }

  // -------------------------------------------------------------------------
  // Bulk
  // -------------------------------------------------------------------------

  Future<List<BulkResult>> bulkSender(List<Map<String, dynamic>> items) async {
    final results = <BulkResult>[];
    for (final item in items) {
      final id = item['id'];
      final params = item['params'];
      if (id is! String || !isNmosUuid(id)) {
        throw NmosApiException(400, 'Invalid id in bulk request');
      }
      if (params is! Map) {
        throw NmosApiException(400, 'Bulk item params must be an object');
      }
      if (!senders.containsKey(id)) {
        results.add(BulkResult(id, 404, error: 'Unknown Sender', debug: null));
        continue;
      }
      try {
        await patchSenderStaged(id, params);
        results.add(BulkResult(id, 200));
      } on NmosApiException catch (e) {
        results.add(BulkResult(id, e.statusCode, error: e.message, debug: e.debug));
      }
    }
    return results;
  }

  Future<List<BulkResult>> bulkReceiver(List<Map<String, dynamic>> items) async {
    final results = <BulkResult>[];
    for (final item in items) {
      final id = item['id'];
      final params = item['params'];
      if (id is! String || !isValidUuid(id)) {
        throw NmosApiException(400, 'Invalid id in bulk request');
      }
      if (params is! Map) {
        throw NmosApiException(400, 'Bulk item params must be an object');
      }
      if (!receivers.containsKey(id)) {
        results.add(BulkResult(id, 404, error: 'Unknown Receiver', debug: null));
        continue;
      }
      try {
        await patchReceiverStaged(id, params);
        results.add(BulkResult(id, 200));
      } on NmosApiException catch (e) {
        results.add(BulkResult(id, e.statusCode, error: e.message, debug: e.debug));
      }
    }
    return results;
  }

  static bool isValidUuid(String value) => isNmosUuid(value);
}
