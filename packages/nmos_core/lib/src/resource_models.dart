/// AMWA NMOS IS-04 v1.3 strongly typed resource models.
///
/// The models follow the official IS-04 JSON schemas bundled under
/// `docs/schemas` and keep protocol logic independent of Flutter.
library;

const String kIs04Version = 'v1.3';
const String kIs05Version = 'v1.1';

const String formatVideo = 'urn:x-nmos:format:video';
const String transportRtp = 'urn:x-nmos:transport:rtp';
const String transportRtpMulticast = 'urn:x-nmos:transport:rtp.mcast';
const String transportRtpUnicast = 'urn:x-nmos:transport:rtp.ucast';
const String deviceTypeGeneric = 'urn:x-nmos:device:generic';
const String controlTypeSrCtrl = 'urn:x-nmos:control:sr-ctrl/v1.1';

final RegExp _uuidPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);
final RegExp _macPattern = RegExp(r'^([0-9a-f]{2}-){5}([0-9a-f]{2})$');
final RegExp _taiPattern = RegExp(r'^[0-9]+:[0-9]+$');

bool isNmosUuid(String? value) =>
    value != null && _uuidPattern.hasMatch(value);

bool isMacAddressLike(String value) => _macPattern.hasMatch(value);

bool isTaiTimestamp(String value) => _taiPattern.hasMatch(value);

/// Resource kinds understood by IS-04 Registration API (singular name).
enum NmosResourceType {
  node('node', 'nodes'),
  device('device', 'devices'),
  source('source', 'sources'),
  flow('flow', 'flows'),
  sender('sender', 'senders'),
  receiver('receiver', 'receivers');

  const NmosResourceType(this.singular, this.plural);

  final String singular;
  final String plural;

  static NmosResourceType? tryParse(String value) {
    final lower = value.toLowerCase();
    for (final t in values) {
      if (t.singular == lower || t.plural == lower) return t;
    }
    return null;
  }
}

Map<String, dynamic> _map(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return value.cast<String, dynamic>();
  return <String, dynamic>{};
}

List<Map<String, dynamic>> _listOfMaps(Object? value) {
  if (value is List) {
    return value.map((e) => _map(e)).toList(growable: false);
  }
  return const [];
}

List<String> _listOfStrings(Object? value) {
  if (value is List) {
    return value.map((e) => e.toString()).toList(growable: false);
  }
  return const [];
}

Map<String, List<String>> _tags(Object? value) {
  final raw = _map(value);
  final tags = <String, List<String>>{};
  raw.forEach((key, val) {
    tags[key] = _listOfStrings(val);
  });
  return tags;
}

int _asInt(Object? value, [int defaultValue = 0]) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? defaultValue;
  return defaultValue;
}

bool _asBool(Object? value, [bool defaultValue = false]) {
  if (value is bool) return value;
  return defaultValue;
}

/// Foundations shared by all IS-04 resources.
abstract class NmosResource {
  NmosResource({
    required this.id,
    required this.version,
    required this.label,
    required this.description,
    Map<String, List<String>> tags = const {},
  }) : tags = {
          for (final entry in tags.entries)
            entry.key: List<String>.unmodifiable(entry.value),
        };

  final String id;
  final String version;
  final String label;
  final String description;
  final Map<String, List<String>> tags;

  NmosResourceType get type;

  Map<String, dynamic> toJson();

  NmosResource copyWith({
    String? version,
    String? label,
    String? description,
    Map<String, List<String>>? tags,
  });

  Map<String, dynamic> baseJson() => {
        'id': id,
        'version': version,
        'label': label,
        'description': description,
        'tags': {
          for (final entry in tags.entries) entry.key: entry.value,
        },
      };
}

class GrainRate {
  const GrainRate({required this.numerator, this.denominator = 1});

  factory GrainRate.fromJson(Map<String, dynamic> json) => GrainRate(
        numerator: _asInt(json['numerator']),
        denominator: _asInt(json['denominator'], 1),
      );

  final int numerator;
  final int denominator;

  Map<String, dynamic> toJson() => {
        'numerator': numerator,
        'denominator': denominator,
      };
}

class NodeApiEndpoint {
  const NodeApiEndpoint({
    required this.host,
    required this.port,
    this.protocol = 'http',
    this.authorization = false,
  });

  factory NodeApiEndpoint.fromJson(Map<String, dynamic> json) =>
      NodeApiEndpoint(
        host: json['host']?.toString() ?? '',
        port: _asInt(json['port']),
        protocol: json['protocol']?.toString() ?? 'http',
        authorization: _asBool(json['authorization']),
      );

  final String host;
  final int port;
  final String protocol;
  final bool authorization;

  Map<String, dynamic> toJson() => {
        'host': host,
        'port': port,
        'protocol': protocol,
        'authorization': authorization,
      };
}

class NodeApi {
  const NodeApi({
    this.versions = const [kIs04Version],
    required this.endpoints,
  });

  factory NodeApi.fromJson(Map<String, dynamic> json) => NodeApi(
        versions: _listOfStrings(json['versions']).isEmpty
            ? const [kIs04Version]
            : _listOfStrings(json['versions']),
        endpoints: _listOfMaps(json['endpoints'])
            .map(NodeApiEndpoint.fromJson)
            .toList(growable: false),
      );

  final List<String> versions;
  final List<NodeApiEndpoint> endpoints;

  Map<String, dynamic> toJson() => {
        'versions': versions,
        'endpoints': endpoints.map((e) => e.toJson()).toList(),
      };
}

class NodeClock {
  const NodeClock({required this.name, this.refType = 'internal'});

  factory NodeClock.fromJson(Map<String, dynamic> json) => NodeClock(
        name: json['name']?.toString() ?? 'clk0',
        refType: json['ref_type']?.toString() ?? 'internal',
      );

  final String name;
  final String refType;

  Map<String, dynamic> toJson() => {'name': name, 'ref_type': refType};
}

class NodeInterface {
  const NodeInterface({
    required this.name,
    required this.chassisId,
    required this.portId,
  });

  factory NodeInterface.fromJson(Map<String, dynamic> json) => NodeInterface(
        name: json['name']?.toString() ?? '',
        chassisId: json['chassis_id']?.toString(),
        portId: json['port_id']?.toString() ?? '02-00-00-00-00-01',
      );

  final String name;
  final String? chassisId;
  final String portId;

  Map<String, dynamic> toJson() => {
        'name': name,
        'chassis_id': chassisId,
        'port_id': portId,
      };
}

class NmosNode extends NmosResource {
  NmosNode({
    required super.id,
    required super.version,
    required super.label,
    required super.description,
    super.tags,
    required this.href,
    this.hostname,
    this.caps = const {},
    required this.api,
    this.services = const [],
    this.clocks = const [NodeClock(name: 'clk0')],
    this.interfaces = const [],
  });

  factory NmosNode.fromJson(Map<String, dynamic> json) => NmosNode(
        id: json['id']?.toString() ?? '',
        version: json['version']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        tags: _tags(json['tags']),
        href: json['href']?.toString() ?? '',
        hostname: json['hostname']?.toString(),
        caps: _map(json['caps']),
        api: NodeApi.fromJson(_map(json['api'])),
        services: _listOfMaps(json['services']),
        clocks: _listOfMaps(json['clocks']).isEmpty
            ? const [NodeClock(name: 'clk0')]
            : _listOfMaps(json['clocks'])
                .map(NodeClock.fromJson)
                .toList(growable: false),
        interfaces: _listOfMaps(json['interfaces'])
            .map(NodeInterface.fromJson)
            .toList(growable: false),
      );

  final String href;
  final String? hostname;
  final Map<String, dynamic> caps;
  final NodeApi api;
  final List<Map<String, dynamic>> services;
  final List<NodeClock> clocks;
  final List<NodeInterface> interfaces;

  @override
  NmosResourceType get type => NmosResourceType.node;

  @override
  Map<String, dynamic> toJson() => {
        ...baseJson(),
        'href': href,
        if (hostname != null) 'hostname': hostname,
        'caps': caps,
        'api': api.toJson(),
        'services': services,
        'clocks': clocks.map((e) => e.toJson()).toList(),
        'interfaces': interfaces.map((e) => e.toJson()).toList(),
      };

  @override
  NmosNode copyWith({
    String? version,
    String? label,
    String? description,
    Map<String, List<String>>? tags,
    String? href,
    String? hostname,
    Map<String, dynamic>? caps,
    NodeApi? api,
    List<Map<String, dynamic>>? services,
    List<NodeClock>? clocks,
    List<NodeInterface>? interfaces,
  }) =>
      NmosNode(
        id: id,
        version: version ?? this.version,
        label: label ?? this.label,
        description: description ?? this.description,
        tags: tags ?? this.tags,
        href: href ?? this.href,
        hostname: hostname ?? this.hostname,
        caps: caps ?? this.caps,
        api: api ?? this.api,
        services: services ?? this.services,
        clocks: clocks ?? this.clocks,
        interfaces: interfaces ?? this.interfaces,
      );
}

class DeviceControl {
  const DeviceControl({
    required this.href,
    required this.type,
    this.authorization = false,
  });

  factory DeviceControl.fromJson(Map<String, dynamic> json) => DeviceControl(
        href: json['href']?.toString() ?? '',
        type: json['type']?.toString() ?? '',
        authorization: _asBool(json['authorization']),
      );

  final String href;
  final String type;
  final bool authorization;

  Map<String, dynamic> toJson() => {
        'href': href,
        'type': type,
        'authorization': authorization,
      };
}

class NmosDevice extends NmosResource {
  NmosDevice({
    required super.id,
    required super.version,
    required super.label,
    required super.description,
    super.tags,
    this.deviceType = deviceTypeGeneric,
    required this.nodeId,
    this.senders = const [],
    this.receivers = const [],
    this.controls = const [],
  });

  factory NmosDevice.fromJson(Map<String, dynamic> json) => NmosDevice(
        id: json['id']?.toString() ?? '',
        version: json['version']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        tags: _tags(json['tags']),
        deviceType: json['type']?.toString() ?? deviceTypeGeneric,
        nodeId: json['node_id']?.toString() ?? '',
        senders: _listOfStrings(json['senders']),
        receivers: _listOfStrings(json['receivers']),
        controls: _listOfMaps(json['controls'])
            .map(DeviceControl.fromJson)
            .toList(growable: false),
      );

  final String deviceType;
  final String nodeId;
  final List<String> senders;
  final List<String> receivers;
  final List<DeviceControl> controls;

  @override
  NmosResourceType get type => NmosResourceType.device;

  @override
  Map<String, dynamic> toJson() => {
        ...baseJson(),
        'type': deviceType,
        'node_id': nodeId,
        'senders': senders,
        'receivers': receivers,
        'controls': controls.map((e) => e.toJson()).toList(),
      };

  @override
  NmosDevice copyWith({
    String? version,
    String? label,
    String? description,
    Map<String, List<String>>? tags,
    String? deviceType,
    String? nodeId,
    List<String>? senders,
    List<String>? receivers,
    List<DeviceControl>? controls,
  }) =>
      NmosDevice(
        id: id,
        version: version ?? this.version,
        label: label ?? this.label,
        description: description ?? this.description,
        tags: tags ?? this.tags,
        deviceType: deviceType ?? this.deviceType,
        nodeId: nodeId ?? this.nodeId,
        senders: senders ?? this.senders,
        receivers: receivers ?? this.receivers,
        controls: controls ?? this.controls,
      );
}

class NmosSource extends NmosResource {
  NmosSource({
    required super.id,
    required super.version,
    required super.label,
    required super.description,
    super.tags,
    this.format = formatVideo,
    this.caps = const {},
    required this.deviceId,
    this.parents = const [],
    this.clockName = 'clk0',
    this.grainRate,
  });

  factory NmosSource.fromJson(Map<String, dynamic> json) => NmosSource(
        id: json['id']?.toString() ?? '',
        version: json['version']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        tags: _tags(json['tags']),
        format: json['format']?.toString() ?? formatVideo,
        caps: _map(json['caps']),
        deviceId: json['device_id']?.toString() ?? '',
        parents: _listOfStrings(json['parents']),
        clockName: json['clock_name']?.toString(),
        grainRate: json['grain_rate'] is Map
            ? GrainRate.fromJson(_map(json['grain_rate']))
            : null,
      );

  final String format;
  final Map<String, dynamic> caps;
  final String deviceId;
  final List<String> parents;
  final String? clockName;
  final GrainRate? grainRate;

  @override
  NmosResourceType get type => NmosResourceType.source;

  @override
  Map<String, dynamic> toJson() => {
        ...baseJson(),
        'format': format,
        'caps': caps,
        'device_id': deviceId,
        'parents': parents,
        'clock_name': clockName,
        if (grainRate != null) 'grain_rate': grainRate!.toJson(),
      };

  @override
  NmosSource copyWith({
    String? version,
    String? label,
    String? description,
    Map<String, List<String>>? tags,
    String? format,
    Map<String, dynamic>? caps,
    String? deviceId,
    List<String>? parents,
    String? clockName,
    GrainRate? grainRate,
  }) =>
      NmosSource(
        id: id,
        version: version ?? this.version,
        label: label ?? this.label,
        description: description ?? this.description,
        tags: tags ?? this.tags,
        format: format ?? this.format,
        caps: caps ?? this.caps,
        deviceId: deviceId ?? this.deviceId,
        parents: parents ?? this.parents,
        clockName: clockName ?? this.clockName,
        grainRate: grainRate ?? this.grainRate,
      );
}

class NmosFlow extends NmosResource {
  NmosFlow({
    required super.id,
    required super.version,
    required super.label,
    required super.description,
    super.tags,
    this.format = formatVideo,
    required this.sourceId,
    required this.deviceId,
    this.parents = const [],
    this.grainRate,
    this.frameWidth = 640,
    this.frameHeight = 360,
    this.interlaceMode = 'progressive',
    this.colorspace = 'BT709',
    this.transferCharacteristic = 'SDR',
    this.mediaType = 'video/H264',
  });

  factory NmosFlow.fromJson(Map<String, dynamic> json) => NmosFlow(
        id: json['id']?.toString() ?? '',
        version: json['version']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        tags: _tags(json['tags']),
        format: json['format']?.toString() ?? formatVideo,
        sourceId: json['source_id']?.toString() ?? '',
        deviceId: json['device_id']?.toString() ?? '',
        parents: _listOfStrings(json['parents']),
        grainRate: json['grain_rate'] is Map
            ? GrainRate.fromJson(_map(json['grain_rate']))
            : null,
        frameWidth: _asInt(json['frame_width'], 640),
        frameHeight: _asInt(json['frame_height'], 360),
        interlaceMode: json['interlace_mode']?.toString() ?? 'progressive',
        colorspace: json['colorspace']?.toString() ?? 'BT709',
        transferCharacteristic:
            json['transfer_characteristic']?.toString() ?? 'SDR',
        mediaType: json['media_type']?.toString() ?? 'video/H264',
      );

  final String format;
  final String sourceId;
  final String deviceId;
  final List<String> parents;
  final GrainRate? grainRate;
  final int frameWidth;
  final int frameHeight;
  final String interlaceMode;
  final String colorspace;
  final String transferCharacteristic;
  final String mediaType;

  @override
  NmosResourceType get type => NmosResourceType.flow;

  @override
  Map<String, dynamic> toJson() => {
        ...baseJson(),
        'format': format,
        'source_id': sourceId,
        'device_id': deviceId,
        'parents': parents,
        if (grainRate != null) 'grain_rate': grainRate!.toJson(),
        'frame_width': frameWidth,
        'frame_height': frameHeight,
        'interlace_mode': interlaceMode,
        'colorspace': colorspace,
        'transfer_characteristic': transferCharacteristic,
        'media_type': mediaType,
      };

  @override
  NmosFlow copyWith({
    String? version,
    String? label,
    String? description,
    Map<String, List<String>>? tags,
    String? format,
    String? sourceId,
    String? deviceId,
    List<String>? parents,
    GrainRate? grainRate,
    int? frameWidth,
    int? frameHeight,
    String? interlaceMode,
    String? colorspace,
    String? transferCharacteristic,
    String? mediaType,
  }) =>
      NmosFlow(
        id: id,
        version: version ?? this.version,
        label: label ?? this.label,
        description: description ?? this.description,
        tags: tags ?? this.tags,
        format: format ?? this.format,
        sourceId: sourceId ?? this.sourceId,
        deviceId: deviceId ?? this.deviceId,
        parents: parents ?? this.parents,
        grainRate: grainRate ?? this.grainRate,
        frameWidth: frameWidth ?? this.frameWidth,
        frameHeight: frameHeight ?? this.frameHeight,
        interlaceMode: interlaceMode ?? this.interlaceMode,
        colorspace: colorspace ?? this.colorspace,
        transferCharacteristic:
            transferCharacteristic ?? this.transferCharacteristic,
        mediaType: mediaType ?? this.mediaType,
      );
}

class SenderSubscription {
  const SenderSubscription({this.receiverId, this.active = false});

  factory SenderSubscription.fromJson(Map<String, dynamic> json) =>
      SenderSubscription(
        receiverId: json['receiver_id']?.toString(),
        active: _asBool(json['active']),
      );

  final String? receiverId;
  final bool active;

  Map<String, dynamic> toJson() => {
        'receiver_id': receiverId,
        'active': active,
      };
}

class NmosSender extends NmosResource {
  NmosSender({
    required super.id,
    required super.version,
    required super.label,
    required super.description,
    super.tags,
    this.flowId,
    this.transport = transportRtpMulticast,
    required this.deviceId,
    this.manifestHref,
    this.interfaceBindings = const [],
    this.subscription = const SenderSubscription(),
    this.caps = const {},
  });

  factory NmosSender.fromJson(Map<String, dynamic> json) => NmosSender(
        id: json['id']?.toString() ?? '',
        version: json['version']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        tags: _tags(json['tags']),
        flowId: json['flow_id']?.toString(),
        transport: json['transport']?.toString() ?? transportRtpMulticast,
        deviceId: json['device_id']?.toString() ?? '',
        manifestHref: json['manifest_href']?.toString(),
        interfaceBindings: _listOfStrings(json['interface_bindings']),
        subscription: json['subscription'] is Map
            ? SenderSubscription.fromJson(_map(json['subscription']))
            : const SenderSubscription(),
        caps: _map(json['caps']),
      );

  final String? flowId;
  final String transport;
  final String deviceId;
  final String? manifestHref;
  final List<String> interfaceBindings;
  final SenderSubscription subscription;
  final Map<String, dynamic> caps;

  @override
  NmosResourceType get type => NmosResourceType.sender;

  @override
  Map<String, dynamic> toJson() => {
        ...baseJson(),
        'flow_id': flowId,
        'transport': transport,
        'device_id': deviceId,
        'manifest_href': manifestHref,
        'interface_bindings': interfaceBindings,
        'subscription': subscription.toJson(),
        'caps': caps,
      };

  @override
  NmosSender copyWith({
    String? version,
    String? label,
    String? description,
    Map<String, List<String>>? tags,
    String? flowId,
    String? transport,
    String? deviceId,
    String? manifestHref,
    List<String>? interfaceBindings,
    SenderSubscription? subscription,
    Map<String, dynamic>? caps,
  }) =>
      NmosSender(
        id: id,
        version: version ?? this.version,
        label: label ?? this.label,
        description: description ?? this.description,
        tags: tags ?? this.tags,
        flowId: flowId ?? this.flowId,
        transport: transport ?? this.transport,
        deviceId: deviceId ?? this.deviceId,
        manifestHref: manifestHref ?? this.manifestHref,
        interfaceBindings: interfaceBindings ?? this.interfaceBindings,
        subscription: subscription ?? this.subscription,
        caps: caps ?? this.caps,
      );
}

class ReceiverSubscription {
  const ReceiverSubscription({this.senderId, this.active = false});

  factory ReceiverSubscription.fromJson(Map<String, dynamic> json) =>
      ReceiverSubscription(
        senderId: json['sender_id']?.toString(),
        active: _asBool(json['active']),
      );

  final String? senderId;
  final bool active;

  Map<String, dynamic> toJson() => {
        'sender_id': senderId,
        'active': active,
      };
}

class NmosReceiver extends NmosResource {
  NmosReceiver({
    required super.id,
    required super.version,
    required super.label,
    required super.description,
    super.tags,
    required this.deviceId,
    this.transport = transportRtp,
    this.format = formatVideo,
    this.caps = const {
      'media_types': ['video/H264'],
    },
    this.interfaceBindings = const [],
    this.subscription = const ReceiverSubscription(),
  });

  factory NmosReceiver.fromJson(Map<String, dynamic> json) => NmosReceiver(
        id: json['id']?.toString() ?? '',
        version: json['version']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        tags: _tags(json['tags']),
        deviceId: json['device_id']?.toString() ?? '',
        transport: json['transport']?.toString() ?? transportRtp,
        format: json['format']?.toString() ?? formatVideo,
        caps: _map(json['caps']),
        interfaceBindings: _listOfStrings(json['interface_bindings']),
        subscription: json['subscription'] is Map
            ? ReceiverSubscription.fromJson(_map(json['subscription']))
            : const ReceiverSubscription(),
      );

  final String deviceId;
  final String transport;
  final String format;
  final Map<String, dynamic> caps;
  final List<String> interfaceBindings;
  final ReceiverSubscription subscription;

  @override
  NmosResourceType get type => NmosResourceType.receiver;

  @override
  Map<String, dynamic> toJson() => {
        ...baseJson(),
        'device_id': deviceId,
        'transport': transport,
        'format': format,
        'caps': caps,
        'interface_bindings': interfaceBindings,
        'subscription': subscription.toJson(),
      };

  @override
  NmosReceiver copyWith({
    String? version,
    String? label,
    String? description,
    Map<String, List<String>>? tags,
    String? deviceId,
    String? transport,
    String? format,
    Map<String, dynamic>? caps,
    List<String>? interfaceBindings,
    ReceiverSubscription? subscription,
  }) =>
      NmosReceiver(
        id: id,
        version: version ?? this.version,
        label: label ?? this.label,
        description: description ?? this.description,
        tags: tags ?? this.tags,
        deviceId: deviceId ?? this.deviceId,
        transport: transport ?? this.transport,
        format: format ?? this.format,
        caps: caps ?? this.caps,
        interfaceBindings: interfaceBindings ?? this.interfaceBindings,
        subscription: subscription ?? this.subscription,
      );
}
