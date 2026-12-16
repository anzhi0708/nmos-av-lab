import 'package:material_ui/material_ui.dart';

import 'package:nmos_ui/nmos_ui.dart';

import '../display_controller.dart';
import '../strings.dart';

class NetworkPage extends StatefulWidget {
  const NetworkPage({super.key, required this.controller, required this.strings});

  final DisplayController controller;
  final DisplayStrings strings;

  @override
  State<NetworkPage> createState() => _NetworkPageState();
}

class _NetworkPageState extends State<NetworkPage> {
  late final TextEditingController _manualUrl;
  late String _mode;

  @override
  void initState() {
    super.initState();
    _manualUrl = TextEditingController(text: widget.controller.manualRegistryUrl);
    _mode = widget.controller.registryMode;
  }

  @override
  void dispose() {
    _manualUrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        SectionPanel(
          title: 'Interfaces',
          subtitle: 'Select the Wi-Fi / Ethernet interface used for Node API and media.',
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
                    i.address == c.advertisedIp
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: i.address == c.advertisedIp ? NmosColors.accent : null,
                    size: 18,
                  ),
                  title: Text('${i.interfaceName} | ${i.address}'),
                  subtitle: i.address == c.advertisedIp
                      ? const Text('Active interface')
                      : null,
                  onTap: () => c.changeInterface(i.address),
                ),
              if (c.interfaces.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('No usable IPv4 interface. Connect Wi-Fi or USB tethering.'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SectionPanel(
          title: 'Registry',
          subtitle: 'Auto uses mDNS (_nmos-register._tcp / _nmos-registration._tcp). Manual skips discovery.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'auto', label: Text('Auto (mDNS)')),
                  ButtonSegment(value: 'manual', label: Text('Manual')),
                ],
                selected: {_mode},
                onSelectionChanged: (v) => setState(() => _mode = v.first),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _manualUrl,
                enabled: _mode == 'manual',
                decoration: const InputDecoration(
                  labelText: 'Registry address (http://host:3212)',
                ),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () => c.setRegistryMode(_mode, manualUrl: _manualUrl.text),
                child: const Text('Apply registry setting'),
              ),
              const SizedBox(height: 10),
              InfoRow(label: 'Registration URL', value: c.registryUrl.isEmpty ? '-' : c.registryUrl, selectable: true),
              InfoRow(label: 'State', value: c.registrationState.name),
              InfoRow(label: 'Node API', value: c.nodeApiBase, selectable: true),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.search, size: 16),
                label: const Text('Run mDNS discovery'),
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final result = await c.runMdnsDiagnostic();
                  if (!mounted) return;
                  setState(() {});
                  messenger.showSnackBar(SnackBar(
                    content: Text(result.selectedUrl == null
                        ? 'No compatible Registry discovered (${result.candidates.length} candidates)'
                        : 'Selected ${result.selectedUrl}'),
                  ));
                },
              ),
              const SizedBox(height: 10),
              Text('mDNS candidates', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              if (c.lastDiscovery == null)
                const Text('No discovery run yet')
              else
                for (final cand in c.lastDiscovery!.candidates)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.all(8),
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
                              const SizedBox(width: 6),
                              Expanded(child: Text(cand.instanceName, style: const TextStyle(fontWeight: FontWeight.w600))),
                              Text('pri ${cand.priority}'),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text('SRV: ${cand.hostTarget}:${cand.port}'),
                          Text('A: ${cand.addresses.join(', ')}'),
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
        const SizedBox(height: 10),
        SectionPanel(
          title: 'Node',
          child: Column(
            children: [
              InfoRow(label: 'Node label', value: c.nodeLabel),
              InfoRow(label: 'Node UUID', value: c.nodeId, selectable: true),
              InfoRow(label: 'Advertised IP', value: c.advertisedIp.isEmpty ? '-' : c.advertisedIp),
              InfoRow(label: 'HTTP port', value: '${c.httpPort}'),
              InfoRow(label: 'MulticastLock', value: c.multicastLockHeld ? 'held' : 'not held'),
            ],
          ),
        ),
        const SizedBox(height: 40),
      ],
    );
  }
}
