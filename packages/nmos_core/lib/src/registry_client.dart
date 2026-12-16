/// AMWA NMOS IS-04 Registration API client with heartbeat, re-registration and
/// cleanup.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'log_store.dart';
import 'resource_models.dart';

class RegistrationResult {
  RegistrationResult(this.code, this.body);

  final int code;
  final String body;

  bool get isSuccess => code >= 200 && code < 300;
}

/// Error thrown for 4xx responses that indicate the registration itself is
/// invalid (retrying without fixing the payload will not help).
class NmosRegistrationRejected implements Exception {
  NmosRegistrationRejected(this.resourceType, this.code, this.body);

  final String resourceType;
  final int code;
  final String body;

  @override
  String toString() =>
      'Registry rejected $resourceType: HTTP $code $body';
}

/// Transport-level failure (connection refused, timeout, 5xx).
class NmosRegistryUnavailable implements Exception {
  NmosRegistryUnavailable(this.message);

  final String message;

  @override
  String toString() => 'Registry unavailable: $message';
}

class RegistryClient {
  RegistryClient({
    required this.registrationUrl,
    LogSink? log,
    HttpClient? httpClient,
    this.timeout = const Duration(seconds: 4),
  })  : log = log ?? NullLogSink(),
        _client = httpClient ?? HttpClient();

  /// Full registration API base, e.g.
  /// `http://192.168.1.10:3212/x-nmos/registration/v1.3`.
  String registrationUrl;
  final LogSink log;
  final Duration timeout;
  final HttpClient _client;

  static String normalizeRegistrationUrl(String input) {
    var url = input.trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'http://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    const suffix = '/x-nmos/registration/$kIs04Version';
    if (!url.endsWith(suffix)) {
      if (url.endsWith('/x-nmos/registration')) {
        url = '$url/$kIs04Version';
      } else {
        url = '$url$suffix';
      }
    }
    return url;
  }

  Future<RegistrationResult> _request(
    String method,
    String path, {
    Object? body,
  }) async {
    final uri = Uri.parse('$registrationUrl$path');
    HttpClientRequest request;
    try {
      request = await _client.openUrl(method, uri).timeout(timeout);
    } on Object catch (e) {
      throw NmosRegistryUnavailable('$method $uri failed: $e');
    }
    request.headers.set('Accept', 'application/json');
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    } else if (method == 'POST') {
      request.headers.contentType = ContentType.json;
    }
    try {
      final response = await request.close().timeout(timeout);
      final text = await response.transform(utf8.decoder).join().timeout(timeout);
      return RegistrationResult(response.statusCode, text);
    } on Object catch (e) {
      throw NmosRegistryUnavailable('$method $uri failed: $e');
    }
  }

  /// POST /resource with {type, data}. Throws on failure.
  Future<RegistrationResult> register(NmosResource resource) async {
    final result = await _request(
      'POST',
      '/resource',
      body: {'type': resource.type.singular, 'data': resource.toJson()},
    );
    log.info(
      'REGISTER',
      '${resource.type.singular.padRight(8)} ${resource.label} -> HTTP ${result.code}',
    );
    if (result.code >= 200 && result.code < 300) return result;
    if (result.code >= 400 && result.code < 500) {
      throw NmosRegistrationRejected(
        resource.type.singular,
        result.code,
        result.body,
      );
    }
    throw NmosRegistryUnavailable(
      'Register ${resource.type.singular}: HTTP ${result.code} ${result.body}',
    );
  }

  /// POST /health/nodes/{id}. Returns normally when healthy.
  Future<void> heartbeat(String nodeId) async {
    final result = await _request('POST', '/health/nodes/$nodeId');
    if (result.code != 200) {
      throw NmosRegistryUnavailable(
        'Heartbeat failed: HTTP ${result.code} ${result.body}',
      );
    }
  }

  /// DELETE /resource/{type}/{id}.
  Future<RegistrationResult> deleteResource(
    NmosResourceType type,
    String id,
  ) =>
      _request('DELETE', '/resource/${type.plural}/$id');

  /// DELETE parent node (Registry cascades to children).
  Future<void> deleteNode(String nodeId) async {
    final result = await _request('DELETE', '/resource/nodes/$nodeId');
    log.info('UNREGISTER', 'Node $nodeId -> HTTP ${result.code}');
    if (result.code != 200 && result.code != 204 && result.code != 404) {
      throw NmosRegistryUnavailable(
        'Unregister node failed: HTTP ${result.code} ${result.body}',
      );
    }
  }

  /// Validates that a candidate URL is a reachable IS-04 v1.3 Registration API
  /// (HTTP GET on the base resource returns a list, or OPTIONS succeeds).
  Future<bool> probe() async {
    try {
      final uri = Uri.parse(registrationUrl);
      final request = await _client.getUrl(uri).timeout(timeout);
      request.headers.set('Accept', 'application/json');
      final response = await request.close().timeout(timeout);
      await response.drain<void>();
      if (response.statusCode == 200) return true;
      // Some registries only allow POST/GET on specific subpaths; a 405 still
      // proves an HTTP server is present, but we require a valid API root.
      return false;
    } on Object {
      return false;
    }
  }

  /// Checks the health endpoint with a GET; 200 or 404 both prove the API path
  /// exists, so this is used as a secondary probe.
  Future<bool> probeHealth(String nodeId) async {
    try {
      final request = await _client
          .getUrl(Uri.parse('$registrationUrl/health/nodes/$nodeId'))
          .timeout(timeout);
      final response = await request.close().timeout(timeout);
      await response.drain<void>();
      return response.statusCode == 200 || response.statusCode == 404;
    } on Object {
      return false;
    }
  }


  /// Query API base derived from the Registration API URL.
  String get queryUrl {
    if (registrationUrl.contains('/registration/')) {
      return registrationUrl.replaceFirst('/registration/', '/query/');
    }
    return registrationUrl;
  }

  /// Fetches a JSON document from the Registry Query API (v1.3).
  Future<Object?> queryGet(String path) async {
    final uri = Uri.parse('$queryUrl$path');
    final request = await _client.getUrl(uri).timeout(timeout);
    final response = await request.close().timeout(timeout);
    final text = await response.transform(utf8.decoder).join().timeout(timeout);
    if (response.statusCode != 200) {
      throw NmosRegistryUnavailable('GET $uri -> HTTP ${response.statusCode}');
    }
    return text.trim().isEmpty ? null : jsonDecode(text);
  }
  void close() => _client.close(force: true);
}

/// Manages the registration lifecycle: register resources in dependency order,
/// send heartbeats, detect registry loss and recover.
class RegistrationManager {
  RegistrationManager({
    required this.client,
    required this.getResources,
    required this.nodeId,
    LogSink? log,
    this.heartbeatInterval = const Duration(seconds: 5),
    this.onStateChanged,
  }) : log = log ?? NullLogSink();

  final RegistryClient client;
  final List<NmosResource> Function() getResources;
  final String Function() nodeId;
  final LogSink log;
  final Duration heartbeatInterval;
  final void Function(RegistrationState state)? onStateChanged;

  Timer? _timer;
  bool _busy = false;
  bool _registered = false;
  bool _disposed = false;


  RegistrationState _state = RegistrationState.idle;
  RegistrationState get state => _state;

  void _setState(RegistrationState state) {
    if (_state == state || (_disposed && state != RegistrationState.idle)) return;
    _state = state;
    onStateChanged?.call(state);
  }

  void start() {
    if (_disposed || _timer != null) return;
    _timer = Timer.periodic(heartbeatInterval, (_) => _tick());
    unawaited(_tick());
  }

  Future<void> _tick() async {
    if (_busy || _disposed) return;
    _busy = true;
    try {
      if (!_registered) {
        await registerAll();
      } else {
        await client.heartbeat(nodeId());

        _setState(RegistrationState.registered);
      }
    } on NmosRegistrationRejected catch (e) {
      log.error('REGISTRY', e.toString());
      _setState(RegistrationState.rejected);
    } on NmosRegistryUnavailable catch (e) {

      log.warning('REGISTRY', 'Disconnected: $e; will re-register');
      _registered = false;
      _setState(RegistrationState.reconnecting);
    } catch (e) {

      log.warning('REGISTRY', 'Registration error: $e');
      _registered = false;
      _setState(RegistrationState.reconnecting);
    } finally {
      _busy = false;
    }
  }

  /// A 200 is an update. Deleting the node here would also remove all its
  /// children, leaving controllers with a transient empty routing matrix.
  Future<void> registerAll() async {
    if (_disposed) return;
    final resources = getResources();
    if (resources.isEmpty) return;
    _setState(RegistrationState.registering);
    for (final resource in resources) {
      if (_disposed) return;
      await client.register(resource);
    }
    if (_disposed) return;
    await client.heartbeat(nodeId());
    if (_disposed) return;
    _registered = true;

    _setState(RegistrationState.registered);
    log.info(
      'REGISTRY',
      'ONLINE at ${client.registrationUrl} (${resources.length} resources)',
    );
  }

  /// Re-sends a single updated resource (e.g. Sender/Receiver subscription).
  Future<void> updateResource(NmosResource resource) async {
    try {
      await client.register(resource);
    } on NmosRegistryUnavailable catch (e) {
      log.warning('REGISTRY', 'Resource update deferred: $e');
      _registered = false;
      _setState(RegistrationState.reconnecting);
    } on NmosRegistrationRejected catch (e) {
      log.error('REGISTRY', e.toString());
    }
  }

  /// Abandon a dead network without sending DELETE for a UUID which may
  /// already have been registered on the new network.
  void detach() {
    _disposed = true;
    _timer?.cancel();
    _registered = false;
    client.close();
  }

  /// Graceful shutdown: unregister and stop the heartbeat timer.
  Future<void> shutdown() async {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    if (_registered) {
      try {
        await client.deleteNode(nodeId());
      } on Object catch (e) {
        log.warning('REGISTRY', 'Unregister unavailable: $e');
      }
    }
    _registered = false;
    _setState(RegistrationState.idle);
  }

  /// Marks the registration as stale (called when the network changes).
  void invalidate() {
    _registered = false;
    _setState(RegistrationState.reconnecting);
  }
}

enum RegistrationState { idle, registering, registered, reconnecting, rejected }
