/// Embedded IS-04 Node API + IS-05 Connection API HTTP server (shelf).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;

import 'connection_api.dart';
import 'is05_models.dart';
import 'nmos_node.dart';
import 'resource_models.dart';
import 'sdp.dart';
import 'tai.dart';

class NmosHttpServer {
  NmosHttpServer({
    required this.nodeState,
    required this.connectionServer,
    this.onRequest,
    this.onError,
  });

  final NmosNodeState nodeState;
  final Is05Server connectionServer;
  final void Function(String summary)? onRequest;
  final void Function(String message)? onError;

  HttpServer? _server;
  int get port => _server?.port ?? 0;
  bool get isRunning => _server != null;

  Future<void> start({String host = '0.0.0.0', int port = 8890}) async {
    if (_server != null) return;
    try {
      _server = await shelf_io.serve(_handler, host, port, shared: true);
    } on SocketException {
      // Retry once on a dynamic port if the preferred port is taken.
      _server = await shelf_io.serve(_handler, host, 0, shared: true);
    }
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  shelf.Handler get _handler => (shelf.Request request) async {
        final path = request.url.path.endsWith('/')
            ? '/${request.url.path}'
            : '/${request.url.path}/';
        final method = request.method.toUpperCase();
        final query = request.url.queryParameters;
        onRequest?.call('$method $path${query.isEmpty ? '' : '?${request.url.query}'}');
        try {
          return await _dispatch(request, method, path);
        } on NmosApiException catch (e) {
          return _json(e.statusCode, e.toJson());
        } on FormatException catch (e) {
          return _json(400, {'code': 400, 'error': 'Invalid JSON: ${e.message}', 'debug': null});
        } on SdpFormatException catch (e) {
          return _json(400, {'code': 400, 'error': e.message, 'debug': null});
        } catch (e, st) {
          onError?.call('HTTP $method $path failed: $e\n$st');
          return _json(500, {'code': 500, 'error': '$e', 'debug': null});
        }
      };

  Future<shelf.Response> _dispatch(
    shelf.Request request,
    String method,
    String path,
  ) async {
    // CORS preflight
    if (method == 'OPTIONS') {
      return shelf.Response(200, headers: _corsHeaders());
    }

    // Common root resources
    if (path == '/' && method == 'GET') {
      return _json(200, ['x-nmos/']);
    }
    if (path == '/x-nmos/' && method == 'GET') {
      return _json(200, ['node/', 'connection/']);
    }

    // IS-04 Node API
    if (path == '/x-nmos/node/' && method == 'GET') {
      return _json(200, ['$kIs04Version/']);
    }
    const nodeBase = '/x-nmos/node/$kIs04Version';
    if (path == '$nodeBase/' && method == 'GET') {
      return _json(200, [
        'self/',
        'devices/',
        'sources/',
        'flows/',
        'senders/',
        'receivers/',
      ]);
    }
    if (path.startsWith('$nodeBase/') && method == 'GET') {
      return _handleNodeGet(path.substring('$nodeBase/'.length));
    }

    // IS-05 Connection API
    const connBase = '/x-nmos/connection/$kIs05Version';
    if (path == '/x-nmos/connection/' && method == 'GET') {
      return _json(200, ['$kIs05Version/']);
    }
    if (path == '$connBase/' && method == 'GET') {
      return _json(200, ['single/', 'bulk/']);
    }
    if (path == '$connBase/single/' || path == '$connBase/bulk/') {
      if (method == 'GET') return _json(200, ['senders/', 'receivers/']);
    }

    // IS-05 single sender
    if (path == '$connBase/single/senders/' && method == 'GET') {
      return _json(200, connectionServer.senders.keys.map((id) => '$id/').toList());
    }
    if (path.startsWith('$connBase/single/senders/')) {
      return _handleSingleSender(
        request,
        method,
        path.substring('$connBase/single/senders/'.length),
      );
    }

    // IS-05 single receiver
    if (path == '$connBase/single/receivers/' && method == 'GET') {
      return _json(200, connectionServer.receivers.keys.map((id) => '$id/').toList());
    }
    if (path.startsWith('$connBase/single/receivers/')) {
      return _handleSingleReceiver(
        request,
        method,
        path.substring('$connBase/single/receivers/'.length),
      );
    }

    // IS-05 bulk
    if (path == '$connBase/bulk/senders/' && method == 'POST') {
      final items = _readBulkItems(await _readJson(request));
      final results = await connectionServer.bulkSender(items);
      return _json(200, results.map((e) => e.toJson()).toList());
    }
    if (path == '$connBase/bulk/receivers/' && method == 'POST') {
      final items = _readBulkItems(await _readJson(request));
      final results = await connectionServer.bulkReceiver(items);
      return _json(200, results.map((e) => e.toJson()).toList());
    }
    if (path.endsWith('/bulk/senders/') || path.endsWith('/bulk/receivers/')) {
      return _json(405, {'code': 405, 'error': 'Method Not Allowed', 'debug': null});
    }

    return _json(404, {'code': 404, 'error': 'Not Found', 'debug': null});
  }

  List<Map<String, dynamic>> _readBulkItems(Object? raw) {
    if (raw is! List) {
      throw NmosApiException(400, 'Bulk request must be a JSON array');
    }
    return raw.map((item) {
      if (item is! Map || item['id'] is! String || item['params'] is! Map) {
        throw NmosApiException(
          400,
          'Each bulk item must be an object with string id and object params',
        );
      }
      return {
        'id': item['id'] as String,
        'params': Map<String, dynamic>.from(item['params'] as Map),
      };
    }).toList();
  }

  Future<Object?> _readJson(shelf.Request request) async {
    final body = await request.readAsString();
    if (body.isEmpty) {
      throw NmosApiException(400, 'Request body is empty');
    }
    if (body.length > 2 * 1024 * 1024) {
      throw NmosApiException(400, 'Request body too large');
    }
    try {
      return jsonDecode(body);
    } on FormatException catch (e) {
      throw NmosApiException(400, 'Invalid JSON: ${e.message}');
    }
  }

  // -------------------------------------------------------------------------
  // Node API
  // -------------------------------------------------------------------------

  shelf.Response _handleNodeGet(String rest) {
    final parts = rest.split('/').where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) {
      return _json(404, {'code': 404, 'error': 'Not Found', 'debug': null});
    }
    final kind = parts.first;

    if (kind == 'self') {
      return _json(200, nodeState.node.toJson());
    }
    if (kind == 'devices') {
      if (parts.length == 1) return _json(200, [nodeState.device.toJson()]);
      if (parts.length == 2 && parts[1] == nodeState.device.id) {
        return _json(200, nodeState.device.toJson());
      }
      return _notFound();
    }
    final type = NmosResourceType.tryParse(kind);
    if (type == null) return _notFound();
    final Map<String, NmosResource> map = switch (type) {
      NmosResourceType.source => nodeState.sources,
      NmosResourceType.flow => nodeState.flows,
      NmosResourceType.sender => nodeState.senders,
      NmosResourceType.receiver => nodeState.receivers,
      _ => const {},
    };
    if (parts.length == 1) {
      return _json(200, map.values.map((e) => e.toJson()).toList());
    }
    if (parts.length == 2) {
      final resource = map[parts[1]];
      if (resource == null) return _notFound();
      return _json(200, resource.toJson());
    }
    return _notFound();
  }

  // -------------------------------------------------------------------------
  // IS-05 single sender
  // -------------------------------------------------------------------------

  Future<shelf.Response> _handleSingleSender(
    shelf.Request request,
    String method,
    String rest,
  ) async {
    final parts = rest.split('/').where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) return _notFound();
    final id = parts.first;
    final endpoint = parts.length == 1 ? '' : parts[1];
    final tx = connectionServer.senders[id];
    if (tx == null || parts.length > 2) return _notFound();

    if (method == 'GET') {
      switch (endpoint) {
        case '':
          return _json(200, [
            'constraints/',
            'staged/',
            'active/',
            'transportfile/',
            'transporttype/',
          ]);
        case 'constraints':
          return _json(200, connectionServer.senderConstraints(tx));
        case 'staged':
          return _json(200, tx.staged.toStagedGetJson());
        case 'active':
          return _json(200, tx.active.toJson());
        case 'transporttype':
          return _json(200, transportRtp);
        case 'transportfile':
          final data = connectionServer.senderTransportFile(id);
          if (data == null) {
            return _json(404, {
              'code': 404,
              'error': 'Transport file unavailable (sender not active or no SDP)',
              'debug': null,
            });
          }
          return shelf.Response.ok(
            data,
            headers: {
              ..._corsHeaders(),
              'Content-Type': 'application/sdp',
            },
          );
      }
      return _notFound();
    }

    if (method == 'PATCH' && endpoint == 'staged') {
      final body = await _readJson(request);
      final result = await connectionServer.patchSenderStaged(id, body);
      return _json(200, result);
    }

    return _json(405, {'code': 405, 'error': 'Method Not Allowed', 'debug': null});
  }

  // -------------------------------------------------------------------------
  // IS-05 single receiver
  // -------------------------------------------------------------------------

  Future<shelf.Response> _handleSingleReceiver(
    shelf.Request request,
    String method,
    String rest,
  ) async {
    final parts = rest.split('/').where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) return _notFound();
    final id = parts.first;
    final endpoint = parts.length == 1 ? '' : parts[1];
    final rx = connectionServer.receivers[id];
    if (rx == null || parts.length > 2) return _notFound();

    if (method == 'GET') {
      switch (endpoint) {
        case '':
          return _json(200, [
            'constraints/',
            'staged/',
            'active/',
            'transporttype/',
          ]);
        case 'constraints':
          return _json(200, connectionServer.receiverConstraints(rx));
        case 'staged':
          return _json(200, rx.staged.toStagedGetJson());
        case 'active':
          return _json(200, rx.active.toJson());
        case 'transporttype':
          return _json(200, transportRtp);
      }
      return _notFound();
    }

    if (method == 'PATCH' && endpoint == 'staged') {
      final body = await _readJson(request);
      final result = await connectionServer.patchReceiverStaged(id, body);
      return _json(200, result);
    }

    return _json(405, {'code': 405, 'error': 'Method Not Allowed', 'debug': null});
  }

  shelf.Response _notFound() =>
      _json(404, {'code': 404, 'error': 'Not Found', 'debug': null});

  Map<String, String> _corsHeaders() => const {
        'Access-Control-Allow-Origin': '*',
        'Access-Control-Allow-Methods': 'GET, POST, PATCH, PUT, DELETE, OPTIONS',
        'Access-Control-Allow-Headers': 'Content-Type, Accept',
      };

  shelf.Response _json(int status, Object data) => shelf.Response(
        status,
        body: jsonEncode(data),
        headers: {
          ..._corsHeaders(),
          'Content-Type': 'application/json',
        },
      );
}

/// Simple client for the local IS-05 endpoints (used by the UI to issue
/// controller-style PATCHes to the embedded server).
class Is05Client {
  Is05Client(this.baseUrl, {HttpClient? httpClient})
      : _client = httpClient ?? HttpClient();

  final String baseUrl;
  final HttpClient _client;

  Future<Map<String, dynamic>> getJson(String path) async {
    final request = await _client.getUrl(Uri.parse('$baseUrl$path'));
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) {
      throw NmosApiException(response.statusCode, body);
    }
    return jsonDecode(body) as Map<String, dynamic>;
  }

  Future<String?> getText(String path) async {
    final request = await _client.getUrl(Uri.parse('$baseUrl$path'));
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) return null;
    return body;
  }

  Future<Map<String, dynamic>> patchStaged(String resource, Object body) async {
    final request = await _client.patchUrl(Uri.parse('$baseUrl$resource'));
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(body));
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    final decoded = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
    if (response.statusCode != 200) {
      final message = decoded is Map ? '${decoded['error'] ?? text}' : text;
      throw NmosApiException(response.statusCode, message);
    }
    return decoded as Map<String, dynamic>;
  }

  void close() => _client.close(force: true);
}

/// Fetches another node's Sender transport file (SDP over HTTP).
Future<String> fetchTransportFile(String url, {HttpClient? httpClient}) async {
  final client = httpClient ?? HttpClient();
  try {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close().timeout(const Duration(seconds: 3));
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) {
      throw NmosApiException(
        response.statusCode,
        'Transport file fetch failed: HTTP ${response.statusCode}',
      );
    }
    return text;
  } finally {
    if (httpClient == null) client.close(force: true);
  }
}

/// Ensures the transport file is for the expected format before use.
bool isSupportedTransportFile(String sdp) {
  try {
    SdpDescription.parseSingleH264Video(sdp);
    return true;
  } on SdpFormatException {
    return false;
  }
}

/// Helper to build an IS-05 immediate activation request body for a receiver
/// subscribing to a given sender SDP.
Map<String, dynamic> buildReceiverConnectRequest({
  required String senderId,
  required String sdp,
  required String interfaceIp,
  required int destinationPort,
  String? multicastIp,
  String? sourceIp,
  bool rtpEnabled = true,
}) =>
    {
      'sender_id': senderId,
      'master_enable': true,
      'activation': {'mode': 'activate_immediate', 'requested_time': null},
      'transport_file': {'data': sdp, 'type': 'application/sdp'},
      'transport_params': [
        {
          'source_ip': sourceIp,
          'multicast_ip': multicastIp,
          'interface_ip': interfaceIp,
          'destination_port': destinationPort,
          'rtp_enabled': rtpEnabled,
        }
      ],
    };

/// Timestamp helper re-exported for diagnostics panels.
String currentTai() => Tai.now();
