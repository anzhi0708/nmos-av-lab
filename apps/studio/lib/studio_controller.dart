import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nmos_core/nmos_core.dart';
import 'package:nmos_media/nmos_media.dart';
import 'package:nmos_network/nmos_network.dart';

import 'prefs_store.dart';
import 'portable_registry.dart';

class SenderConfig {
  SenderConfig({
    required this.id,
    required this.sourceId,
    required this.flowId,
    required this.label,
    this.pattern = 'testsrc2',
    this.localVideoPath,
    this.width = 640,
    this.height = 360,
    this.frameRate = 30,
    this.bitrate = '1M',
    this.gop = 30,
    this.ttl = 1,
    this.sourcePort = 16004,
    this.destinationPort = 5004,
    this.destinationIp = '239.100.0.1',
    this.multicast = true,
    this.autoStart = true,
  });

  final String id;
  final String sourceId;
  final String flowId;
  String label;
  String pattern;
  String? localVideoPath;
  int width;
  int height;
  int frameRate;
  String bitrate;
  int gop;
  int ttl;
  int sourcePort;
  int destinationPort;
  String destinationIp;
  bool multicast;
  bool autoStart;

  String get transportUrn =>
      multicast ? transportRtpMulticast : transportRtpUnicast;

  Map<String, dynamic> toJson() => {
        'id': id,
        'sourceId': sourceId,
        'flowId': flowId,
        'label': label,
        'pattern': pattern,
        'localVideoPath': localVideoPath,
        'width': width,
        'height': height,
        'frameRate': frameRate,
        'bitrate': bitrate,
        'gop': gop,
        'ttl': ttl,
        'sourcePort': sourcePort,
        'destinationPort': destinationPort,
        'destinationIp': destinationIp,
        'multicast': multicast,
        'autoStart': autoStart,
      };

  static SenderConfig fromJson(Map<String, dynamic> json) => SenderConfig(
        id: json['id'].toString(),
        sourceId: json['sourceId'].toString(),
        flowId: json['flowId'].toString(),
        label: json['label']?.toString() ?? 'Sender',
        pattern: json['pattern']?.toString() ?? 'testsrc2',
        localVideoPath: json['localVideoPath']?.toString(),
        width: (json['width'] as num?)?.toInt() ?? 640,
        height: (json['height'] as num?)?.toInt() ?? 360,
        frameRate: (json['frameRate'] as num?)?.toInt() ?? 30,
        bitrate: json['bitrate']?.toString() ?? '1M',
        gop: (json['gop'] as num?)?.toInt() ?? 30,
        ttl: (json['ttl'] as num?)?.toInt() ?? 1,
        sourcePort: (json['sourcePort'] as num?)?.toInt() ?? 16004,
        destinationPort: (json['destinationPort'] as num?)?.toInt() ?? 5004,
        destinationIp: json['destinationIp']?.toString() ?? '239.100.0.1',
        multicast: json['multicast'] as bool? ?? true,
        autoStart: json['autoStart'] as bool? ?? true,
      );
}

class SenderView {
  SenderView({
    required this.config,
    required this.sending,
    required this.rtpEnabled,
    required this.masterEnable,
    required this.activeParams,
    this.sdp,
    this.ffmpegRunning = false,
    this.pid,
    this.error,
  });

  final SenderConfig config;
  final bool sending;
  final bool rtpEnabled;
  final bool masterEnable;
  final SenderTransportParams activeParams;
  final String? sdp;
  final bool ffmpegRunning;
  final int? pid;
  final String? error;

  String get channelLabel => activeParams.destinationIp == 'auto'
      ? 'auto'
      : '${activeParams.destinationIp}:${activeParams.destinationPort}';
}

class ReceiverView {
  ReceiverView({
    required this.receiver,
    required this.active,
    required this.staged,
    required this.playback,
    required this.stats,
    this.constraintsInterfaceIps = const [],
  });

  final NmosReceiver receiver;
  final ReceiverActiveConfig active;
  final ReceiverStagedConfig staged;
  final PlaybackSnapshot playback;
  final RtpStatisticsSnapshot? stats;
  final List<String> constraintsInterfaceIps;

  bool get activeEnabled => active.isReceiving;
  String get senderLabel {
    final id = active.senderId;
    if (id == null) return '-';
    return id;
  }
}

class RemoteSender {
  RemoteSender({
    required this.id,
    required this.label,
    required this.nodeId,
    required this.deviceId,
    required this.manifestHref,
    required this.transport,
  });

  final String id;
  final String label;
  final String nodeId;
  final String deviceId;
  final String? manifestHref;
  final String transport;

  Map<String, dynamic> raw = {};
}

class RemoteReceiver {
  RemoteReceiver({
    required this.id,
    required this.label,
    required this.nodeId,
    required this.deviceId,
    required this.transport,
    required this.active,
    this.senderId,
  });

  final String id;
  final String label;
  final String nodeId;
  final String deviceId;
  final String transport;
  final bool active;
  final String? senderId;

  Map<String, dynamic> raw = {};
}

class StudioController extends ChangeNotifier {
  bool _initialized = false;
  bool get initialized => _initialized;

  final MemoryLogStore logs = MemoryLogStore(maxEntries: 3000);
  late SharedPreferences _prefs;
  late PrefsIdentityStore _identity;
  late PersistentIdentity _ids;

  // Settings
  String _registryMode = 'auto'; // auto | manual
  String _manualRegistryUrl = '';
  int _httpPort = 8890;
  String? _selectedInterfaceIp;
  String _themeMode = 'dark';
  bool _autoStartSenders = true;

  String get registryMode => _registryMode;
  String get manualRegistryUrl => _manualRegistryUrl;
  int get httpPort => _httpPort;
  String? get selectedInterfaceIp => _selectedInterfaceIp;
  String get themeMode => _themeMode;
  bool get autoStartSenders => _autoStartSenders;

  // Node state
  NmosNodeState? _nodeState;
  Is05Server? _is05;
  NmosHttpServer? _httpServer;
  MediaEngine? _mediaEngine;
  RegistrationManager? _registration;
  Timer? _registryLoop;
  PortableRegistry? _portable;

  Future<void> _stopPortable() async {
    final old = _portable;
    _portable = null;
    await old?.close();
  }

  Timer? _networkMonitor;
  Timer? _directoryTimer;
  bool _refreshingDirectory = false;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  NmosNodeState? get nodeState => _nodeState;
  Is05Server? get is05 => _is05;
  NmosHttpServer? get httpServer => _httpServer;
  MediaEngine? get mediaEngine => _mediaEngine;
  RegistrationManager? get registration => _registration;

  String _advertisedIp = '';
  String get advertisedIp => _advertisedIp;
  String _ifaceName = 'nmos0';
  String get ifaceName => _ifaceName;
  String _registryUrl = '';
  String get registryUrl => _registryUrl;
  RegistrationState get registrationState =>
      _registration?.state ?? RegistrationState.idle;

  String get registryStateLabel => switch (registrationState) {
        RegistrationState.registered => _portable?.running == true
            ? 'Registry connected (bundled)'
            : 'Registry connected',
        RegistrationState.registering => 'Registering with Registry...',
        RegistrationState.reconnecting => 'Registry reconnecting...',
        RegistrationState.rejected => 'Registry rejected resources',
        RegistrationState.idle => 'Registry discovery pending...',
      };

  List<InterfaceAddress> interfaces = [];
  late final String _ffmpegPath = resolveStudioFfmpeg();
  String? _ffmpegVersion;
  String? get ffmpegVersion => _ffmpegVersion;
  DiscoveryResult? lastDiscovery;
  String? lastError;
  String nodeApiBase = '';
  String connectionApiBase = '';
  bool _busyDiscovering = false;

  final Map<String, SenderConfig> _senderConfigs = {};
  final Map<String, FfmpegSender> _ffmpeg = {};
  final Map<String, String> _senderSdps = {};
  final Map<String, String> _senderErrors = {};
  int _senderPortCursor = 0;

  List<SenderConfig> get senderConfigs => _senderConfigs.values.toList(growable: false);

  // Remote directory (Routing Matrix)
  List<RemoteSender> remoteSenders = [];
  List<RemoteReceiver> remoteReceivers = [];
  String? routingError;
  String? _routingStatus;
  String? get routingStatus => _routingStatus;

  final StreamController<void> _uiEvents = StreamController<void>.broadcast();
  Stream<void> get uiEvents => _uiEvents.stream;

  void _emit() {
    if (!_uiEvents.isClosed) _uiEvents.add(null);
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Initialization
  // ---------------------------------------------------------------------------

  Future<void> init() async {
    if (_initialized) return;
    _prefs = await SharedPreferences.getInstance();
    _identity = PrefsIdentityStore(_prefs);
    _ids = PersistentIdentity(_identity, namespace: 'studio');
    _loadSettings();
    _ffmpegVersion = await probeFfmpeg(_ffmpegPath);
    if (_ffmpegVersion == null) {
      logs.warning('FFMPEG', 'Cannot run $_ffmpegPath');
    } else {
      logs.info('FFMPEG', '$_ffmpegPath — $_ffmpegVersion');
    }

    await refreshInterfaces();
    if (_selectedInterfaceIp == null ||
        !interfaces.any((i) => i.address == _selectedInterfaceIp)) {
      _selectedInterfaceIp = _defaultInterface()?.address;
    }
    if (_selectedInterfaceIp == null) {
      logs.error('NET', 'No usable IPv4 interface found');
      _initialized = true;
      _emit();
      return;
    }
    _advertisedIp = _selectedInterfaceIp!;
    _ifaceName = _ifaceNameForIp(_advertisedIp) ?? 'nmos0';

    await _setupNode();
    _initialized = true;
    _startServices();
    _emit();
  }

  void _loadSettings() {
    _registryMode = _prefs.getString('studio.registryMode') ?? 'auto';
    _manualRegistryUrl = _prefs.getString('studio.manualRegistryUrl') ?? '';
    _httpPort = _prefs.getInt('studio.httpPort') ?? 8890;
    _selectedInterfaceIp = _prefs.getString('studio.interfaceIp');
    _themeMode = _prefs.getString('studio.themeMode') ?? 'dark';
    _autoStartSenders = _prefs.getBool('studio.autoStartSenders') ?? true;
  }

  Future<void> refreshInterfaces() async {
    interfaces = await InterfaceInspector().inspect();
  }

  InterfaceAddress? _defaultInterface() => preferredInterface(interfaces);

  String? _ifaceNameForIp(String ip) {
    for (final i in interfaces) {
      if (i.address == ip) return i.interfaceName;
    }
    return null;
  }

  Future<void> _setupNode() async {
    final nodeId = _ids.getOrCreate('node');
    final deviceId = _ids.getOrCreate('device');
    final clock = TaiVersionClock();
    final base = 'http://$_advertisedIp:$_httpPort';
    nodeApiBase = '$base/x-nmos/node/$kIs04Version/';
    connectionApiBase = '$base/x-nmos/connection/$kIs05Version/';
    final node = NmosNode(
      id: nodeId,
      version: clock.next(),
      label: '${Platform.localHostname} Studio',
      description: 'NMOS AV Lab Studio video node',
      href: '$base/',
      hostname: _advertisedIp,
      api: NodeApi(
        versions: const [kIs04Version],
        endpoints: [
          NodeApiEndpoint(host: _advertisedIp, port: _httpPort),
        ],
      ),
      clocks: [const NodeClock(name: 'clk0')],
      interfaces: [
        NodeInterface(
          name: _ifaceName,
          chassisId: _syntheticMac(nodeId),
          portId: _syntheticMac(deviceId),
        ),
      ],
    );
    final device = NmosDevice(
      id: deviceId,
      version: clock.next(),
      label: 'Desktop RTP Video Sources',
      description: 'Studio senders and local receivers',
      nodeId: nodeId,
      controls: [
        DeviceControl(
          href: '$base/x-nmos/connection/$kIs05Version/',
          type: controlTypeSrCtrl,
        ),
      ],
    );
    final state = NmosNodeState(
      node: node,
      device: device,
      clock: clock,
    );
    _nodeState = state;

    // Restore or create sender configs.
    final saved = _prefs.getString('studio.senders');
    if (saved != null) {
      try {
        final list = (jsonDecode(saved) as List).cast<Map<String, dynamic>>();
        for (final item in list) {
          final cfg = SenderConfig.fromJson(item);
          if (isNmosUuid(cfg.id) && isNmosUuid(cfg.sourceId) && isNmosUuid(cfg.flowId)) {
            _senderConfigs[cfg.id] = cfg;
          }
        }
      } on Object catch (e) {
        logs.warning('CONFIG', 'Failed to restore senders: $e');
      }
    }
    if (_senderConfigs.isEmpty) {
      _createDefaultSenders();
    }

    final is05 = Is05Server(
      nodeState: state,
      nodeId: () => state.node.id,
      onResourceUpdated: (resource) async {
        await _registration?.updateResource(resource);
      },
      log: (message) => logs.info('IS-05', message),
    );
    _is05 = is05;

    for (final cfg in _senderConfigs.values) {
      _registerSenderResources(cfg, onLoad: true);
    }
    // Default local receivers
    var rxCount = _prefs.getInt('studio.localReceiverCount') ?? 1;
    if (rxCount < 1) rxCount = 1;
    for (var i = 1; i <= rxCount; i++) {
      final id = _ids.getOrCreate('rx.$i');
      state.addReceiver(id: id, label: 'Studio RX $i', interfaceName: _ifaceName);
      _addReceiverConnection(id, defaultPort: 5004 + 2 * (i - 1), useStableId: true);
    }

    is05.updateLocalInterfaceIp(_advertisedIp, [ _advertisedIp ]);

    final workDir = await _workDirectory();
    final engine = MediaEngine(
      workDirectory: Directory('${workDir.path}${Platform.pathSeparator}players'),
      log: logs,
      signalTimeout: const Duration(seconds: 2),
    );
    _mediaEngine = engine;
    engine.playbackStates.listen((_) => _emit());

    final httpServer = NmosHttpServer(
      nodeState: state,
      connectionServer: is05,
      onRequest: (summary) => logs.debug('HTTP', summary),
      onError: (message) => logs.error('HTTP', message),
    );
    _httpServer = httpServer;
    try {
      await httpServer.start(host: '0.0.0.0', port: _httpPort);
      if (httpServer.port != _httpPort) {
        logs.warning('HTTP', 'Port $_httpPort busy; listening on ${httpServer.port}');
        _httpPort = httpServer.port;
        state.updateEndpoint(host: _advertisedIp, port: _httpPort, interfaces: state.node.interfaces);
        nodeApiBase = 'http://$_advertisedIp:$_httpPort/x-nmos/node/$kIs04Version/';
        connectionApiBase =
            'http://$_advertisedIp:$_httpPort/x-nmos/connection/$kIs05Version/';
      }
      logs.info('HTTP', 'Node API: $nodeApiBase');
      logs.info('HTTP', 'Connection API: $connectionApiBase');
    } on Object catch (e) {
      logs.error('HTTP', 'Failed to start HTTP server: $e');
      lastError = 'HTTP server failed: $e';
    }
  }

  void _createDefaultSenders() {
    final defaults = [
      ('Sender A', 'testsrc2', '239.100.0.1', 5004, 16004),
      ('Sender B', 'testsrc', '239.100.0.2', 5006, 16006),
    ];
    for (var i = 0; i < defaults.length; i++) {
      final d = defaults[i];
      final cfg = SenderConfig(
        id: _ids.getOrCreate('sender.$i'),
        sourceId: _ids.getOrCreate('source.$i'),
        flowId: _ids.getOrCreate('flow.$i'),
        label: d.$1,
        pattern: d.$2,
        destinationIp: d.$3,
        destinationPort: d.$4,
        sourcePort: d.$5,
      );
      _senderConfigs[cfg.id] = cfg;
    }
    _saveSenders();
  }

  void _registerSenderResources(SenderConfig cfg, {bool onLoad = false}) {
    final state = _nodeState!;
    final is05 = _is05!;
    if (!state.senders.containsKey(cfg.id)) {
      state.addSender(
        id: cfg.id,
        sourceId: cfg.sourceId,
        flowId: cfg.flowId,
        label: cfg.label,
        interfaceName: _ifaceName,
        transport: cfg.transportUrn,
        frameWidth: cfg.width,
        frameHeight: cfg.height,
        frameRate: cfg.frameRate,
      );
    }
    // Ensure Source/Flow/Device metadata match config.
    state.sources[cfg.sourceId] = state.sources[cfg.sourceId]!.copyWith(
      label: '${cfg.label} Source',
      grainRate: GrainRate(numerator: cfg.frameRate),
    );
    state.flows[cfg.flowId] = state.flows[cfg.flowId]!.copyWith(
      label: '${cfg.label} Flow',
      grainRate: GrainRate(numerator: cfg.frameRate),
      frameWidth: cfg.width,
      frameHeight: cfg.height,
    );
    state.senders[cfg.id] = state.senders[cfg.id]!.copyWith(
      label: cfg.label,
      description: '${cfg.label} RTP video sender',
      transport: cfg.transportUrn,
    );

    final params = SenderTransportParams(
      sourceIp: _advertisedIp,
      destinationIp: cfg.destinationIp,
      sourcePort: cfg.sourcePort,
      destinationPort: cfg.destinationPort,
      rtpEnabled: false,
    );
    final staged = SenderStagedConfig(
      masterEnable: false,
      transportParams: [params],
    );
    final connection = SenderConnection(
      id: cfg.id,
      transportUrn: cfg.transportUrn,
      staged: staged,
      active: const SenderActiveConfig(
        masterEnable: false,
        transportParams: [],
      ).copyWithEmpty(params),
      onActivate: _activateSender,
      defaultDestinationIp: cfg.destinationIp,
      defaultSourcePort: cfg.sourcePort,
      defaultDestinationPort: cfg.destinationPort,
      allowedSourceIps: {_advertisedIp},
      transportFileProvider: (id) => _senderSdps[id],
    );
    if (onLoad) {
      // Reset active so registration starts clean.
      connection.active = SenderActiveConfig(
        masterEnable: false,
        transportParams: [params],
      );
      connection.staged = staged;
    }
    is05.addSender(connection);
  }

  void _addReceiverConnection(String id, {required int defaultPort, bool useStableId = false}) {
    final is05 = _is05!;
    final params = ReceiverTransportParams(
      interfaceIp: _advertisedIp,
      destinationPort: defaultPort,
      rtpEnabled: false,
    );
    const file = TransportFile();
    final initial = ReceiverStagedConfig(
      masterEnable: false,
      transportFile: file,
      transportParams: [params],
    );
    is05.addReceiver(ReceiverConnection(
      id: id,
      staged: initial,
      active: ReceiverActiveConfig(
        masterEnable: false,
        transportFile: file,
        transportParams: [params],
      ),
      onActivate: _activateReceiver,
      localInterfaceIp: _advertisedIp,
      defaultDestinationPort: defaultPort,
      unicastCompat: true,
    ));
  }

  String _syntheticMac(String uuid) {
    final hex = uuid.replaceAll('-', '').padRight(12, '0');
    final chars = <String>['02'];
    for (var i = 2; i < 12; i += 2) {
      chars.add(hex.substring(i, i + 2));
    }
    return chars.join('-').toLowerCase();
  }

  Future<Directory> _workDirectory() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}media');
    await dir.create(recursive: true);
    return dir;
  }

  // ---------------------------------------------------------------------------
  // Services & registration
  // ---------------------------------------------------------------------------

  void _startServices() {
    // Registration loop (discovery + manual + reconnect).
    _registryLoop = Timer.periodic(const Duration(seconds: 5), (_) => _registryTick());
    unawaited(_registryTick());


    _networkMonitor = Timer.periodic(const Duration(seconds: 8), (_) => _checkNetwork());
    _directoryTimer = Timer.periodic(const Duration(seconds: 5), (_) => _autoRefreshDirectory());
    try {
      _connectivitySub = Connectivity().onConnectivityChanged.listen((_) => _checkNetwork());
    } on Object {
      // connectivity_plus may be unavailable on some desktop setups.
    }

    // Auto-start default senders.
    if (_autoStartSenders) {
      for (final cfg in _senderConfigs.values) {
        if (cfg.autoStart) {
          unawaited(startSender(cfg.id));
        }
      }
    }
  }

  int _networkEpoch = 0;
  bool _switching = false;
  bool _waitingForNetwork = false;

  Future<void> _registryTick() async {
    if (_shutdownFuture != null || _busyDiscovering || _switching || _waitingForNetwork) return;
    final epoch = _networkEpoch;
    if (_registration?.state == RegistrationState.registered) return;
    _busyDiscovering = true;
    try {
      String? url;
      if (_registryMode == 'manual') {
        if (_manualRegistryUrl.trim().isEmpty) return;
        url = RegistryClient.normalizeRegistrationUrl(_manualRegistryUrl);
      } else {
        final result = await MdnRegistryDiscovery(log: logs)
            .discover(
              duration: const Duration(seconds: 3),
              probe: isRegistrationApi,
              preferInterfaceIp: _advertisedIp,
            );
        if (epoch != _networkEpoch) return;
        lastDiscovery = result;
        url = result.selectedUrl;
        if (_portable?.running == true && url != null &&
            (Uri.parse(url).host != _advertisedIp ||
             Uri.parse(url).port != _portable!.port)) {
          await _stopPortable();
          if (epoch != _networkEpoch) return;
        }
        if (url == null && Platform.isWindows) {
          if (_portable?.running != true) {
            _portable = PortableRegistry((line) => logs.info('REGISTRY', line));
          }
          url = await _portable!.select(_advertisedIp, url);
          if (epoch != _networkEpoch) return;
          if (url != null) url = RegistryClient.normalizeRegistrationUrl(url);
        }
      }
      if (url == null) {
        logs.debug('REGISTRY', 'No Registry discovered yet');
        return;
      }
      if (url.startsWith('https://')) {
        logs.warning('REGISTRY', 'HTTPS Registry is not supported by this version');
        return;
      }
      _registryUrl = url;
      final reg = _registration;
      if (reg == null) {
        final client = RegistryClient(registrationUrl: url, log: logs);
        _registration = RegistrationManager(
          client: client,
          getResources: () => _nodeState?.allResources() ?? const [],
          nodeId: () => _nodeState!.node.id,
          log: logs,
          heartbeatInterval: const Duration(seconds: 5),
          onStateChanged: (_) {
            _emit();
          },
        );
        // start() performs the first registration immediately.
        _registration!.start();
        return;
      } else {
        reg.client.registrationUrl = url;
        reg.invalidate();
      }
      await _registration!.registerAll().catchError((Object e) {
        logs.warning('REGISTRY', 'Registration attempt failed: $e');
      });
    } on Object catch (e) {
      logs.warning('REGISTRY', 'Discovery error: $e');
    } finally {
      _busyDiscovering = false;
      if (_shutdownFuture == null) _emit();
    }
  }

  bool _busyNetworkCheck = false;

  void _detachRegistry() {
    _networkEpoch++;
    unawaited(_stopPortable());
    _registration?.detach();
    _registration = null;
    _registryUrl = '';
    lastDiscovery = null;
  }

  Future<void> _checkNetwork() async {
    if (_busyNetworkCheck || _switching) return;
    _busyNetworkCheck = true;
    try {
      await refreshInterfaces();
      bool present() => interfaces.any((i) =>
          i.address == _advertisedIp && i.interfaceName == _ifaceName);
      if (!_waitingForNetwork && present()) return;
      if (!_waitingForNetwork) {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        await refreshInterfaces();
        if (_switching || present()) return;
      }
      final replacement = replacementInterface(interfaces,
          previousName: _ifaceName, savedIp: _selectedInterfaceIp);
      if (replacement == null) {
        if (!_waitingForNetwork) {
          _waitingForNetwork = true;
          _detachRegistry();
          logs.warning('NET', 'Waiting for a LAN address after losing $_advertisedIp');
          _emit();
        }
        return;
      }
      await changeInterface(replacement.address, persist: false);
    } on Object catch (e) {
      logs.warning('NET', 'Network recovery failed: $e');
    } finally {
      _busyNetworkCheck = false;
    }
  }

  Future<void> changeInterface(String ip, {bool persist = true}) async {
    if (!interfaces.any((i) => i.address == ip)) {
      interfaces = await InterfaceInspector().inspect();
    }
    if (!interfaces.any((i) => i.address == ip)) {
      lastError = 'Interface $ip not available';
      _emit();
      return;
    }
    if (_switching) return;
    _switching = true;
    _detachRegistry();
    try {
      // Stop active senders and receivers on the old interface.
      for (final cfg in _senderConfigs.values) {
        await stopSender(cfg.id, updateIs05: false);
      }
      final engine = _mediaEngine;
      if (engine != null) {
        for (final rx in _nodeState!.receivers.keys.toList()) {
          await engine.disconnectReceiver(rx);
        }
      }
      _advertisedIp = ip;
      _ifaceName = _ifaceNameForIp(ip) ?? _ifaceName;
      if (persist) {
        _selectedInterfaceIp = ip;
        await _prefs.setString('studio.interfaceIp', ip);
      }
      final state = _nodeState!;
      final nodeIntf = NodeInterface(
        name: _ifaceName,
        chassisId: _syntheticMac(state.node.id),
        portId: _syntheticMac(state.device.id),
      );
      state.updateEndpoint(host: _advertisedIp, port: _httpPort, interfaces: [nodeIntf]);
      await _is05!.rebindMedia(_advertisedIp);
      nodeApiBase = 'http://$_advertisedIp:$_httpPort/x-nmos/node/$kIs04Version/';
      connectionApiBase = 'http://$_advertisedIp:$_httpPort/x-nmos/connection/$kIs05Version/';
      logs.info('NET', 'Advertised address changed to $_advertisedIp ($_ifaceName); re-registering');
      _waitingForNetwork = false;
    } finally {
      _switching = false;
      _emit();
    }
    await _registryTick();
  }

  // ---------------------------------------------------------------------------
  // Sender operations
  // ---------------------------------------------------------------------------

  Future<void> _activateSender(String senderId, SenderActiveConfig active) async {
    final cfg = _senderConfigs[senderId];
    if (cfg == null) {
      throw NmosApiException(404, 'Sender configuration not found');
    }
    if (!active.isSending) {
      await _stopSenderProcess(senderId);
      _senderSdps.remove(senderId);
      return;
    }
    final leg = active.transportParams.first;
    if (leg.sourceIp == 'auto' || leg.destinationIp == 'auto') {
      throw NmosApiException(400, 'Resolved sender parameters required');
    }
    if (leg.sourcePort is! int || leg.destinationPort is! int) {
      throw NmosApiException(400, 'Resolved sender ports required');
    }
    if (_ffmpegVersion == null) {
      throw NmosApiException(
        500,
        'Cannot run $_ffmpegPath. Check your FFmpeg installation.',
      );
    }
    final mediaConfig = SenderMediaConfig(
      ffmpegPath: _ffmpegPath,
      sourceIp: leg.sourceIp,
      destinationIp: leg.destinationIp,
      destinationPort: leg.destinationPort as int,
      sourcePort: leg.sourcePort as int,
      width: cfg.width,
      height: cfg.height,
      frameRate: cfg.frameRate,
      bitrate: cfg.bitrate,
      gop: cfg.gop,
      ttl: cfg.ttl,
      pattern: cfg.pattern,
      localVideoPath: cfg.localVideoPath,
    );
    await _ffmpeg[senderId]?.stop();
    late final FfmpegSender ff;
    ff = FfmpegSender(
      id: senderId,
      workDirectory: await _workDirectory(),
      log: logs,
      onUnexpectedExit: (id, code) {
        if (!identical(_ffmpeg[id], ff)) return;
        logs.error('SENDER', 'FFmpeg for $id exited with code $code');
        _senderErrors[id] = 'FFmpeg exited unexpectedly (code $code)';
        _senderSdps.remove(id);
        final tx = _is05?.senders[id];
        if (tx != null) {
          final interrupted = tx.active;
          if (interrupted.isSending) {
            tx.interrupted = interrupted;
            unawaited(_checkInterruptedSender(tx, interrupted));
          }
          tx.active = SenderActiveConfig(
            receiverId: tx.active.receiverId,
            masterEnable: false,
            activation: tx.active.activation,
            transportParams: tx.active.transportParams,
          );
          _nodeState?.updateSenderSubscription(id, receiverId: null, active: false);
        }
        _emit();
      },
      onStatusChanged: (_) => _emit(),
    );
    _ffmpeg[senderId] = ff;
    try {
      _senderErrors.remove(senderId);
      final sdp = await ff.start(mediaConfig);
      _senderSdps[senderId] = sdp;
    } on SenderStartException catch (e) {
      _senderErrors[senderId] = e.message;
      _ffmpeg.remove(senderId)?.stop();
      throw NmosApiException(500, e.message);
    }
  }

  Future<void> _checkInterruptedSender(
      SenderConnection tx, SenderActiveConfig interrupted) async {
    // Only keep the retry if its local address actually disappeared. Give
    // the OS a moment to report a link loss before classifying the exit.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (_shutdownFuture != null || tx.interrupted != interrupted) return;
    final current = await InterfaceInspector().inspect();
    if (_shutdownFuture != null || tx.interrupted != interrupted) return;
    if (current.any((i) => i.address == interrupted.transportParams.first.sourceIp)) {
      tx.interrupted = null;
      final resource = _nodeState?.senders[tx.id];
      if (resource != null) await _registration?.updateResource(resource);
    } else {
      await _checkNetwork();
    }
  }

  Future<void> _stopSenderProcess(String senderId) async {
    _senderErrors.remove(senderId);
    final ff = _ffmpeg.remove(senderId);
    await ff?.stop();
  }

  /// Starts a sender using its current staged/configured parameters.
  Future<void> startSender(String senderId) async {
    final is05 = _is05;
    final cfg = _senderConfigs[senderId];
    if (is05 == null || cfg == null) return;
    final tx = is05.senders[senderId];
    if (tx == null) return;
    try {
      await is05.patchSenderStaged(senderId, {
        'master_enable': true,
        'transport_params': [
          {
            'source_ip': _advertisedIp,
            'destination_ip': cfg.destinationIp,
            'source_port': cfg.sourcePort,
            'destination_port': cfg.destinationPort,
            'rtp_enabled': true,
          }
        ],
        'activation': {'mode': 'activate_immediate', 'requested_time': null},
      });
      lastError = null;
    } on NmosApiException catch (e) {
      lastError = e.message;
      logs.error('SENDER', 'Start ${cfg.label} failed: ${e.message}');
    } finally {
      _emit();
    }
  }

  Future<void> stopSender(String senderId, {bool updateIs05 = true}) async {
    if (!updateIs05) {
      await _stopSenderProcess(senderId);
      _senderSdps.remove(senderId);
      return;
    }
    final is05 = _is05;
    if (is05 == null) return;
    try {
      await is05.patchSenderStaged(senderId, {
        'master_enable': false,
        'transport_params': [
          {'rtp_enabled': false}
        ],
        'activation': {'mode': 'activate_immediate', 'requested_time': null},
      });
    } on NmosApiException catch (e) {
      logs.error('SENDER', 'Stop $senderId failed: ${e.message}');
      await _stopSenderProcess(senderId);
    } finally {
      _emit();
    }
  }

  /// Applies edited sender parameters. Restarts the sender if it was running.
  Future<void> updateSenderConfig(SenderConfig updated) async {
    final is05 = _is05;
    final state = _nodeState;
    if (is05 == null || state == null) return;
    final old = _senderConfigs[updated.id];
    if (old == null) return;
    final wasSending = is05.senders[updated.id]?.active.isSending ?? false;
    if (wasSending) {
      await stopSender(updated.id);
    }
    _senderConfigs[updated.id] = updated;
    _registerSenderResources(updated, onLoad: false);
    _persistSenderResources(updated);
    _saveSenders();
    if (wasSending) {
      await startSender(updated.id);
    }
    _emit();
  }

  void _persistSenderResources(SenderConfig cfg) {
    final state = _nodeState;
    if (state == null) return;
    state.senders[cfg.id] = state.senders[cfg.id]!.copyWith(
      transport: cfg.transportUrn,
      version: state.nextVersion(),
    );
    _registration?.updateResource(state.senders[cfg.id]!);
    final source = state.sources[cfg.sourceId];
    if (source != null) _registration?.updateResource(source);
    final flow = state.flows[cfg.flowId];
    if (flow != null) _registration?.updateResource(flow);
    final device = state.device;
    _registration?.updateResource(device);
  }

  Future<void> addSender() async {
    final state = _nodeState;
    final is05 = _is05;
    if (state == null || is05 == null) return;
    final index = _senderConfigs.length;
    final slots = _nextChannelSlot();
    final cfg = SenderConfig(
      id: _ids.newId(),
      sourceId: _ids.newId(),
      flowId: _ids.newId(),
      label: 'Sender ${String.fromCharCode(65 + (index % 26))}',
      pattern: index.isEven ? 'testsrc2' : 'testsrc',
      destinationIp: slots.$1,
      destinationPort: slots.$2,
      sourcePort: slots.$3,
      autoStart: false,
    );
    _senderConfigs[cfg.id] = cfg;
    _registerSenderResources(cfg, onLoad: true);
    _saveSenders();
    _persistSenderResources(cfg);
    await _registration?.updateResource(state.sources[cfg.sourceId]!);
    await _registration?.updateResource(state.flows[cfg.flowId]!);
    await _registration?.updateResource(state.senders[cfg.id]!);
    await _registration?.updateResource(state.device);
    _emit();
  }

  Future<void> removeSender(String senderId) async {
    final state = _nodeState;
    final is05 = _is05;
    if (state == null || is05 == null) return;
    await stopSender(senderId);
    final cfg = _senderConfigs.remove(senderId);
    is05.removeSender(senderId);
    state.removeSender(senderId);
    _saveSenders();
    if (cfg != null) {
      try {
        await _registration?.client.deleteResource(NmosResourceType.sender, cfg.id);
        await _registration?.client.deleteResource(NmosResourceType.flow, cfg.flowId);
        await _registration?.client.deleteResource(NmosResourceType.source, cfg.sourceId);
        await _registration?.updateResource(state.device);
      } on Object catch (e) {
        logs.warning('REGISTRY', 'Cleanup after sender removal failed: $e');
      }
    }
    _emit();
  }

  (String, int, int) _nextChannelSlot() {
    final usedIps = _senderConfigs.values.map((e) => e.destinationIp).toSet();
    for (var i = 1; i <= 64; i++) {
      final ip = '239.100.0.$i';
      if (!usedIps.contains(ip)) {
        final port = 5004 + 2 * (i - 1);
        return (ip, port, 16004 + 2 * _senderPortCursor++);
      }
    }
    return ('239.100.1.1', 5004, 16004 + 2 * _senderPortCursor++);
  }

  void _saveSenders() {
    final list = _senderConfigs.values.map((e) => e.toJson()).toList();
    _prefs.setString('studio.senders', jsonEncode(list));
  }

  List<SenderView> get senderViews {
    final state = _nodeState;
    final is05 = _is05;
    if (state == null || is05 == null) return [];
    final views = <SenderView>[];
    for (final cfg in _senderConfigs.values) {
      final tx = is05.senders[cfg.id];
      final active = tx?.active;
      final params = active?.transportParams.isNotEmpty == true
          ? active!.transportParams.first
          : SenderTransportParams(
              sourceIp: _advertisedIp,
              destinationIp: cfg.destinationIp,
              sourcePort: cfg.sourcePort,
              destinationPort: cfg.destinationPort,
            );
      final ff = _ffmpeg[cfg.id];
      views.add(SenderView(
        config: cfg,
        sending: active?.isSending ?? false,
        rtpEnabled: params.rtpEnabled,
        masterEnable: active?.masterEnable ?? false,
        activeParams: params,
        sdp: _senderSdps[cfg.id],
        ffmpegRunning: ff?.isRunning ?? false,
        pid: ff?.status.pid,
        error: _senderErrors[cfg.id],
      ));
    }
    return views;
  }

  // ---------------------------------------------------------------------------
  // Receiver operations
  // ---------------------------------------------------------------------------

  Future<void> _activateReceiver(String receiverId, ReceiverActiveConfig active) async {
    final engine = _mediaEngine;
    if (engine == null) return;
    if (!active.isReceiving) {
      await engine.disconnectReceiver(receiverId);
      return;
    }
    // Ensure the interface IP matches the current advertised address.
    var config = active;
    if (config.transportParams.isNotEmpty &&
        config.transportParams.first.interfaceIp == 'auto') {
      config = ReceiverActiveConfig(
        senderId: active.senderId,
        masterEnable: active.masterEnable,
        activation: active.activation,
        transportFile: active.transportFile,
        transportParams: [
          active.transportParams.first.copyWith(interfaceIp: _advertisedIp),
        ],
      );
    }
    try {
      await engine.activateReceiver(receiverId, config);
    } on Object catch (e) {
      throw NmosApiException(500, 'Failed to start local receiver: $e');
    }
    _emit();
  }

  Future<void> disconnectReceiver(String receiverId) async {
    final is05 = _is05;
    if (is05 == null) return;
    try {
      await is05.patchReceiverStaged(receiverId, {
        'master_enable': false,
        'transport_params': [
          {'rtp_enabled': false}
        ],
        'activation': {'mode': 'activate_immediate', 'requested_time': null},
      });
    } on NmosApiException catch (e) {
      logs.error('RECEIVER', 'Disconnect failed: ${e.message}');
    }
    _emit();
  }

  Future<void> addLocalReceiver() async {
    final state = _nodeState;
    final is05 = _is05;
    if (state == null || is05 == null) return;
    final count = state.receivers.length + 1;
    final id = _ids.newId();
    state.addReceiver(id: id, label: 'Studio RX $count', interfaceName: _ifaceName);
    _addReceiverConnection(id, defaultPort: 5004 + 2 * (count - 1));
    await _prefs.setInt('studio.localReceiverCount', count);
    await _registration?.updateResource(state.receivers[id]!);
    await _registration?.updateResource(state.device);
    _emit();
  }

  Future<void> removeLocalReceiver(String id) async {
    final state = _nodeState;
    final is05 = _is05;
    if (state == null || is05 == null) return;
    await _mediaEngine?.removeReceiver(id);
    is05.removeReceiver(id);
    state.removeReceiver(id);
    try {
      await _registration?.client.deleteResource(NmosResourceType.receiver, id);
      await _registration?.updateResource(state.device);
    } on Object catch (e) {
      logs.warning('REGISTRY', 'Cleanup after receiver removal failed: $e');
    }
    await _prefs.setInt('studio.localReceiverCount', state.receivers.length);
    _emit();
  }

  Future<void> renameLocalReceiver(String id, String label) async {
    final state = _nodeState;
    if (state == null) return;
    state.renameReceiver(id, label);
    final updated = state.receivers[id];
    if (updated != null) await _registration?.updateResource(updated);
    _emit();
  }

  List<ReceiverView> get receiverViews {
    final state = _nodeState;
    final is05 = _is05;
    if (state == null || is05 == null) return [];
    final views = <ReceiverView>[];
    for (final rx in state.receivers.values) {
      final conn = is05.receivers[rx.id];
      if (conn == null) continue;
      final stats = conn.active.transportParams.isNotEmpty
          ? _statsForReceiver(rx.id)
          : null;
      views.add(ReceiverView(
        receiver: rx,
        active: conn.active,
        staged: conn.staged,
        playback: _mediaEngine?.snapshotFor(rx.id) ?? PlaybackSnapshot.idle,
        stats: stats,
        constraintsInterfaceIps: [...conn.allowedInterfaceIps],
      ));
    }
    return views;
  }

  RtpStatisticsSnapshot? _statsForReceiver(String receiverId) {
    final engine = _mediaEngine;
    if (engine == null) return null;
    return engine.statsForReceiver(receiverId);
  }

  // ---------------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------------

  Future<void> setRegistryMode(String mode, {String? manualUrl}) async {
    _networkEpoch++;
    _registryMode = mode;
    if (mode == 'manual') await _stopPortable();
    await _prefs.setString('studio.registryMode', mode);
    if (manualUrl != null) {
      _manualRegistryUrl = manualUrl.trim();
      await _prefs.setString('studio.manualRegistryUrl', _manualRegistryUrl);
    }
    _registration?.invalidate();
    await _registryTick();
    _emit();
  }

  Future<void> setThemeMode(String mode) async {
    _themeMode = mode;
    await _prefs.setString('studio.themeMode', mode);
    _emit();
  }

  Future<void> setAutoStartSenders(bool value) async {
    _autoStartSenders = value;
    await _prefs.setBool('studio.autoStartSenders', value);
    _emit();
  }

  Future<void> setHttpPort(int port) async {
    if (port < 1024 || port > 65535) {
      lastError = 'Port must be between 1024 and 65535';
      _emit();
      return;
    }
    _httpPort = port;
    await _prefs.setInt('studio.httpPort', port);
    logs.info('HTTP', 'HTTP port changed to $port; restarting services');
    _emit();
  }

  // ---------------------------------------------------------------------------
  // Routing Matrix (Registry Query + IS-05 PATCH)
  // ---------------------------------------------------------------------------

  Future<void> _autoRefreshDirectory() async {
    final reg = _registration;
    if (reg == null || reg.state != RegistrationState.registered) return;
    if (_refreshingDirectory) return;
    await refreshDirectory();
  }

  Future<void> refreshDirectory() async {
    if (_refreshingDirectory) return;
    _refreshingDirectory = true;
    try {
      await _refreshDirectoryImpl();
    } finally {
      _refreshingDirectory = false;
    }
  }

  Future<void> _refreshDirectoryImpl() async {
    final reg = _registration;
    if (reg == null || reg.state != RegistrationState.registered) {
      routingError = 'Registry not connected';
      _emit();
      return;
    }
    try {
      final sendersRaw = await reg.client.queryGet('/senders') as List? ?? [];
      final receiversRaw = await reg.client.queryGet('/receivers') as List? ?? [];
      final devicesRaw = await reg.client.queryGet('/devices') as List? ?? [];
      final deviceMap = <String, Map<String, dynamic>>{};
      for (final d in devicesRaw) {
        final m = (d as Map).cast<String, dynamic>();
        deviceMap[m['id'].toString()] = m;
      }
      final senders = <RemoteSender>[];
      for (final s in sendersRaw) {
        final m = (s as Map).cast<String, dynamic>();
        final device = deviceMap[m['device_id']?.toString()] ?? {};
        senders.add(RemoteSender(
          id: m['id'].toString(),
          label: m['label']?.toString() ?? m['id'].toString(),
          nodeId: device['node_id']?.toString() ?? '',
          deviceId: m['device_id']?.toString() ?? '',
          manifestHref: m['manifest_href']?.toString(),
          transport: m['transport']?.toString() ?? '',
        )..raw = m);
      }
      final receivers = <RemoteReceiver>[];
      for (final r in receiversRaw) {
        final m = (r as Map).cast<String, dynamic>();
        final device = deviceMap[m['device_id']?.toString()] ?? {};
        final sub = (m['subscription'] as Map?)?.cast<String, dynamic>();
        receivers.add(RemoteReceiver(
          id: m['id'].toString(),
          label: m['label']?.toString() ?? m['id'].toString(),
          nodeId: device['node_id']?.toString() ?? '',
          deviceId: m['device_id']?.toString() ?? '',
          transport: m['transport']?.toString() ?? '',
          active: sub?['active'] as bool? ?? false,
          senderId: sub?['sender_id']?.toString(),
        )..raw = m);
      }
      senders.sort((a, b) => a.label.compareTo(b.label));
      receivers.sort((a, b) => a.label.compareTo(b.label));
      remoteSenders = senders;
      remoteReceivers = receivers;
      routingError = null;
      logs.info('ROUTING', 'Directory: ${senders.length} senders, ${receivers.length} receivers');
    } on Object catch (e) {
      routingError = 'Failed to query Registry: $e';
      logs.warning('ROUTING', routingError!);
    }
    _emit();
  }

  /// Connects [receiver] to [sender] by PATCHing the receiver's own connection
  /// API (fetching SDP from the sender's transportfile and constraints from the
  /// receiver node).
  Future<void> connectRemote({
    required RemoteReceiver receiver,
    required RemoteSender sender,
  }) async {
    final reg = _registration;
    if (reg == null) return;
    if (receiver.id == sender.id) return;
    try {
      // Local receiver fast-path: use the embedded Connection API directly.
      final localConn = _is05?.receivers[receiver.id];
      if (localConn != null && sender.manifestHref != null) {
        final sdp = await fetchTransportFile(sender.manifestHref!);
        final info = SdpStreamInfo.fromSdp(sdp);
        // Do not override multicast_ip/source_ip to null: explicit
        // transport_params win over SDP in IS-05, which would turn a
        // multicast route into a unicast subscription.
        final body = buildReceiverConnectRequest(
          senderId: sender.id,
          sdp: sdp,
          interfaceIp: _advertisedIp,
          destinationPort: info.port,
          multicastIp: info.isMulticast ? info.connectionAddress : null,
          sourceIp: info.sourceFilterAddress,
          rtpEnabled: true,
        );
        await _is05!.patchReceiverStaged(receiver.id, body);
        _routingStatus = 'Connected ${receiver.label} -> ${sender.label}';
        await refreshDirectory();
        _emit();
        return;
      }

      // Remote receiver: discover its Connection API from its Device control or
      // Node endpoint in the Registry.
      final controlBase = await _resolveConnectionBase(receiver);
      if (controlBase == null) {
        throw 'Cannot resolve Connection API for receiver ${receiver.label}';
      }
      final constraints =
          await _getJson('$controlBase/single/receivers/${receiver.id}/constraints/');
      final allowedIps = <String>[];
      if (constraints is List && constraints.isNotEmpty) {
        final leg = (constraints.first as Map).cast<String, dynamic>();
        final iface = (leg['interface_ip'] as Map?)?.cast<String, dynamic>();
        final enumList = (iface?['enum'] as List?) ?? const [];
        for (final v in enumList) {
          if (v is String && v != 'auto') allowedIps.add(v);
        }
      }
      if (sender.manifestHref == null) {
        throw 'Sender ${sender.label} has no transportfile/manifest_href';
      }
      final sdp = await fetchTransportFile(sender.manifestHref!);
      final info = SdpStreamInfo.fromSdp(sdp);
      String interfaceIp = 'auto';
      if (!info.isMulticast) {
        // Unicast must use a concrete local address on the receiver node.
        interfaceIp = allowedIps.isNotEmpty ? allowedIps.first : 'auto';
      } else if (allowedIps.isNotEmpty) {
        interfaceIp = allowedIps.first;
      }
      final body = buildReceiverConnectRequest(
        senderId: sender.id,
        sdp: sdp,
        interfaceIp: interfaceIp,
        destinationPort: info.port,
        multicastIp: info.isMulticast ? info.connectionAddress : null,
        sourceIp: info.sourceFilterAddress,
        rtpEnabled: true,
      );
      await _patchJson(
        '$controlBase/single/receivers/${receiver.id}/staged/',
        body,
      );
      _routingStatus = 'Connected ${receiver.label} -> ${sender.label}';
      logs.info('ROUTING', _routingStatus!);
      await refreshDirectory();
    } on Object catch (e) {
      _routingStatus = 'Connect failed: $e';
      logs.error('ROUTING', _routingStatus!);
    }
    _emit();
  }

  Future<void> disconnectRemote(RemoteReceiver receiver) async {
    try {
      final localConn = _is05?.receivers[receiver.id];
      if (localConn != null) {
        await disconnectReceiver(receiver.id);
        await refreshDirectory();
        return;
      }
      final controlBase = await _resolveConnectionBase(receiver);
      if (controlBase == null) throw 'Cannot resolve Connection API';
      await _patchJson('$controlBase/single/receivers/${receiver.id}/staged/', {
        'master_enable': false,
        'activation': {'mode': 'activate_immediate', 'requested_time': null},
      });
      _routingStatus = 'Disconnected ${receiver.label}';
      await refreshDirectory();
    } on Object catch (e) {
      _routingStatus = 'Disconnect failed: $e';
      logs.error('ROUTING', _routingStatus!);
    }
    _emit();
  }

  Future<String?> _resolveConnectionBase(RemoteReceiver receiver) async {
    final reg = _registration;
    if (reg == null) return null;
    // Prefer Device control endpoint.
    try {
      final deviceRaw =
          await reg.client.queryGet('/devices/${receiver.deviceId}');
      final device = (deviceRaw as Map?)?.cast<String, dynamic>();
      final controls = (device?['controls'] as List?) ?? const [];
      for (final c in controls) {
        final m = (c as Map).cast<String, dynamic>();
        final type = m['type']?.toString() ?? '';
        if (type.startsWith('urn:x-nmos:control:sr-ctrl')) {
          var href = m['href']?.toString();
          if (href != null) {
            if (href.endsWith('/')) href = href.substring(0, href.length - 1);
            return href;
          }
        }
      }
    } on Object {
      // fall through to node endpoint
    }
    // Fallback: node API endpoint.
    try {
      final nodeRaw = await reg.client.queryGet('/nodes/${receiver.nodeId}');
      final node = (nodeRaw as Map?)?.cast<String, dynamic>();
      final endpoints = (node?['api']?['endpoints'] as List?) ?? const [];
      if (endpoints.isNotEmpty) {
        final ep = (endpoints.first as Map).cast<String, dynamic>();
        final protocol = ep['protocol']?.toString() ?? 'http';
        final host = ep['host']?.toString();
        final port = ep['port'];
        return '$protocol://$host:$port/x-nmos/connection/$kIs05Version';
      }
    } on Object {
      // ignore
    }
    return null;
  }

  Future<Object?> _getJson(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 3));
      request.headers.set('Accept', 'application/json');
      final response = await request.close().timeout(const Duration(seconds: 3));
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        throw 'GET $url -> HTTP ${response.statusCode}';
      }
      return jsonDecode(text);
    } finally {
      client.close(force: true);
    }
  }

  Future<Object?> _patchJson(String url, Map<String, dynamic> body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.patchUrl(Uri.parse(url)).timeout(const Duration(seconds: 3));
      request.headers.contentType = ContentType.json;
      request.headers.set('Accept', 'application/json');
      request.write(jsonEncode(body));
      final response = await request.close().timeout(const Duration(seconds: 3));
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        var msg = text;
        try {
          final decoded = jsonDecode(text);
          if (decoded is Map && decoded['error'] != null) msg = decoded['error'].toString();
        } on Object {
          // keep raw
        }
        throw 'PATCH $url -> HTTP ${response.statusCode}: $msg';
      }
      logs.debug('IS-05', 'PATCH $url ${jsonEncode(body)} -> 200');
      return text.isEmpty ? null : jsonDecode(text);
    } finally {
      client.close(force: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Diagnostics
  // ---------------------------------------------------------------------------

  Future<DiscoveryResult> runMdnsDiagnostic() async {
    final result = await MdnRegistryDiscovery(log: logs)
        .discover(
          duration: const Duration(seconds: 4),
          preferInterfaceIp: _advertisedIp,
        );
    lastDiscovery = result;
    _emit();
    return result;
  }

  Future<String> runRegistryTest(String url) async {
    final diag = await testRegistry(url);
    logs.info('DIAG', 'Registry test ${diag.url}: reachable=${diag.reachable} status=${diag.statusCode} error=${diag.error ?? '-'}');
    return diag.reachable
        ? 'Reachable (HTTP ${diag.statusCode}) at ${diag.url}'
        : 'Unreachable: ${diag.error ?? 'HTTP ${diag.statusCode}'}';
  }

  Future<String> runNodeApiTest() async {
    if (nodeApiBase.isEmpty) return 'Node API not started';
    final diag = await testNodeApi(nodeApiBase);
    logs.info('DIAG', 'Node API test ${diag.url}: reachable=${diag.reachable} status=${diag.statusCode}');
    return diag.reachable
        ? 'Node API OK (HTTP ${diag.statusCode}) at ${diag.url}'
        : 'Node API failed: ${diag.error ?? 'HTTP ${diag.statusCode}'}';
  }

  Future<String> runMulticastTest() async {
    final result = await testMulticastLoopback(
      group: _senderConfigs.values.isEmpty ? '239.100.0.1' : _senderConfigs.values.first.destinationIp,
      port: 5504,
      interfaceIp: _advertisedIp,
    );
    final text = result.describe();
    logs.info('DIAG', text);
    return text;
  }

  /// Exports logs and network state to a text file in the app documents dir.
  Future<File> exportDiagnostics() async {
    final dir = await getApplicationDocumentsDirectory();
    final outDir = Directory('${dir.path}${Platform.pathSeparator}nmos-av-lab');
    await outDir.create(recursive: true);
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
    final file = File('${outDir.path}${Platform.pathSeparator}studio-diagnostics-$stamp.txt');
    final buffer = StringBuffer();
    buffer.writeln('NMOS AV Lab Studio Diagnostics');
    buffer.writeln('Generated: ${DateTime.now().toIso8601String()}');
    buffer.writeln('Advertised IP: $_advertisedIp (interface $_ifaceName)');
    buffer.writeln('HTTP port: $_httpPort');
    buffer.writeln('Node API: $nodeApiBase');
    buffer.writeln('Connection API: $connectionApiBase');
    buffer.writeln('Registry mode: $_registryMode');
    buffer.writeln('Registry URL: $_registryUrl');
    buffer.writeln('Registration state: ${registrationState.name}');
    buffer.writeln('FFmpeg: ${_ffmpegVersion ?? 'not found'}');
    buffer.writeln('');
    buffer.writeln('Interfaces:');
    for (final i in interfaces) {
      buffer.writeln('  ${i.interfaceName} ${i.address}');
    }
    buffer.writeln('');
    buffer.writeln('mDNS candidates:');
    for (final c in lastDiscovery?.candidates ?? const <RegistryCandidate>[]) {
      buffer.writeln('  ${c.instanceName} -> ${c.hostTarget}:${c.port} A=${c.addresses.join(',')} reachable=${c.reachable} url=${c.selectedUrl}');
    }
    buffer.writeln('');
    buffer.writeln('Senders:');
    for (final v in senderViews) {
      buffer.writeln('  ${v.config.label} id=${v.config.id} sending=${v.sending} channel=${v.channelLabel} source=$_advertisedIp');
      if (v.sdp != null) buffer.writeln('  SDP:\n${v.sdp!.split('\n').map((l) => '    $l').join('\n')}');
    }
    buffer.writeln('');
    buffer.writeln('Receivers:');
    for (final v in receiverViews) {
      buffer.writeln('  ${v.receiver.label} id=${v.receiver.id} active=${v.activeEnabled} master=${v.active.masterEnable} playback=${v.playback.status.name}');
      buffer.writeln('    active=${jsonEncode(v.active.toJson())}');
    }
    buffer.writeln('');
    buffer.writeln('Logs:');
    buffer.writeln(logs.exportText());
    await file.writeAsString(buffer.toString());
    logs.info('DIAG', 'Diagnostics exported: ${file.path}');
    return file;
  }

  Future<void>? _shutdownFuture;
  Future<void> shutdown() => _shutdownFuture ??= _shutdown();

  Future<void> _shutdown() async {
    _networkEpoch++;
    _registryLoop?.cancel();
    _networkMonitor?.cancel();
    _directoryTimer?.cancel();
    await _connectivitySub?.cancel();
    for (final cfg in _senderConfigs.values) {
      await _stopSenderProcess(cfg.id);
    }
    await _registration?.shutdown();
    _registration?.client.close();
    await _stopPortable();
    await _mediaEngine?.dispose();
    await _httpServer?.stop();
    await logs.dispose();
    await _uiEvents.close();
  }

  @override
  void dispose() {
    unawaited(shutdown());
    super.dispose();
  }
}

extension on SenderActiveConfig {
  SenderActiveConfig copyWithEmpty(SenderTransportParams params) => SenderActiveConfig(
        masterEnable: masterEnable,
        transportParams: [params],
      );

}

// Resolve against studio.exe even when launched from a shortcut with another
// working directory. A damaged portable bundle must never run a PATH fallback.
String resolveStudioFfmpeg({Directory? windowsDirectory}) {
  if (windowsDirectory == null && !Platform.isWindows) return 'ffmpeg';
  final dir = windowsDirectory ?? File(Platform.resolvedExecutable).parent;
  final bundled = File.fromUri(dir.uri.resolve('ffmpeg.exe'));
  if (bundled.existsSync() ||
      File.fromUri(dir.uri.resolve('studio.portable')).existsSync()) {
    return bundled.absolute.path;
  }
  return 'ffmpeg';
}
