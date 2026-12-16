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
import 'package:nmos_platform/nmos_platform.dart';

import 'prefs_store.dart';

class ReceiverInfo {
  ReceiverInfo({
    required this.id,
    required this.label,
    required this.active,
    required this.staged,
    required this.playback,
    this.stats,
    this.constraintsInterfaceIps = const [],
  });

  final String id;
  String label;
  final ReceiverActiveConfig active;
  final ReceiverStagedConfig staged;
  final PlaybackSnapshot playback;
  final RtpStatisticsSnapshot? stats;
  final List<String> constraintsInterfaceIps;

  bool get activeEnabled => active.isReceiving;

  String get activeTransportSummary {
    if (active.transportParams.isEmpty) return '-';
    final p = active.transportParams.first;
    final dst = p.multicastIp ?? 'unicast';
    return 'iface ${p.interfaceIp} | dst $dst:${p.destinationPort} | rtp ${p.rtpEnabled}';
  }
}

class DisplayController extends ChangeNotifier {
  bool _initialized = false;
  bool get initialized => _initialized;

  final MemoryLogStore logs = MemoryLogStore(maxEntries: 2500);
  late SharedPreferences _prefs;
  late PrefsIdentityStore _identity;
  late PersistentIdentity _ids;

  // Settings
  int _httpPort = 8889;
  String _registryMode = 'auto';
  String _manualRegistryUrl = '';
  String _themeMode = 'dark';
  String _locale = 'en';
  int _viewCount = 2; // 1 | 2 | 4
  int _defaultReceiverCount = 2;
  int _signalTimeoutMs = 2000;
  bool _autoReconnect = true;
  bool _fullscreenReceiver = false;
  String? _focusedReceiverId;

  int get httpPort => _httpPort;
  String get registryMode => _registryMode;
  String get manualRegistryUrl => _manualRegistryUrl;
  String get themeMode => _themeMode;
  String get locale => _locale;
  int get viewCount => _viewCount;
  int get defaultReceiverCount => _defaultReceiverCount;
  int get signalTimeoutMs => _signalTimeoutMs;
  bool get autoReconnect => _autoReconnect;
  bool get fullscreenReceiver => _fullscreenReceiver;
  String? get focusedReceiverId => _focusedReceiverId;

  // Runtime
  NmosNodeState? _nodeState;
  Is05Server? _is05;
  NmosHttpServer? _httpServer;
  MediaEngine? _mediaEngine;
  RegistrationManager? _registration;
  Timer? _registryLoop;
  Timer? _reconnectLoop;
  Timer? _networkMonitor;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  StreamSubscription<Map<String, PlaybackSnapshot>>? _playbackSub;

  NmosNodeState? get nodeState => _nodeState;
  Is05Server? get is05 => _is05;
  NmosHttpServer? get httpServer => _httpServer;
  MediaEngine? get mediaEngine => _mediaEngine;
  RegistrationManager? get registration => _registration;

  String _advertisedIp = '';
  String get advertisedIp => _advertisedIp;
  String _ifaceName = 'wlan0';
  String get ifaceName => _ifaceName;
  String _registryUrl = '';
  String get registryUrl => _registryUrl;
  String _nodeApiBase = '';
  String _connectionApiBase = '';
  String get nodeApiBase => _nodeApiBase;
  String get connectionApiBase => _connectionApiBase;
  String get nodeLabel => _nodeState?.node.label ?? 'NMOS Display';
  String get nodeId => _nodeState?.node.id ?? '-';

  RegistrationState get registrationState =>
      _registration?.state ?? RegistrationState.idle;

  String get registryStateLabel => switch (registrationState) {
        RegistrationState.registered => 'Registry connected',
        RegistrationState.registering => 'Registering...',
        RegistrationState.reconnecting => 'Reconnecting...',
        RegistrationState.rejected => 'Registry rejected resources',
        RegistrationState.idle => 'Discovery pending...',
      };

  List<InterfaceAddress> interfaces = [];
  DiscoveryResult? lastDiscovery;
  String? lastError;
  bool multicastLockHeld = false;
  bool keepScreenOn = false;
  bool _busyDiscovering = false;
  int _reconnectAttempts = 0;
  DateTime? _lastReconnectAt;

  final StreamController<void> _uiEvents = StreamController<void>.broadcast();
  Stream<void> get uiEvents => _uiEvents.stream;

  void _emit() {
    if (!_uiEvents.isClosed) _uiEvents.add(null);
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Init
  // ---------------------------------------------------------------------------

  Future<void> init() async {
    if (_initialized) return;
    _prefs = await SharedPreferences.getInstance();
    _identity = PrefsIdentityStore(_prefs);
    _ids = PersistentIdentity(_identity, namespace: 'display');
    _loadSettings();

    await _acquireAndroidLocks();
    await refreshInterfaces();
    final candidate = preferredInterface(interfaces, savedIp: _advertisedIp);
    if (candidate == null) {
      logs.error('NET', 'No usable IPv4 interface found');
      lastError = 'No usable Wi-Fi or Ethernet IPv4 interface found';
      _initialized = true;
      _emit();
      return;
    }
    _advertisedIp = candidate.address;
    _ifaceName = candidate.interfaceName;
    await _setupNode();
    _initialized = true;
    _startServices();
    _emit();
  }

  Future<void> _acquireAndroidLocks() async {
    try {
      multicastLockHeld = await NmosPlatform.setMulticastLock(true);
      keepScreenOn = await NmosPlatform.setKeepScreenOn(true);
      logs.info(
        'PLATFORM',
        'Android MulticastLock=${multicastLockHeld ? 'held' : 'unavailable'} '
            'keepScreenOn=$keepScreenOn',
      );
    } on Object catch (e) {
      logs.warning('PLATFORM', 'Platform bridge unavailable: $e');
    }
  }

  Future<void> releaseAndroidLocks() async {
    try {
      await NmosPlatform.setMulticastLock(false);
      multicastLockHeld = false;
      await NmosPlatform.setKeepScreenOn(false);
      keepScreenOn = false;
      logs.info('PLATFORM', 'Released MulticastLock and keep-screen-on');
    } on Object catch (e) {
      logs.warning('PLATFORM', 'Failed to release platform locks: $e');
    }
  }

  void _loadSettings() {
    _httpPort = _prefs.getInt('display.httpPort') ?? 8889;
    _registryMode = _prefs.getString('display.registryMode') ?? 'auto';
    _manualRegistryUrl = _prefs.getString('display.manualRegistryUrl') ?? '';
    _themeMode = _prefs.getString('display.themeMode') ?? 'dark';
    _locale = _prefs.getString('display.locale') ?? 'en';
    _viewCount = _prefs.getInt('display.viewCount') ?? 2;
    if (![1, 2, 4].contains(_viewCount)) _viewCount = 2;
    _defaultReceiverCount = _prefs.getInt('display.defaultReceiverCount') ?? 2;
    if (_defaultReceiverCount < 1) _defaultReceiverCount = 1;
    if (_defaultReceiverCount > 8) _defaultReceiverCount = 8;
    _signalTimeoutMs = _prefs.getInt('display.signalTimeoutMs') ?? 2000;
    _autoReconnect = _prefs.getBool('display.autoReconnect') ?? true;
    final ip = _prefs.getString('display.interfaceIp');
    if (ip != null && ip.isNotEmpty) _advertisedIp = ip;
    final name = _prefs.getString('display.ifaceName');
    if (name != null && name.isNotEmpty) _ifaceName = name;
  }

  Future<void> refreshInterfaces() async {
    interfaces = await InterfaceInspector().inspect();
  }

  String _syntheticMac(String uuid) {
    final hex = uuid.replaceAll('-', '').padRight(12, '0');
    final chars = <String>['02'];
    for (var i = 2; i < 12; i += 2) {
      chars.add(hex.substring(i, i + 2));
    }
    return chars.join('-').toLowerCase();
  }

  Future<void> _setupNode() async {
    final nodeId = _ids.getOrCreate('node');
    final deviceId = _ids.getOrCreate('device');
    final clock = TaiVersionClock();
    final base = 'http://$_advertisedIp:$_httpPort';
    _nodeApiBase = '$base/x-nmos/node/$kIs04Version/';
    _connectionApiBase = '$base/x-nmos/connection/$kIs05Version/';

    final node = NmosNode(
      id: nodeId,
      version: clock.next(),
      label: 'Android Display Node',
      description: 'NMOS AV Lab Display video node',
      href: '$base/',
      hostname: _advertisedIp,
      api: NodeApi(
        versions: const [kIs04Version],
        endpoints: [NodeApiEndpoint(host: _advertisedIp, port: _httpPort)],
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
      label: 'Android RTP Display',
      description: 'Display receivers for H.264 RTP video',
      nodeId: nodeId,
      controls: [
        DeviceControl(
          href: '$base/x-nmos/connection/$kIs05Version/',
          type: controlTypeSrCtrl,
        ),
      ],
    );
    final state = NmosNodeState(node: node, device: device, clock: clock);
    _nodeState = state;

    final is05 = Is05Server(
      nodeState: state,
      nodeId: () => state.node.id,
      onResourceUpdated: (resource) async {
        await _registration?.updateResource(resource);
      },
      log: (message) => logs.info('IS-05', message),
    );
    _is05 = is05;

    // Restore receiver count/labels; default two Receivers (matches V2 demo).
    final savedCount = _prefs.getInt('display.receiverCount');
    final count = savedCount ?? _defaultReceiverCount;
    for (var i = 1; i <= count; i++) {
      final id = _ids.getOrCreate('rx.$i');
      final label = _prefs.getString('display.rxLabel.$i') ?? 'Display $i';
      state.addReceiver(id: id, label: label, interfaceName: _ifaceName);
      _addReceiverConnection(id, defaultPort: 5004 + 2 * (i - 1));
    }
    if (_focusedReceiverId == null && state.receivers.isNotEmpty) {
      _focusedReceiverId = state.receivers.keys.first;
    }

    is05.updateLocalInterfaceIp(_advertisedIp, [_advertisedIp]);

    final workDir = await _workDirectory();
    final engine = MediaEngine(
      workDirectory: Directory('${workDir.path}${Platform.pathSeparator}players'),
      log: logs,
      signalTimeout: Duration(milliseconds: _signalTimeoutMs),
    );
    _mediaEngine = engine;
    _playbackSub = engine.playbackStates.listen((_) => _emit());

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
        state.updateEndpoint(
          host: _advertisedIp,
          port: _httpPort,
          interfaces: state.node.interfaces,
        );
        _nodeApiBase = 'http://$_advertisedIp:$_httpPort/x-nmos/node/$kIs04Version/';
        _connectionApiBase =
            'http://$_advertisedIp:$_httpPort/x-nmos/connection/$kIs05Version/';
      }
      logs.info('HTTP', 'Node API: $_nodeApiBase');
      logs.info('HTTP', 'Connection API: $_connectionApiBase');
    } on Object catch (e) {
      logs.error('HTTP', 'Failed to start HTTP server: $e');
      lastError = 'HTTP server failed: $e';
    }
  }

  void _addReceiverConnection(String id, {required int defaultPort}) {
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

  Future<Directory> _workDirectory() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}media');
    await dir.create(recursive: true);
    return dir;
  }

  // ---------------------------------------------------------------------------
  // Services
  // ---------------------------------------------------------------------------

  void _startServices() {
    _registryLoop = Timer.periodic(const Duration(seconds: 5), (_) => _registryTick());
    unawaited(_registryTick());

    if (_autoReconnect) {
      _reconnectLoop = Timer.periodic(
        const Duration(seconds: 4),
        (_) => _autoReconnectTick(),
      );
    }
    _networkMonitor = Timer.periodic(const Duration(seconds: 8), (_) => _checkNetwork());
    try {
      _connectivitySub = Connectivity().onConnectivityChanged.listen((_) => _checkNetwork());
    } on Object {
      // connectivity_plus may be unavailable on this platform build.
    }
  }

  int _networkEpoch = 0;
  bool _switching = false;
  bool _waitingForNetwork = false;

  Future<void> _registryTick() async {
    if (_busyDiscovering || _switching || _waitingForNetwork) return;
    final epoch = _networkEpoch;
    if (_registration?.state == RegistrationState.registered) return;
    _busyDiscovering = true;
    try {
      String? url;
      if (_registryMode == 'manual' && _manualRegistryUrl.trim().isNotEmpty) {
        url = RegistryClient.normalizeRegistrationUrl(_manualRegistryUrl);
      } else {
        final result = await MdnRegistryDiscovery(log: logs)
            .discover(
              duration: const Duration(seconds: 3),
              preferInterfaceIp: _advertisedIp,
            );
        if (epoch != _networkEpoch) return;
        lastDiscovery = result;
        url = result.selectedUrl;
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
          onStateChanged: (_) => _emit(),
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
      _emit();
    }
  }

  bool _busyNetworkCheck = false;

  void _detachRegistry() {
    _networkEpoch++;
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
          previousName: _ifaceName);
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
    final match = interfaces.where((i) => i.address == ip).toList();
    if (match.isEmpty) {
      lastError = 'Interface $ip not available';
      _emit();
      return;
    }
    if (_switching) return;
    _switching = true;
    _detachRegistry();
    try {
      final engine = _mediaEngine;
      if (engine != null) {
        for (final rx in _nodeState!.receivers.keys.toList()) {
          await engine.disconnectReceiver(rx);
        }
      }
      _advertisedIp = ip;
      _ifaceName = match.first.interfaceName;
      if (persist) {
        await _prefs.setString('display.interfaceIp', ip);
        await _prefs.setString('display.ifaceName', _ifaceName);
      }
      final state = _nodeState!;
      state.updateEndpoint(
        host: _advertisedIp,
        port: _httpPort,
        interfaces: [
          NodeInterface(
            name: _ifaceName,
            chassisId: _syntheticMac(state.node.id),
            portId: _syntheticMac(state.device.id),
          ),
        ],
      );
      await _is05!.rebindMedia(_advertisedIp);
      _nodeApiBase = 'http://$_advertisedIp:$_httpPort/x-nmos/node/$kIs04Version/';
      _connectionApiBase =
          'http://$_advertisedIp:$_httpPort/x-nmos/connection/$kIs05Version/';
      logs.info('NET', 'Advertised address changed to $_advertisedIp ($_ifaceName); re-registering');
      _waitingForNetwork = false;
    } finally {
      _switching = false;
      _emit();
    }
    await _registryTick();
  }

  // ---------------------------------------------------------------------------
  // Media / receivers
  // ---------------------------------------------------------------------------

  Future<void> _activateReceiver(String receiverId, ReceiverActiveConfig active) async {
    final engine = _mediaEngine;
    if (engine == null) return;
    if (!active.isReceiving) {
      await engine.disconnectReceiver(receiverId);
      _reconnectAttempts = 0;
      return;
    }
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
      _reconnectAttempts = 0;
    } on Object catch (e) {
      throw NmosApiException(500, 'Failed to start local receiver: $e');
    }
    _emit();
  }

  /// Periodically re-applies active receiver configurations when playback has
  /// entered the error state (e.g. libmpv failed to open the local stream).
  ///
  /// NO SIGNAL is a normal state when the Sender stops sending; it must NOT
  /// trigger re-activation, otherwise the Receiver loops on disconnect /
  /// re-subscribe / reopen and drops incoming RTP. Recovery from NO SIGNAL is
  /// handled by the media watchdog as soon as RTP packets arrive again.
  void _autoReconnectTick() {
    if (!_autoReconnect || _switching || _waitingForNetwork) return;
    final engine = _mediaEngine;
    final is05 = _is05;
    if (engine == null || is05 == null) return;
    final now = DateTime.now();
    if (_lastReconnectAt != null &&
        now.difference(_lastReconnectAt!) < const Duration(seconds: 15)) {
      return;
    }
    for (final entry in is05.receivers.entries) {
      final conn = entry.value;
      if (!conn.active.isReceiving) continue;
      final status = engine.snapshotFor(entry.key).status;
      if (status == PlaybackStatus.error) {
        _lastReconnectAt = now;
        _reconnectAttempts++;
        logs.info('RECONNECT', 'Re-applying receiver ${entry.key} (attempt $_reconnectAttempts, state ${status.name})');
        unawaited(engine.activateReceiver(entry.key, conn.active).then((_) {
          _emit();
        }).catchError((Object e) {
          logs.warning('RECONNECT', 'Reconnect failed for ${entry.key}: $e');
        }));
        break;
      }
    }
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

  Future<void> addReceiver() async {
    final state = _nodeState;
    final is05 = _is05;
    if (state == null || is05 == null) return;
    final count = state.receivers.length + 1;
    final id = _ids.newId();
    final label = 'Display $count';
    state.addReceiver(id: id, label: label, interfaceName: _ifaceName);
    _addReceiverConnection(id, defaultPort: 5004 + 2 * (count - 1));
    await _prefs.setInt('display.receiverCount', count);
    await _prefs.setString('display.rxLabel.$count', label);
    await _registration?.updateResource(state.receivers[id]!);
    await _registration?.updateResource(state.device);
    _emit();
  }

  Future<void> removeReceiver(String id) async {
    final state = _nodeState;
    final is05 = _is05;
    if (state == null || is05 == null) return;
    if (state.receivers.length <= 1) {
      lastError = 'At least one Receiver is required';
      _emit();
      return;
    }
    await _mediaEngine?.removeReceiver(id);
    is05.removeReceiver(id);
    state.removeReceiver(id);
    try {
      await _registration?.client.deleteResource(NmosResourceType.receiver, id);
      await _registration?.updateResource(state.device);
    } on Object catch (e) {
      logs.warning('REGISTRY', 'Cleanup after receiver removal failed: $e');
    }
    await _prefs.setInt('display.receiverCount', state.receivers.length);
    if (_focusedReceiverId == id) {
      _focusedReceiverId = state.receivers.isEmpty ? null : state.receivers.keys.first;
    }
    _emit();
  }

  Future<void> renameReceiver(String id, String label) async {
    final state = _nodeState;
    if (state == null) return;
    state.renameReceiver(id, label);
    final updated = state.receivers[id];
    if (updated != null) await _registration?.updateResource(updated);
    final entries = state.receivers.keys.toList();
    final index = entries.indexOf(id) + 1;
    if (index > 0) await _prefs.setString('display.rxLabel.$index', label);
    _emit();
  }

  List<ReceiverInfo> get receiverInfos {
    final state = _nodeState;
    final is05 = _is05;
    if (state == null || is05 == null) return [];
    final views = <ReceiverInfo>[];
    for (final rx in state.receivers.values) {
      final conn = is05.receivers[rx.id];
      if (conn == null) continue;
      views.add(ReceiverInfo(
        id: rx.id,
        label: rx.label,
        active: conn.active,
        staged: conn.staged,
        playback: _mediaEngine?.snapshotFor(rx.id) ?? PlaybackSnapshot.idle,
        stats: _mediaEngine?.statsForReceiver(rx.id),
        constraintsInterfaceIps: [...conn.allowedInterfaceIps],
      ));
    }
    return views;
  }

  /// Receivers shown on the Displays page according to the chosen 1/2/4 layout.
  List<ReceiverInfo> get displayReceivers {
    final all = receiverInfos;
    if (all.length <= _viewCount) return all;
    return all.sublist(0, _viewCount);
  }

  // ---------------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------------

  Future<void> setViewCount(int count) async {
    if (![1, 2, 4].contains(count)) return;
    _viewCount = count;
    await _prefs.setInt('display.viewCount', count);
    _emit();
  }

  Future<void> setFullscreenReceiver(String? id) async {
    _fullscreenReceiver = id != null;
    _focusedReceiverId = id ?? _focusedReceiverId;
    _emit();
  }

  Future<void> setFocusedReceiver(String id) async {
    _focusedReceiverId = id;
    _emit();
  }

  Future<void> setThemeMode(String mode) async {
    _themeMode = mode;
    await _prefs.setString('display.themeMode', mode);
    _emit();
  }

  Future<void> setLocale(String locale) async {
    _locale = locale;
    await _prefs.setString('display.locale', locale);
    _emit();
  }

  Future<void> setDefaultReceiverCount(int count) async {
    if (count < 1 || count > 8) return;
    _defaultReceiverCount = count;
    await _prefs.setInt('display.defaultReceiverCount', count);
    _emit();
  }

  Future<void> setRegistryMode(String mode, {String? manualUrl}) async {
    _registryMode = mode;
    await _prefs.setString('display.registryMode', mode);
    if (manualUrl != null) {
      _manualRegistryUrl = manualUrl.trim();
      await _prefs.setString('display.manualRegistryUrl', _manualRegistryUrl);
    }
    _registration?.invalidate();
    await _registryTick();
    _emit();
  }

  Future<void> setSignalTimeoutMs(int ms) async {
    if (ms < 500) ms = 500;
    if (ms > 10000) ms = 10000;
    _signalTimeoutMs = ms;
    await _prefs.setInt('display.signalTimeoutMs', ms);
    _emit();
  }

  Future<void> setAutoReconnect(bool enabled) async {
    _autoReconnect = enabled;
    await _prefs.setBool('display.autoReconnect', enabled);
    _reconnectLoop?.cancel();
    _reconnectLoop = null;
    if (enabled) {
      _reconnectLoop = Timer.periodic(
        const Duration(seconds: 4),
        (_) => _autoReconnectTick(),
      );
    }
    _emit();
  }

  // ---------------------------------------------------------------------------
  // Diagnostics & export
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
    logs.info(
      'DIAG',
      'Registry test ${diag.url}: reachable=${diag.reachable} status=${diag.statusCode} error=${diag.error ?? '-'}',
    );
    return diag.reachable
        ? 'Reachable (HTTP ${diag.statusCode}) at ${diag.url}'
        : 'Unreachable: ${diag.error ?? 'HTTP ${diag.statusCode}'}';
  }

  Future<String> runNodeApiTest() async {
    if (_nodeApiBase.isEmpty) return 'Node API not started';
    final diag = await testNodeApi(_nodeApiBase);
    return diag.reachable
        ? 'Node API OK (HTTP ${diag.statusCode}) at ${diag.url}'
        : 'Node API failed: ${diag.error ?? 'HTTP ${diag.statusCode}'}';
  }

  Future<String> runMulticastTest() async {
    final result = await testMulticastLoopback(
      group: '239.100.0.1',
      port: 5504,
      interfaceIp: _advertisedIp,
    );
    final text = result.describe();
    logs.info('DIAG', text);
    return text;
  }

  Future<File> exportDiagnostics() async {
    final dir = await getApplicationDocumentsDirectory();
    final outDir = Directory('${dir.path}${Platform.pathSeparator}nmos-av-lab');
    await outDir.create(recursive: true);
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
    final file = File('${outDir.path}${Platform.pathSeparator}display-diagnostics-$stamp.txt');
    final buffer = StringBuffer();
    buffer.writeln('NMOS AV Lab Display Diagnostics');
    buffer.writeln('Generated: ${DateTime.now().toIso8601String()}');
    buffer.writeln('Advertised IP: $_advertisedIp (interface $_ifaceName)');
    buffer.writeln('HTTP port: $_httpPort');
    buffer.writeln('Node API: $_nodeApiBase');
    buffer.writeln('Connection API: $_connectionApiBase');
    buffer.writeln('Registry mode: $_registryMode');
    buffer.writeln('Registry URL: $_registryUrl');
    buffer.writeln('Registration state: ${registrationState.name}');
    buffer.writeln('MulticastLock held: $multicastLockHeld');
    buffer.writeln('Keep screen on: $keepScreenOn');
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
    buffer.writeln('Receivers:');
    for (final v in receiverInfos) {
      buffer.writeln('  ${v.label} id=${v.id} active=${v.activeEnabled} master=${v.active.masterEnable} playback=${v.playback.status.name}');
      buffer.writeln('    active=${jsonEncode(v.active.toJson())}');
      if (v.stats != null) buffer.writeln('    stats=${jsonEncode(v.stats!.toJson())}');
    }
    buffer.writeln('');
    buffer.writeln('Logs:');
    buffer.writeln(logs.exportText());
    await file.writeAsString(buffer.toString());
    logs.info('DIAG', 'Diagnostics exported: ${file.path}');
    return file;
  }

  Future<void> shutdown() async {
    _registryLoop?.cancel();
    _reconnectLoop?.cancel();
    _networkMonitor?.cancel();
    await _connectivitySub?.cancel();
    await _playbackSub?.cancel();
    await _registration?.shutdown();
    _registration?.client.close();
    await _mediaEngine?.dispose();
    await _httpServer?.stop();
    await releaseAndroidLocks();
    await logs.dispose();
    await _uiEvents.close();
  }

  @override
  void dispose() {
    unawaited(shutdown());
    super.dispose();
  }
}
