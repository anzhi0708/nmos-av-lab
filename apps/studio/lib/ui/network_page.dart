import 'package:material_ui/material_ui.dart';

import 'package:nmos_ui/nmos_ui.dart';

import '../studio_controller.dart';

class NetworkPage extends StatefulWidget {
  const NetworkPage({super.key, required this.controller});

  final StudioController controller;

  @override
  State<NetworkPage> createState() => _NetworkPageState();
}

class _NetworkPageState extends State<NetworkPage> {
  final TextEditingController _manualUrl = TextEditingController();
  String _registryMode = 'auto';
  String? _registryTestResult;
  String? _nodeTestResult;
  String? _multicastResult;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _manualUrl.text = widget.controller.manualRegistryUrl;
    _registryMode = widget.controller.registryMode;
  }

  @override
  void dispose() {
    _manualUrl.dispose();
    super.dispose();
  }

  Future<void> _applyRegistry() async {
    setState(() => _busy = true);
    await widget.controller.setRegistryMode(_registryMode, manualUrl: _manualUrl.text);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            SectionPanel(
              title: 'Network Interfaces',
              subtitle: 'Choose the interface used for the Node API advertised address and media binding.',
              trailing: OutlinedButton.icon(
                onPressed: () async {
                  await c.refreshInterfaces();
                  setState(() {});
                },
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Rescan'),
              ),
              child: Column(
                children: [
                  for (final i in c.interfaces)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        i.address == c.advertisedIp ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                        color: i.address == c.advertisedIp ? NmosColors.accent : null,
                        size: 18,
                      ),
                      title: Text('${i.interfaceName} | ${i.address}'),
                      subtitle: i.address == c.advertisedIp ? const Text('Advertised / media interface') : null,
                      onTap: () => c.changeInterface(i.address),
                    ),
                  if (c.interfaces.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('No usable IPv4 interface found. Connect Wi-Fi/Ethernet/USB tethering.'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SectionPanel(
              title: 'Registry Connection',
              subtitle: 'mDNS PTR/SRV/TXT/A discovery is used in auto mode; manual mode skips discovery.',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(value: 'auto', label: Text('Auto (mDNS)'), icon: Icon(Icons.wifi_find, size: 16)),
                            ButtonSegment(value: 'manual', label: Text('Manual'), icon: Icon(Icons.link, size: 16)),
                          ],
                          selected: {_registryMode},
                          onSelectionChanged: (s) => setState(() => _registryMode = s.first),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _manualUrl,
                          enabled: _registryMode == 'manual',
                          decoration: const InputDecoration(
                            labelText: 'Registry address (e.g. http://192.168.1.10:3212)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _busy ? null : _applyRegistry,
                        child: const Text('Apply'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  InfoRow(label: 'Mode', value: c.registryMode),
                  InfoRow(label: 'Registration URL', value: c.registryUrl.isEmpty ? '-' : c.registryUrl, selectable: true),
                  InfoRow(label: 'Registration state', value: c.registrationState.name),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.search, size: 16),
                        label: const Text('Run mDNS discovery'),
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          final r = await c.runMdnsDiagnostic();
                          if (!mounted) return;
                          setState(() {});
                          messenger.showSnackBar(SnackBar(
                            content: Text(r.selectedUrl == null
                                ? 'No compatible Registry discovered (${r.candidates.length} candidates)'
                                : 'Selected ${r.selectedUrl}'),
                          ));
                        },
                      ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.http, size: 16),
                        label: const Text('Test Registry HTTP'),
                        onPressed: () async {
                          final url = c.registryUrl.isNotEmpty ? c.registryUrl : _manualUrl.text;
                          final result = await c.runRegistryTest(url);
                          if (mounted) setState(() => _registryTestResult = result);
                        },
                      ),
                    ],
                  ),
                  if (_registryTestResult != null) ...[
                    const SizedBox(height: 8),
                    Text(_registryTestResult!),
                  ],
                  const Divider(height: 24),
                  Text('mDNS candidates', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 6),
                  if (c.lastDiscovery == null)
                    const Text('No discovery run yet')
                  else
                    for (final cand in c.lastDiscovery!.candidates)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Theme.of(context).dividerColor),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  StatusDot(color: cand.reachable ? NmosColors.ok : NmosColors.error),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(cand.instanceName, style: const TextStyle(fontWeight: FontWeight.w600)),
                                  ),
                                  Text('pri ${cand.priority}'),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text('SRV target: ${cand.hostTarget}:${cand.port}'),
                              Text('A records: ${cand.addresses.join(', ')}'),
                              Text('TXT: ${cand.txt.entries.map((e) => '${e.key}=${e.value}').join(' ')}'),
                              if (cand.selectedUrl != null)
                                Text('Selected: ${cand.selectedUrl}', style: const TextStyle(color: NmosColors.ok)),
                            ],
                          ),
                        ),
                      ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SectionPanel(
              title: 'Diagnostics',
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.lan_outlined, size: 16),
                    label: const Text('Test Node API'),
                    onPressed: () async {
                      final r = await c.runNodeApiTest();
                      if (mounted) setState(() => _nodeTestResult = r);
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.multiple_stop, size: 16),
                    label: const Text('Test Multicast Loopback'),
                    onPressed: () async {
                      final r = await c.runMulticastTest();
                      if (mounted) setState(() => _multicastResult = r);
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.file_download_outlined, size: 16),
                    label: const Text('Export Diagnostics'),
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      final file = await c.exportDiagnostics();
                      if (!mounted) return;
                      messenger.showSnackBar(
                        SnackBar(content: Text('Exported to ${file.path}')),
                      );
                    },
                  ),
                ],
              ),
            ),
            if (_nodeTestResult != null)
              Padding(padding: const EdgeInsets.only(top: 10), child: Text(_nodeTestResult!)),
            if (_multicastResult != null)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text(_multicastResult!)),
            const SizedBox(height: 12),
            SectionPanel(
              title: 'Ports & Addressing',
              child: Column(
                children: [
                  InfoRow(label: 'HTTP bind', value: '0.0.0.0:${c.httpPort}'),
                  InfoRow(label: 'Advertised address', value: c.advertisedIp.isEmpty ? '-' : c.advertisedIp),
                  InfoRow(label: 'Interface binding', value: c.ifaceName),
                  InfoRow(label: 'Node API', value: c.nodeApiBase, selectable: true),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

