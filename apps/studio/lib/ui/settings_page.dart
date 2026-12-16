import 'package:material_ui/material_ui.dart';

import 'package:nmos_ui/nmos_ui.dart';

import '../studio_controller.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.controller});

  final StudioController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _port;

  @override
  void initState() {
    super.initState();
    _port = TextEditingController(text: '${widget.controller.httpPort}');
  }

  @override
  void dispose() {
    _port.dispose();
    super.dispose();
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
              title: 'Appearance',
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'dark', label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined, size: 16)),
                  ButtonSegment(value: 'light', label: Text('Light'), icon: Icon(Icons.light_mode_outlined, size: 16)),
                ],
                selected: {c.themeMode},
                onSelectionChanged: (s) => c.setThemeMode(s.first),
              ),
            ),
            const SizedBox(height: 12),
            SectionPanel(
              title: 'Node HTTP Port',
              subtitle: 'Default 8890. Restart the app after changing the port to rebind the server.',
              child: Row(
                children: [
                  SizedBox(
                    width: 160,
                    child: TextField(
                      controller: _port,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'HTTP port'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      final p = int.tryParse(_port.text) ?? c.httpPort;
                      c.setHttpPort(p);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Saved. Restart the application to rebind.')),
                      );
                    },
                    child: const Text('Save'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SectionPanel(
              title: 'Startup',
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Auto-start senders on launch'),
                subtitle: const Text('Starts senders marked autoStart with their saved channel parameters.'),
                value: c.autoStartSenders,
                onChanged: c.setAutoStartSenders,
              ),
            ),
            const SizedBox(height: 12),
            SectionPanel(
              title: 'Persistence & Identity',
              subtitle: 'Resource UUIDs are stored with shared_preferences and preserved across restarts.',
              child: Column(
                children: [
                  InfoRow(label: 'Node UUID', value: c.nodeState?.node.id ?? '-', selectable: true),
                  InfoRow(label: 'Device UUID', value: c.nodeState?.device.id ?? '-', selectable: true),
                  InfoRow(label: 'Supported APIs', value: 'IS-04 v1.3 | IS-05 v1.1'),
                  InfoRow(label: 'Media transport', value: 'H.264 RTP Multicast primary | Unicast fallback'),
                  InfoRow(label: 'FFmpeg', value: c.ffmpegVersion ?? 'not found'),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
