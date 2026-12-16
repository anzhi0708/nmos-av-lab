import 'package:material_ui/material_ui.dart';

import 'package:nmos_ui/nmos_ui.dart';

import '../display_controller.dart';
import '../strings.dart';

class DiagnosticsPage extends StatefulWidget {
  const DiagnosticsPage({super.key, required this.controller, required this.strings});

  final DisplayController controller;
  final DisplayStrings strings;

  @override
  State<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends State<DiagnosticsPage> {
  String? _mdnsResult;
  String? _httpResult;
  String? _nodeResult;
  String? _multicastResult;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        SectionPanel(
          title: 'mDNS Browser',
          subtitle: 'Queries PTR -> SRV -> TXT -> A for _nmos-register and _nmos-registration',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.wifi_find, size: 16),
                label: const Text('Run mDNS discovery (4s)'),
                onPressed: _busy
                    ? null
                    : () async {
                        final messenger = ScaffoldMessenger.of(context);
                        setState(() => _busy = true);
                        final r = await c.runMdnsDiagnostic();
                        if (!mounted) return;
                        setState(() {
                          _busy = false;
                          _mdnsResult = r.selectedUrl == null
                              ? 'No reachable Registry. Candidates: ${r.candidates.length}'
                              : 'Selected: ${r.selectedUrl} (${r.durationMs}ms)';
                        });
                        messenger.showSnackBar(SnackBar(content: Text(_mdnsResult!)));
                      },
              ),
              const SizedBox(height: 8),
              if (_mdnsResult != null) SelectableText(_mdnsResult!),
              if (c.lastDiscovery != null) ...[
                const SizedBox(height: 8),
                for (final cand in c.lastDiscovery!.candidates)
                  Text(
                    '${cand.instanceName} -> ${cand.hostTarget}:${cand.port} '
                    'A=${cand.addresses.join(',')} reachable=${cand.reachable}',
                    style: const TextStyle(fontFamily: 'Consolas', fontSize: 11),
                  ),
                if (c.lastDiscovery!.errors.isNotEmpty)
                  Text('Errors: ${c.lastDiscovery!.errors.join('; ')}', style: const TextStyle(color: NmosColors.warning)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        SectionPanel(
          title: 'Registry / Node API',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.http, size: 16),
                    label: const Text('Test Registry'),
                    onPressed: () async {
                      final url = c.registryUrl.isNotEmpty
                          ? c.registryUrl
                          : c.manualRegistryUrl;
                      if (url.isEmpty) {
                        setState(() => _httpResult = 'Set a Registry URL first (Network page)');
                        return;
                      }
                      final r = await c.runRegistryTest(url);
                      if (mounted) setState(() => _httpResult = r);
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.dns_outlined, size: 16),
                    label: const Text('Test Node API'),
                    onPressed: () async {
                      final r = await c.runNodeApiTest();
                      if (mounted) setState(() => _nodeResult = r);
                    },
                  ),
                ],
              ),
              if (_httpResult != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_httpResult!)),
              if (_nodeResult != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_nodeResult!)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SectionPanel(
          title: 'RTP Monitor',
          child: Column(
            children: [
              for (final r in c.receiverInfos)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (r.stats == null)
                        const Text('Not receiving (no subscription or no packets)')
                      else
                        Text(
                          'packets=${r.stats!.packets} bytes=${r.stats!.bytes} '
                          'pps=${r.stats!.pps.toStringAsFixed(0)} '
                          'kbps=${r.stats!.bitrateKbps.toStringAsFixed(0)} '
                          'lost=${r.stats!.lostPackets} '
                          'last=${r.stats!.lastPacketAt?.toIso8601String() ?? '-'}',
                          style: const TextStyle(fontFamily: 'Consolas', fontSize: 11),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SectionPanel(
          title: 'Multicast',
          subtitle: 'Local loopback test only; APs may filter multicast.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.multiple_stop, size: 16),
                label: const Text('Test Multicast Loopback'),
                onPressed: () async {
                  final r = await c.runMulticastTest();
                  if (mounted) setState(() => _multicastResult = r);
                },
              ),
              if (_multicastResult != null)
                Padding(padding: const EdgeInsets.only(top: 8), child: SelectableText(_multicastResult!)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SectionPanel(
          title: 'IS-05 Inspector',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final r in c.receiverInfos) ...[
                Text('${r.label} (${r.id})', style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text('ACTIVE: ${_describeActive(r)}', style: const TextStyle(fontFamily: 'Consolas', fontSize: 11)),
                Text('STAGED: master_enable=${r.staged.masterEnable}, sender_id=${r.staged.senderId ?? '-'}', style: const TextStyle(fontFamily: 'Consolas', fontSize: 11)),
                Text('PLAYBACK: ${r.playback.status.name} ${r.playback.detail ?? ''}', style: const TextStyle(fontFamily: 'Consolas', fontSize: 11)),
                const Divider(),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        SectionPanel(
          title: 'Export',
          child: OutlinedButton.icon(
            icon: const Icon(Icons.file_download_outlined, size: 16),
            label: const Text('Export Diagnostics (logs + network state)'),
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              final file = await c.exportDiagnostics();
              if (!mounted) return;
              messenger.showSnackBar(SnackBar(content: Text('Exported to ${file.path}')));
            },
          ),
        ),
        const SizedBox(height: 40),
      ],
    );
  }

  String _describeActive(ReceiverInfo r) {
    final p = r.active.transportParams.isEmpty ? null : r.active.transportParams.first;
    return 'master_enable=${r.active.masterEnable} sender_id=${r.active.senderId ?? '-'} '
        'multicast_ip=${p?.multicastIp ?? 'null'} source_ip=${p?.sourceIp ?? 'null'} '
        'interface_ip=${p?.interfaceIp ?? '-'} destination_port=${p?.destinationPort ?? '-'} '
        'rtp_enabled=${p?.rtpEnabled ?? false}';
  }

}
