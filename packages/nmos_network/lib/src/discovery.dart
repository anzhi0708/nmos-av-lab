/// Network interfaces, Registry mDNS discovery, candidate validation and
/// diagnostics helpers. Pure Dart (Flutter plugin transitive dependency only
/// for multicast_dns).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nmos_core/nmos_core.dart';

import 'mdns_lite.dart';

/// One IPv4 address bound to a local interface.
class InterfaceAddress {
  const InterfaceAddress({
    required this.interfaceName,
    required this.address,
    required this.mask,
    this.isLoopback = false,
  });

  final String interfaceName;
  final String address;
  final String mask;
  final bool isLoopback;

  Map<String, dynamic> toJson() => {
        'interface': interfaceName,
        'address': address,
        'mask': mask,
        'loopback': isLoopback,
      };
}

final _nonLan = RegExp(
  r'^(rmnet|ccmni|tun|tap|veth|docker|virbr|vmnet|pdp_ip)|vpn|virtualbox|host.only',
  caseSensitive: false,
);
final _lan = RegExp(
  r'^(eth|s?wlan|wifi|wi-fi|rndis|usb|enp|eno|ens|wlp|ap[0-9]|\u4ee5\u592a\u7f51)',
  caseSensitive: false,
);

/// Prefer a saved address, then wired USB tethering when the phone is
/// sharing both links, then other LAN interfaces.
InterfaceAddress? preferredInterface(Iterable<InterfaceAddress> interfaces,
    {String? savedIp}) {
  InterfaceAddress? best;
  var rank = 4;
  for (final i in interfaces) {
    if (i.isLoopback) continue;
    if (i.address == savedIp) return i;
    final name = i.interfaceName;
    final score = _nonLan.hasMatch(name) ? 3
        : name.startsWith('rndis') ? 0
        : _lan.hasMatch(name) ? 1 : 2;
    if (score < rank) {
      rank = score;
      best = i;
    }
  }
  return best;
}

/// Wait through DHCP gaps instead of switching to a cellular or virtual NIC.
InterfaceAddress? replacementInterface(List<InterfaceAddress> interfaces,
    {required String previousName, String? savedIp}) {
  final candidates = interfaces.where((i) => !i.isLoopback &&
      !_nonLan.hasMatch(i.interfaceName));
  final same = candidates.where((i) => i.interfaceName == previousName);
  if (same.isNotEmpty) return same.first;
  final lan = candidates.where((i) => _lan.hasMatch(i.interfaceName));
  return preferredInterface(
    _lan.hasMatch(previousName) || lan.isNotEmpty ? lan : candidates,
    savedIp: savedIp,
  );
}

/// Enumerates usable IPv4 interfaces, filtering link-local addresses.
class InterfaceInspector {
  Future<List<InterfaceAddress>> inspect() async {
    final results = <InterfaceAddress>[];
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        includeLinkLocal: false,
        type: InternetAddressType.IPv4,
      );
      for (final ni in interfaces) {
        for (final addr in ni.addresses) {
          if (addr.type != InternetAddressType.IPv4) continue;
          final raw = addr.rawAddress;
          final isLinkLocal =
              raw.length == 4 && raw[0] == 169 && raw[1] == 254;
          if (isLinkLocal) continue;
          results.add(InterfaceAddress(
            interfaceName: ni.name,
            address: addr.address,
            mask: '', // NetworkInterface.list does not expose a subnet mask.
            isLoopback: addr.isLoopback,
          ));
        }
      }
    } on Object catch (_) {
      // Fallback: include loopback-less enumeration with loopback allowed.
    }
    return results;
  }

  /// Returns the outbound local address for a target using a connected TCP
  /// socket (does not need the target to respond to a handshake beyond routing).
  Future<String?> routeLocalAddress(String targetHost, int port) async {
    Socket? socket;
    try {
      socket = await Socket.connect(
        targetHost,
        port,
        timeout: const Duration(milliseconds: 800),
      );
      return socket.address.address;
    } on Object {
      return null;
    } finally {
      socket?.destroy();
    }
  }
}

class RegistryCandidate {
  RegistryCandidate({
    required this.instanceName,
    required this.hostTarget,
    required this.port,
    required this.addresses,
    required this.txt,
    required this.priority,
    required this.serviceType,
    this.reachable = false,
    this.selectedUrl,
    this.probeStatus,
  });

  final String instanceName;
  final String hostTarget;
  final int port;
  final List<String> addresses;
  final Map<String, String> txt;
  final int priority;
  final String serviceType;
  bool reachable;
  String? selectedUrl;
  String? probeStatus;

  Map<String, dynamic> toJson() => {
        'instance': instanceName,
        'host_target': hostTarget,
        'port': port,
        'addresses': addresses,
        'txt': txt,
        'priority': priority,
        'service_type': serviceType,
        'reachable': reachable,
        'selected_url': selectedUrl,
        'probe_status': probeStatus,
      };
}

class DiscoveryResult {
  DiscoveryResult({
    required this.candidates,
    required this.selectedUrl,
    required this.errors,
    required this.durationMs,
  });

  final List<RegistryCandidate> candidates;
  final String? selectedUrl;
  final List<String> errors;
  final int durationMs;

  Map<String, dynamic> toJson() => {
        'candidates': candidates.map((e) => e.toJson()).toList(),
        'selected_url': selectedUrl,
        'errors': errors,
        'duration_ms': durationMs,
      };
}

/// Discovers NMOS registries via DNS-SD (mDNS) PTR -> SRV -> TXT -> A,
/// validates HTTP reachability and selects a Registry URL.
///
/// Uses [MdnsQuerier] (per-interface ephemeral sockets with QU queries) instead
/// of `multicast_dns`, whose `reusePort` bind fails on Windows. The actual
/// connection address is always resolved through SRV target + A records; never
/// parsed from the service instance name.
class MdnRegistryDiscovery {
  MdnRegistryDiscovery({LogSink? log}) : log = log ?? NullLogSink();

  final LogSink log;

  static const List<String> serviceTypes = [
    '_nmos-register._tcp.local.',
    '_nmos-registration._tcp.local.',
  ];

  Future<DiscoveryResult> discover({
    Duration duration = const Duration(seconds: 4),
    Set<String>? supportedVersions,
    bool allowDevelopmentPriority = true,
    Future<bool> Function(String url)? probe,
    String? preferInterfaceIp,
  }) async {
    final sw = Stopwatch()..start();
    final errors = <String>[];
    final candidatesByKey = <String, RegistryCandidate>{};
    final versions = supportedVersions ?? {kIs04Version};

    final querier = MdnsQuerier(defaultTimeout: duration);
    try {
      await querier.start();
      errors.addAll(querier.errors);
      if (querier.isStarted) {
        log.info('mDNS', 'Browsing ${serviceTypes.join(', ')}');
        final futures = <Future<void>>[];
        for (final type in serviceTypes) {
          futures.add(_browseType(
            querier,
            type,
            duration,
            versions,
            allowDevelopmentPriority,
            candidatesByKey,
            errors,
          ));
        }
        await Future.wait(futures);
      }
    } on Object catch (e) {
      errors.add('mDNS error: $e');
      log.warning('mDNS', 'Discovery error: $e');
    } finally {
      try {
        await querier.dispose();
      } on Object {
        // ignore dispose errors
      }
    }

    final candidates = candidatesByKey.values.toList()
      ..sort((a, b) {
        final p = a.priority.compareTo(b.priority);
        if (p != 0) return p;
        return a.instanceName.compareTo(b.instanceName);
      });

    // Validate HTTP reachability of candidate addresses in priority order.
    // If preferInterfaceIp is given, try that address first because it matches
    // the interface this node advertises on.
    String? selectedUrl;
    final probeFn = probe ?? _defaultProbe;
    bool reachableOnPreferred(RegistryCandidate c) =>
        preferInterfaceIp != null && c.addresses.contains(preferInterfaceIp);
    final ordered = [...candidates]
      ..sort((a, b) {
        final p = a.priority.compareTo(b.priority);
        if (p != 0) return p;
        final ar = reachableOnPreferred(a) ? 0 : 1;
        final br = reachableOnPreferred(b) ? 0 : 1;
        if (ar != br) return ar.compareTo(br);
        return a.instanceName.compareTo(b.instanceName);
      });
    for (final candidate in ordered) {
      final addresses = [...candidate.addresses];
      if (preferInterfaceIp != null && addresses.contains(preferInterfaceIp)) {
        addresses.remove(preferInterfaceIp);
        addresses.insert(0, preferInterfaceIp);
      }
      final urls = [
        for (final address in addresses)
          'http://$address:${candidate.port}/x-nmos/registration/$kIs04Version',
      ];
      // Preserve preference order even if a different address replies first.
      final reachable = await Future.wait(urls.map(probeFn));
      final index = reachable.indexOf(true);
      candidate.reachable = index >= 0;
      candidate.probeStatus = candidate.reachable ? 'reachable' : 'unreachable';
      if (index >= 0) candidate.selectedUrl = urls[index];
      if (candidate.reachable && selectedUrl == null) {
        selectedUrl = candidate.selectedUrl;
      }
    }

    sw.stop();
    if (selectedUrl == null) {
      log.warning('mDNS', 'No reachable compatible Registry found');
    } else {
      log.info('mDNS', 'Selected Registry: $selectedUrl');
    }
    return DiscoveryResult(
      candidates: candidates,
      selectedUrl: selectedUrl,
      errors: errors,
      durationMs: sw.elapsedMilliseconds,
    );
  }

  Future<bool> _defaultProbe(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final request = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 3));
      final response = await request.close().timeout(const Duration(seconds: 3));
      await response.drain<void>();
      return response.statusCode == 200;
    } on Object {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _browseType(
    MdnsQuerier querier,
    String type,
    Duration duration,
    Set<String> versions,
    bool allowDevelopmentPriority,
    Map<String, RegistryCandidate> out,
    List<String> errors,
  ) async {
    final instances = <String>{};
    try {
      final ptrRecords = await querier.query(type, MdnsType.ptr, timeout: duration);
      for (final ptr in ptrRecords) {
        final domain = ptr.ptrDomain?.trim() ?? '';
        if (domain.isNotEmpty) instances.add(domain);
      }
    } on Object catch (e) {
      errors.add('PTR lookup $type failed: $e');
    }
    if (instances.isEmpty) {
      log.debug('mDNS', 'No PTR instances for $type');
      return;
    }
    // Resolve instances in parallel to stay within the scan duration.
    await Future.wait(instances.map((instance) => _resolveInstance(
          querier,
          type,
          instance,
          versions,
          allowDevelopmentPriority,
          out,
          errors,
        )));
  }

  Future<void> _resolveInstance(
    MdnsQuerier querier,
    String type,
    String instance,
    Set<String> versions,
    bool allowDevelopmentPriority,
    Map<String, RegistryCandidate> out,
    List<String> errors,
  ) async {
    try {
      final srvRecords = await querier.query(instance, MdnsType.srv);
      if (srvRecords.isEmpty) {
        errors.add('No SRV record for $instance');
        return;
      }
      final srv = srvRecords.first;
      final hostTarget = srv.srvTarget ?? '';
      final port = srv.srvPort ?? 0;
      if (hostTarget.isEmpty || port <= 0) {
        errors.add('Invalid SRV record for $instance');
        return;
      }

      final txtRecords = await querier.query(instance, MdnsType.txt);
      final txt = parseTxtRecord(txtRecords.isEmpty ? '' : (txtRecords.first.txt ?? ''));
      if (!txtRecordCompatible(
        txt,
        versions: versions,
        allowDevelopmentPriority: allowDevelopmentPriority,
      )) {
        log.info(
          'mDNS',
          'Ignoring $instance: api_ver=${txt['api_ver']} api_proto=${txt['api_proto']} api_auth=${txt['api_auth']}',
        );
        return;
      }

      // Resolve A records strictly via the SRV target hostname.
      final aRecords = await querier.query(hostTarget, MdnsType.a);
      final addresses = aRecords
          .map((r) => r.address)
          .whereType<String>()
          .where((a) => isIPv4(a) && !isLoopbackIPv4(a))
          .toSet()
          .toList();
      if (addresses.isEmpty) {
        errors.add('No IPv4 A record for $hostTarget ($instance)');
        return;
      }

      final priority = int.tryParse(txt['pri'] ?? '') ?? 100;
      final candidate = RegistryCandidate(
        instanceName: instance,
        hostTarget: hostTarget,
        port: port,
        addresses: addresses,
        txt: txt,
        priority: priority,
        serviceType: type,
      );
      out['$hostTarget:$port'] = candidate;
      log.info(
        'mDNS',
        'Found $instance -> $hostTarget:$port A=${addresses.join(',')} TXT=${jsonEncode(txt)}',
      );
    } on Object catch (e) {
      errors.add('Resolve $instance failed: $e');
    }
  }
}

Map<String, String> parseTxtRecord(String text) {
  final result = <String, String>{};
  for (final rawLine in text.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final eq = line.indexOf('=');
    if (eq < 0) {
      result[line] = '';
    } else {
      result[line.substring(0, eq).trim()] = line.substring(eq + 1).trim();
    }
  }
  return result;
}

/// Validates the TXT record fields required for an IS-04 v1.3 Registration
/// API: api_ver contains v1.3, api_proto is http and api_auth is false.
bool txtRecordCompatible(
  Map<String, String> txt, {
  Set<String>? versions,
  bool allowDevelopmentPriority = true,
}) {
  final wanted = versions ?? {kIs04Version};
  final verField = (txt['api_ver'] ?? '').replaceAll(' ', '');
  final declared = verField.split(',').where((e) => e.isNotEmpty).toSet();
  if (declared.intersection(wanted).isEmpty) return false;
  final proto = (txt['api_proto'] ?? 'http').toLowerCase();
  if (proto != 'http') return false;
  final auth = (txt['api_auth'] ?? 'false').toLowerCase();
  if (auth != 'false') return false;
  final priRaw = txt['pri'];
  if (priRaw != null && priRaw.isNotEmpty) {
    final pri = int.tryParse(priRaw);
    if (pri == null) return false;
    if (!allowDevelopmentPriority && pri > 100) return false;
  }
  return true;
}

class RegistryDiagnostic {
  RegistryDiagnostic({
    required this.url,
    required this.reachable,
    this.statusCode,
    this.apiVersion,
    this.error,
  });

  final String url;
  final bool reachable;
  final int? statusCode;
  final String? apiVersion;
  final String? error;

  Map<String, dynamic> toJson() => {
        'url': url,
        'reachable': reachable,
        'status_code': statusCode,
        'api_version': apiVersion,
        'error': error,
      };
}

/// Tests an IS-04 Registration API base URL.
Future<RegistryDiagnostic> testRegistry(String url) async {
  final normalized = RegistryClient.normalizeRegistrationUrl(url);
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
  try {
    final request = await client
        .getUrl(Uri.parse(normalized))
        .timeout(const Duration(seconds: 3));
    final response = await request.close().timeout(const Duration(seconds: 3));
    final body = await response.transform(utf8.decoder).join();
    return RegistryDiagnostic(
      url: normalized,
      reachable: response.statusCode == 200,
      statusCode: response.statusCode,
      apiVersion: response.statusCode == 200
          ? (body.trim() == '[]' ? kIs04Version : null)
          : null,
    );
  } on Object catch (e) {
    return RegistryDiagnostic(url: normalized, reachable: false, error: '$e');
  } finally {
    client.close(force: true);
  }
}

/// Tests an IS-04 Node API base (e.g. http://ip:port/x-nmos/node/v1.3/).
Future<RegistryDiagnostic> testNodeApi(String url) async {
  final normalized = url.endsWith('/') ? url : '$url/';
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
  try {
    final request = await client
        .getUrl(Uri.parse(normalized))
        .timeout(const Duration(seconds: 3));
    final response = await request.close().timeout(const Duration(seconds: 3));
    final body = await response.transform(utf8.decoder).join();
    return RegistryDiagnostic(
      url: normalized,
      reachable: response.statusCode == 200,
      statusCode: response.statusCode,
      apiVersion: response.statusCode == 200 ? body : null,
    );
  } on Object catch (e) {
    return RegistryDiagnostic(url: normalized, reachable: false, error: '$e');
  } finally {
    client.close(force: true);
  }
}

/// Result of a multicast loopback send/receive test on a chosen interface.
class MulticastTestResult {
  MulticastTestResult({
    required this.success,
    required this.group,
    required this.port,
    required this.interfaceIp,
    required this.sent,
    required this.received,
    this.error,
    this.elapsedMs,
  });

  final bool success;
  final String group;
  final int port;
  final String interfaceIp;
  final int sent;
  final int received;
  final String? error;
  final int? elapsedMs;

  String describe() {
    if (success) {
      return 'Multicast OK: sent $sent, received $received via $interfaceIp on $group:$port (${elapsedMs}ms)';
    }
    return 'Multicast FAILED: sent $sent, received $received via $interfaceIp on $group:$port'
        '${error != null ? ' - $error' : ''}'
        '${received == 0 && error == null ? ' (no loopback packets; Wi-Fi AP multicast filtering or no route)' : ''}';
  }
}

/// Sends a small packet to a multicast group from [interfaceIp] and listens for
/// it on a temporary socket. This verifies local OS multicast loopback only;
/// it does not prove multicast works across an AP.
Future<MulticastTestResult> testMulticastLoopback({
  String group = '239.100.0.1',
  int port = 5504,
  String interfaceIp = '0.0.0.0',
  Duration timeout = const Duration(seconds: 2),
}) async {
  if (!isMulticastIPv4(group)) {
    return MulticastTestResult(
      success: false,
      group: group,
      port: port,
      interfaceIp: interfaceIp,
      sent: 0,
      received: 0,
      error: 'Not a valid multicast IPv4 address',
    );
  }
  final sw = Stopwatch()..start();
  RawDatagramSocket? rx;
  RawDatagramSocket? tx;
  try {
    final groupAddr = InternetAddress(group);
    rx = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port, reuseAddress: true);
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: true,
      includeLinkLocal: false,
    );
    NetworkInterface? chosen;
    if (interfaceIp != '0.0.0.0') {
      for (final ni in interfaces) {
        if (ni.addresses.any((a) => a.address == interfaceIp)) {
          chosen = ni;
          break;
        }
      }
    }
    if (chosen != null) {
      rx.joinMulticast(groupAddr, chosen);
    } else {
      rx.joinMulticast(groupAddr);
    }

    tx = await RawDatagramSocket.bind(
      interfaceIp == '0.0.0.0' ? InternetAddress.anyIPv4 : InternetAddress(interfaceIp),
      0,
    );
    tx.broadcastEnabled = true;
    tx.multicastLoopback = true;
    var received = 0;
    final payload = utf8.encode('nmos-av-lab-multicast-test');
    final sub = rx.listen((event) {
      if (event == RawSocketEvent.read) {
        final d = rx?.receive();
        if (d != null) received++;
      }
    });
    var sent = 0;
    for (var i = 0; i < 3; i++) {
      sent += tx.send(payload, groupAddr, port);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline) && received == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await sub.cancel();
    sw.stop();
    return MulticastTestResult(
      success: received > 0,
      group: group,
      port: port,
      interfaceIp: interfaceIp,
      sent: sent,
      received: received,
      elapsedMs: sw.elapsedMilliseconds,
    );
  } on Object catch (e) {
    return MulticastTestResult(
      success: false,
      group: group,
      port: port,
      interfaceIp: interfaceIp,
      sent: 0,
      received: 0,
      error: '$e',
    );
  } finally {
    tx?.close();
    rx?.close();
  }
}
