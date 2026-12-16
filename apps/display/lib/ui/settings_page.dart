import 'package:material_ui/material_ui.dart';

import 'package:nmos_ui/nmos_ui.dart';

import '../display_controller.dart';
import '../strings.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.controller, required this.strings});

  final DisplayController controller;
  final DisplayStrings strings;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        SectionPanel(
          title: 'Display',
          child: Column(
            children: [
              Row(
                children: [
                  const Expanded(child: Text('Default Receivers on first launch')),
                  DropdownButton<int>(
                    value: c.defaultReceiverCount,
                    onChanged: (v) {
                      if (v != null) c.setDefaultReceiverCount(v);
                    },
                    items: [
                      for (var i = 1; i <= 8; i++)
                        DropdownMenuItem(value: i, child: Text('$i')),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Expanded(child: Text('Video wall layout')),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 1, label: Text('1')),
                      ButtonSegment(value: 2, label: Text('2')),
                      ButtonSegment(value: 4, label: Text('4')),
                    ],
                    selected: {c.viewCount},
                    onSelectionChanged: (v) => c.setViewCount(v.first),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Expanded(child: Text('Signal timeout (NO SIGNAL threshold)')),
                  DropdownButton<int>(
                    value: c.signalTimeoutMs,
                    onChanged: (v) {
                      if (v != null) c.setSignalTimeoutMs(v);
                    },
                    items: const [
                      DropdownMenuItem(value: 1000, child: Text('1.0 s')),
                      DropdownMenuItem(value: 2000, child: Text('2.0 s')),
                      DropdownMenuItem(value: 3000, child: Text('3.0 s')),
                      DropdownMenuItem(value: 5000, child: Text('5.0 s')),
                    ],
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Auto reconnect Receivers'),
                subtitle: const Text('Re-applies active IS-05 configuration when playback drops or RTP stops'),
                value: c.autoReconnect,
                onChanged: c.setAutoReconnect,
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SectionPanel(
          title: 'Appearance & Language',
          child: Column(
            children: [
              Row(
                children: [
                  const Expanded(child: Text('Theme')),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'dark', label: Text('Dark')),
                      ButtonSegment(value: 'light', label: Text('Light')),
                    ],
                    selected: {c.themeMode},
                    onSelectionChanged: (v) => c.setThemeMode(v.first),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  const Expanded(child: Text('Language')),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'en', label: Text('EN')),
                      ButtonSegment(value: 'zh', label: Text('ZH')),
                      ButtonSegment(value: 'ko', label: Text('KO')),
                    ],
                    selected: {c.locale},
                    onSelectionChanged: (v) => c.setLocale(v.first),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SectionPanel(
          title: 'Node HTTP Port',
          subtitle: 'Default 8889. Restart the application after changing the port.',
          child: InfoRow(label: 'HTTP port', value: '${c.httpPort}'),
        ),
        const SizedBox(height: 10),
        SectionPanel(
          title: 'About',
          child: Column(
            children: [
              InfoRow(label: 'Application', value: 'NMOS AV Lab Display'),
              InfoRow(label: 'NMOS', value: 'IS-04 v1.3 | IS-05 v1.1'),
              InfoRow(label: 'Media', value: 'H.264 RTP (Multicast primary, Unicast fallback)'),
              InfoRow(label: 'Playback', value: 'media_kit / libmpv embedded'),
              InfoRow(label: 'Node UUID', value: c.nodeId, selectable: true),
            ],
          ),
        ),
        const SizedBox(height: 40),
      ],
    );
  }
}
