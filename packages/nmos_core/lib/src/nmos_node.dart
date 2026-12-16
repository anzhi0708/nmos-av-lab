/// AMWA NMOS IS-04 v1.3 Node state: identity, resources and monotonic versions.
library;

import 'package:uuid/uuid.dart';

import 'resource_models.dart';
import 'tai.dart';

/// Key-value persistence abstraction for stable resource UUIDs.
abstract class IdentityStore {
  String? read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class MemoryIdentityStore implements IdentityStore {
  final Map<String, String> _values = {};

  @override
  String? read(String key) => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}

/// Reserves persistent UUIDs for a node and its fixed resource roles.
///
/// UUIDs are generated once and stored under [namespace] so that restarts and
/// network changes never create duplicate NMOS devices.
class PersistentIdentity {
  PersistentIdentity(this.store, {this.namespace = 'nmos_av_lab'});

  final IdentityStore store;
  final String namespace;
  final Uuid _uuid = const Uuid();

  String getOrCreate(String key) {
    final storageKey = '$namespace.$key';
    final existing = store.read(storageKey);
    if (existing != null && isNmosUuid(existing)) {
      return existing;
    }
    final created = _uuid.v4();
    store.write(storageKey, created);
    return created;
  }

  /// Generates a UUID for a dynamic resource (e.g. added Sender/receiver).
  String newId() => _uuid.v4();
}

/// Live IS-04 resource set for one Node, with version management.
class NmosNodeState {
  NmosNodeState({
    required this.node,
    required this.device,
    Map<String, NmosSource>? sources,
    Map<String, NmosFlow>? flows,
    Map<String, NmosSender>? senders,
    Map<String, NmosReceiver>? receivers,
    TaiVersionClock? clock,
  })  : sources = sources ?? {},
        flows = flows ?? {},
        senders = senders ?? {},
        receivers = receivers ?? {},
        clock = clock ?? TaiVersionClock() {
    this.clock.observe(node.version);
  }

  NmosNode node;
  NmosDevice device;
  final Map<String, NmosSource> sources;
  final Map<String, NmosFlow> flows;
  final Map<String, NmosSender> senders;
  final Map<String, NmosReceiver> receivers;
  final TaiVersionClock clock;

  /// Returns all resources in IS-04 registration dependency order.
  List<NmosResource> allResources() => [
        node,
        device,
        ...sources.values,
        ...flows.values,
        ...senders.values,
        ...receivers.values,
      ];

  String nextVersion() => clock.next();

  /// Updates the advertised Node API endpoint (e.g. after an IP change).
  void updateEndpoint({
    required String host,
    required int port,
    List<NodeInterface>? interfaces,
  }) {
    final stamp = nextVersion();
    final base = 'http://$host:$port';
    node = node.copyWith(
      version: stamp,
      href: '$base/',
      hostname: host,
      api: NodeApi(
        versions: const [kIs04Version],
        endpoints: [
          NodeApiEndpoint(host: host, port: port, protocol: 'http'),
        ],
      ),
      interfaces: interfaces ?? node.interfaces,
    );
    device = device.copyWith(
      version: stamp,
      controls: [
        DeviceControl(
          href: '$base/x-nmos/connection/$kIs05Version/',
          type: controlTypeSrCtrl,
        ),
      ],
    );
    final bindings = interfaces != null && interfaces.length == 1
        ? [interfaces.single.name] : null;
    for (final entry in receivers.entries.toList()) {
      receivers[entry.key] = entry.value.copyWith(
        version: stamp,
        interfaceBindings: bindings,
      );
    }
    for (final entry in senders.entries.toList()) {
      senders[entry.key] = entry.value.copyWith(
        version: stamp,
        interfaceBindings: bindings,
        manifestHref:
            '$base/x-nmos/connection/$kIs05Version/single/senders/${entry.key}/transportfile',
      );
    }
  }

  NmosSender? updateSenderSubscription(
    String id, {
    String? receiverId,
    required bool active,
  }) {
    final current = senders[id];
    if (current == null) return null;
    final updated = current.copyWith(
      version: nextVersion(),
      subscription: SenderSubscription(
        receiverId: active ? receiverId : null,
        active: active,
      ),
    );
    senders[id] = updated;
    return updated;
  }

  NmosReceiver? updateReceiverSubscription(
    String id, {
    String? senderId,
    required bool active,
  }) {
    final current = receivers[id];
    if (current == null) return null;
    final updated = current.copyWith(
      version: nextVersion(),
      subscription: ReceiverSubscription(
        senderId: active ? senderId : null,
        active: active,
      ),
    );
    receivers[id] = updated;
    return updated;
  }

  /// Adds a Sender resource with its associated Source/Flow and Device list entry.
  ({NmosSource source, NmosFlow flow, NmosSender sender}) addSender({
    required String id,
    required String sourceId,
    required String flowId,
    required String label,
    required String interfaceName,
    String transport = transportRtpMulticast,
    int frameWidth = 640,
    int frameHeight = 360,
    int frameRate = 30,
    String mediaType = 'video/H264',
  }) {
    final stamp = nextVersion();
    final base = _baseUrl();
    final source = NmosSource(
      id: sourceId,
      version: stamp,
      label: '$label Source',
      description: '$label video source',
      deviceId: device.id,
      grainRate: GrainRate(numerator: frameRate),
    );
    final flow = NmosFlow(
      id: flowId,
      version: stamp,
      label: '$label Flow',
      description: '$label coded video flow',
      sourceId: sourceId,
      deviceId: device.id,
      grainRate: GrainRate(numerator: frameRate),
      frameWidth: frameWidth,
      frameHeight: frameHeight,
      mediaType: mediaType,
    );
    final sender = NmosSender(
      id: id,
      version: stamp,
      label: label,
      description: '$label RTP video sender',
      flowId: flowId,
      transport: transport,
      deviceId: device.id,
      manifestHref:
          '$base/x-nmos/connection/$kIs05Version/single/senders/$id/transportfile',
      interfaceBindings: [interfaceName],
    );
    sources[sourceId] = source;
    flows[flowId] = flow;
    senders[id] = sender;
    device = device.copyWith(
      version: stamp,
      senders: [...device.senders, id],
    );
    return (source: source, flow: flow, sender: sender);
  }

  void removeSender(String id) {
    final sender = senders.remove(id);
    if (sender == null) return;
    final stamp = nextVersion();
    if (sender.flowId != null) {
      final flow = flows.remove(sender.flowId!);
      if (flow != null) {
        sources.remove(flow.sourceId);
      }
    }
    device = device.copyWith(
      version: stamp,
      senders: device.senders.where((e) => e != id).toList(),
    );
  }

  ({NmosReceiver receiver}) addReceiver({
    required String id,
    required String label,
    required String interfaceName,
    String transport = transportRtp,
  }) {
    final stamp = nextVersion();
    final receiver = NmosReceiver(
      id: id,
      version: stamp,
      label: label,
      description: '$label H.264 RTP video receiver',
      deviceId: device.id,
      transport: transport,
      interfaceBindings: [interfaceName],
    );
    receivers[id] = receiver;
    device = device.copyWith(
      version: stamp,
      receivers: [...device.receivers, id],
    );
    return (receiver: receiver);
  }

  void removeReceiver(String id) {
    if (receivers.remove(id) == null) return;
    final stamp = nextVersion();
    device = device.copyWith(
      version: stamp,
      receivers: device.receivers.where((e) => e != id).toList(),
    );
  }

  void renameReceiver(String id, String label) {
    final current = receivers[id];
    if (current == null) return;
    receivers[id] = current.copyWith(
      version: nextVersion(),
      label: label,
      description: '$label H.264 RTP video receiver',
    );
  }

  String _baseUrl() {
    final endpoint = node.api.endpoints.first;
    return '${endpoint.protocol}://${endpoint.host}:${endpoint.port}';
  }
}
