import 'package:nmos_network/nmos_network.dart';
import 'package:test/test.dart';

void main() {
  test('prefer LAN over cellular or virtual and respect saved IP', () {
    InterfaceAddress nic(String name, int n) => InterfaceAddress(
      interfaceName: name, address: '10.0.0.$n', mask: '');
    final interfaces = [nic('rmnet_data1',1),nic('vEthernet',2),nic('rndis0',3)];
    expect(preferredInterface(interfaces), interfaces.last);
    expect(preferredInterface(interfaces,savedIp:'10.0.0.2'), interfaces[1]);
    expect(preferredInterface(interfaces,savedIp:'10.0.0.9'), interfaces.last);
    expect(preferredInterface([]), isNull);
  });
  test('wait for DHCP and prefer the hotspot over mobile data', () {
    InterfaceAddress nic(String name, int n) => InterfaceAddress(
      interfaceName: name, address: '10.0.0.$n', mask: '');
    final fallback = [nic('rmnet_data3', 1), nic('vEthernet', 2)];
    final hotspot = nic('swlan0', 3);
    expect(replacementInterface(fallback, previousName: 'rndis0'), isNull);
    expect(replacementInterface([...fallback, hotspot], previousName: 'rndis0'), hotspot);
    final wifi = nic('WLAN', 4);
    final virtual = nic('Host adapter', 5);
    expect(replacementInterface([virtual], previousName: 'Ethernet 4'), isNull);
    expect(replacementInterface([virtual, wifi], previousName: 'Ethernet 4'), wifi);
    expect(replacementInterface([hotspot, wifi], previousName: 'WLAN'), wifi);
  });

  group('mDNS TXT parsing and compatibility', () {
    test('parses TXT key/value lines', () {
      final txt = parseTxtRecord('api_ver=v1.3\napi_proto=http\napi_auth=false\npri=100\n');
      expect(txt['api_ver'], 'v1.3');
      expect(txt['api_proto'], 'http');
      expect(txt['api_auth'], 'false');
      expect(txt['pri'], '100');
    });

    test('accepts compatible IS-04 v1.3 http unauthenticated registry', () {
      expect(
        txtRecordCompatible({
          'api_ver': 'v1.0,v1.1,v1.2,v1.3',
          'api_proto': 'http',
          'api_auth': 'false',
          'pri': '100',
        }),
        isTrue,
      );
    });

    test('rejects incompatible version, https and auth', () {
      expect(
        txtRecordCompatible({
          'api_ver': 'v1.2',
          'api_proto': 'http',
          'api_auth': 'false',
        }),
        isFalse,
      );
      expect(
        txtRecordCompatible({
          'api_ver': 'v1.3',
          'api_proto': 'https',
          'api_auth': 'false',
        }),
        isFalse,
      );
      expect(
        txtRecordCompatible({
          'api_ver': 'v1.3',
          'api_proto': 'http',
          'api_auth': 'true',
        }),
        isFalse,
      );
    });

    test('rejects non-numeric priority', () {
      expect(
        txtRecordCompatible({
          'api_ver': 'v1.3',
          'api_proto': 'http',
          'api_auth': 'false',
          'pri': 'high',
        }),
        isFalse,
      );
    });

    test('development priority filter', () {
      expect(
        txtRecordCompatible(
          {'api_ver': 'v1.3', 'pri': '150'},
          allowDevelopmentPriority: false,
        ),
        isFalse,
      );
    });
  });

  group('InterfaceInspector', () {
    test('lists IPv4 addresses without link-local', () async {
      final list = await InterfaceInspector().inspect();
      for (final i in list) {
        expect(i.address, isNot(startsWith('169.254.')));
        expect(i.interfaceName, isNotEmpty);
      }
    });
  });

  group('Multicast diagnostics', () {
    test('rejects invalid multicast group', () async {
      final result = await testMulticastLoopback(group: '10.0.0.1');
      expect(result.success, isFalse);
      expect(result.error, contains('multicast'));
    });

    test('loopback multicast test returns a structured result', () async {
      final result = await testMulticastLoopback(
        group: '239.100.0.1',
        port: 5599,
        timeout: const Duration(milliseconds: 500),
      );
      // Result depends on host network; assert the diagnostic is well-formed.
      expect(result.group, '239.100.0.1');
      expect(result.port, 5599);
      expect(result.describe(), contains('239.100.0.1:5599'));
    });
  });
}
